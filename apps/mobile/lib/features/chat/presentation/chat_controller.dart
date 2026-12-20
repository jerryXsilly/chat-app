import 'dart:async';
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../../core/crypto/e2ee_service.dart';
import '../../../core/network/socket_service.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../media/data/media_repository.dart';
import '../data/chat_models.dart';
import '../data/chat_repository.dart';

/// Whether the app is visible. Read receipts are only sent while it is, so a
/// chat left open in the background does not mark new messages as read.
bool _appVisible() {
  try {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  } catch (_) {
    return true;
  }
}

/// Earlier chat keys of the peer found in [messages] (the sender key stored on
/// each of their messages). Used to keep history readable after a key reset.
Set<String> peerKeysFrom(Iterable<MessageModel> messages, String? peerId) {
  return {
    for (final m in messages)
      if (m.senderId == peerId && (m.ephemeralPubKey?.isNotEmpty ?? false)) m.ephemeralPubKey!,
  };
}

class ConversationsNotifier extends AsyncNotifier<List<ConversationModel>> {
  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _refreshDebounce;

  /// The conversation currently open on screen (its unread count stays 0).
  String? activeConversationId;

  @override
  FutureOr<List<ConversationModel>> build() async {
    ref.onDispose(_cancelSubs);
    final user = ref.watch(authControllerProvider).valueOrNull;
    if (user == null) return [];

    _listenSocketEvents(user.id);
    return _loadAndDecrypt(user.id);
  }

  void _cancelSubs() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    _refreshDebounce?.cancel();
  }

  Future<List<ConversationModel>> _loadAndDecrypt(String currentUserId) async {
    final rawList = await ref.read(chatRepositoryProvider).fetchConversationsRaw();
    final e2ee = ref.read(e2eeServiceProvider);

    return Future.wait(rawList.map((raw) async {
      final conv = ConversationModel.fromJson(raw);
      final last = raw['lastMessage'] as Map<String, dynamic>?;
      if (last == null) return conv;
      final senderId = last['senderId'] as String?;
      final type = (last['type'] as String?) ?? 'TEXT';
      final deleted = last['deletedForEveryoneAt'] != null;
      String? text;
      if (!deleted) {
        text = await e2ee.decryptText(
          ciphertextB64: (last['ciphertext'] as String?) ?? '',
          nonceB64: last['nonce'] as String?,
          peerPublicKeyB64: conv.peer?.publicIdentityKey,
          alternatePeerKeys: [if (senderId != currentUserId) last['ephemeralPubKey'] as String?],
        );
      }
      return conv.copyWith(
        lastMessagePreview: messagePreview(type: type, text: text, deleted: deleted),
        lastMessageSenderId: senderId,
      );
    }));
  }

  void _listenSocketEvents(String currentUserId) {
    _cancelSubs();
    final socket = ref.read(socketServiceProvider);
    final e2ee = ref.read(e2eeServiceProvider);

    _subs.add(
      socket.onNewMessage.listen((raw) async {
        final msg = MessageModel.fromJson(raw);
        if (msg.senderId != currentUserId) {
          socket.emit('message:delivered', {'messageId': msg.id});
        }
        final current = state.valueOrNull ?? [];
        final idx = current.indexWhere((c) => c.id == msg.conversationId);
        if (idx == -1) {
          _scheduleRefresh();
          return;
        }
        final conv = current[idx];
        final text = msg.isDeletedForEveryone
            ? null
            : await e2ee.decryptText(
                ciphertextB64: msg.ciphertext,
                nonceB64: msg.nonce,
                peerPublicKeyB64: conv.peer?.publicIdentityKey,
                alternatePeerKeys: [if (msg.senderId != currentUserId) msg.ephemeralPubKey],
              );
        final isOpen = activeConversationId == msg.conversationId && _appVisible();
        final latest = state.valueOrNull ?? [];
        final at = latest.indexWhere((c) => c.id == msg.conversationId);
        if (at == -1) return;
        final updated = latest[at].copyWith(
          lastMessageAt: msg.createdAt,
          lastMessagePreview: messagePreview(type: msg.type, text: text, deleted: msg.isDeletedForEveryone),
          lastMessageSenderId: msg.senderId,
          unreadCount: msg.senderId == currentUserId || isOpen ? latest[at].unreadCount : latest[at].unreadCount + 1,
        );
        state = AsyncData([updated, ...latest.where((c) => c.id != msg.conversationId)]);
      }),
    );

    _subs.add(
      socket.onPresence.listen((raw) {
        final userId = raw['userId'] as String?;
        if (userId == null || !raw.containsKey('isOnline')) return;
        final isOnline = (raw['isOnline'] as bool?) ?? false;
        final lastSeen = DateTime.tryParse((raw['lastSeenAt'] as String?) ?? '');
        final current = state.valueOrNull ?? [];
        state = AsyncData([
          for (final c in current)
            c.peer?.userId == userId
                ? c.copyWith(peer: c.peer!.copyWith(isOnline: isOnline, lastSeenAt: lastSeen))
                : c,
        ]);
      }),
    );

    // This account read a conversation on another device.
    _subs.add(
      socket.onReadSync.listen((raw) {
        final conversationId = raw['conversationId'] as String?;
        if (conversationId == null) return;
        clearUnreadLocally(conversationId);
        socket.alerts.dismiss(conversationId);
      }),
    );

    // A peer started new chat keys: reload so new messages use the new key.
    _subs.add(socket.onKeyChanged.listen((_) => _scheduleRefresh()));
    // A message was deleted for everyone: the preview may change.
    _subs.add(socket.onDeleted.listen((_) => _scheduleRefresh()));
    // Catch up on everything that happened while disconnected (this also
    // recovers a list that failed to load while offline).
    _subs.add(socket.onConnected.listen((_) {
      if (!state.isLoading) _scheduleRefresh();
    }));
  }

  void _scheduleRefresh() {
    _refreshDebounce?.cancel();
    _refreshDebounce = Timer(const Duration(milliseconds: 400), () {
      refresh().catchError((Object _) {
        // Keep showing the last list; the next reconnect retries.
      });
    });
  }

  Future<void> refresh() async {
    final userId = ref.read(authControllerProvider).valueOrNull?.id;
    if (userId == null) return;
    final next = await _loadAndDecrypt(userId);
    // Keep the open conversation at zero unread (it is being read right now).
    final active = activeConversationId;
    state = AsyncData([
      for (final c in next) c.id == active && _appVisible() ? c.copyWith(unreadCount: 0) : c,
    ]);
  }

  Future<ConversationModel> openDirectConversation(String targetUserId) async {
    final conv = await ref.read(chatRepositoryProvider).openDirectConversation(targetUserId);
    final current = state.valueOrNull ?? [];
    if (!current.any((c) => c.id == conv.id)) {
      state = AsyncData([conv, ...current]);
    }
    return conv;
  }

  void clearUnreadLocally(String conversationId) {
    final current = state.valueOrNull;
    if (current == null) return;
    if (!current.any((c) => c.id == conversationId && c.unreadCount != 0)) return;
    state = AsyncData([
      for (final c in current) c.id == conversationId ? c.copyWith(unreadCount: 0) : c,
    ]);
  }

  /// Updates the cached peer (fresh key, presence) after the thread loaded it.
  void updatePeer(ConversationModel detail) {
    final current = state.valueOrNull;
    if (current == null || detail.peer == null) return;
    state = AsyncData([
      for (final c in current) c.id == detail.id ? c.copyWith(peer: detail.peer) : c,
    ]);
  }
}

final conversationsProvider =
    AsyncNotifierProvider<ConversationsNotifier, List<ConversationModel>>(
  ConversationsNotifier.new,
);

/// Total unread messages (badge on the Chats tab).
final unreadTotalProvider = Provider<int>((ref) {
  final list = ref.watch(conversationsProvider).valueOrNull ?? const [];
  return list.fold<int>(0, (sum, c) => sum + c.unreadCount);
});

class ThreadState {
  const ThreadState({
    required this.messages,
    required this.isPeerTyping,
    this.nextCursor,
    this.conversation,
    this.peerKeyChanged = false,
  });

  final List<MessageModel> messages;
  final bool isPeerTyping;
  final String? nextCursor;

  /// Conversation detail from the server (current peer key, block state).
  final ConversationModel? conversation;

  /// The peer started new chat keys while this chat was open.
  final bool peerKeyChanged;

  String? get peerPublicKey => conversation?.peer?.publicIdentityKey;

  ThreadState copyWith({
    List<MessageModel>? messages,
    bool? isPeerTyping,
    String? nextCursor,
    bool clearCursor = false,
    ConversationModel? conversation,
    bool? peerKeyChanged,
  }) {
    return ThreadState(
      messages: messages ?? this.messages,
      isPeerTyping: isPeerTyping ?? this.isPeerTyping,
      nextCursor: clearCursor ? null : (nextCursor ?? this.nextCursor),
      conversation: conversation ?? this.conversation,
      peerKeyChanged: peerKeyChanged ?? this.peerKeyChanged,
    );
  }
}

/// Kind of attachment picked in the composer.
enum AttachmentKind { image, video, file }

class ChatThreadNotifier extends AutoDisposeFamilyAsyncNotifier<ThreadState, String> {
  final List<StreamSubscription<dynamic>> _subs = [];
  final _uuid = const Uuid();
  Timer? _typingResetTimer;
  bool _typingSent = false;
  bool _readPending = false;
  bool _fetching = false;

  /// Earlier peer keys seen in this thread (see [peerKeysFrom]).
  final Set<String> _peerKeys = {};
  String? _peerId;

  String get _conversationId => arg;

  @override
  FutureOr<ThreadState> build(String conversationId) async {
    ref.onDispose(() {
      for (final s in _subs) {
        s.cancel();
      }
      _subs.clear();
      _typingResetTimer?.cancel();
      if (_typingSent) {
        ref.read(socketServiceProvider).emit('typing:stop', {'conversationId': conversationId});
      }
    });

    final repo = ref.read(chatRepositoryProvider);
    ConversationModel? conversation;
    try {
      conversation = await repo.fetchConversation(conversationId);
      ref.read(conversationsProvider.notifier).updatePeer(conversation);
    } catch (e) {
      // Offline: fall back to the cached list entry so history still renders.
      conversation = ref
          .read(conversationsProvider)
          .valueOrNull
          ?.where((c) => c.id == conversationId)
          .firstOrNull;
      if (conversation == null) rethrow;
    }
    _peerId = conversation.peer?.userId;

    final page = await repo.fetchMessages(conversationId);
    _peerKeys.addAll(peerKeysFrom(page.items, conversation.peer?.userId));
    final decrypted = await Future.wait(
      page.items.map((m) => _decryptMessage(m, conversation?.peer?.publicIdentityKey)),
    );

    _listenThreadEvents(conversationId);
    unawaited(markAsRead().catchError((Object _) {}));

    return ThreadState(
      messages: decrypted,
      isPeerTyping: false,
      nextCursor: page.nextCursor,
      conversation: conversation,
    );
  }

  Future<String> _decrypt(String ciphertext, String? nonce, String? peerKey, {String? senderKey}) {
    return ref.read(e2eeServiceProvider).decryptText(
          ciphertextB64: ciphertext,
          nonceB64: nonce,
          peerPublicKeyB64: peerKey,
          alternatePeerKeys: [senderKey, ..._peerKeys],
        );
  }

  Future<MessageModel> _decryptMessage(MessageModel m, String? peerPubKey) async {
    final senderKey = m.senderId == _peerId ? m.ephemeralPubKey : null;
    final text = m.isDeletedForEveryone
        ? 'This message was deleted'
        : await _decrypt(m.ciphertext, m.nonce, peerPubKey, senderKey: senderKey);
    ReplyPreviewModel? reply = m.replyTo;
    if (reply != null) {
      final replyText = reply.deletedForEveryoneAt != null
          ? 'This message was deleted'
          : messagePreview(type: reply.type, text: await _decrypt(reply.ciphertext, reply.nonce, peerPubKey));
      reply = ReplyPreviewModel(
        id: reply.id,
        senderId: reply.senderId,
        type: reply.type,
        ciphertext: reply.ciphertext,
        nonce: reply.nonce,
        deletedForEveryoneAt: reply.deletedForEveryoneAt,
        decryptedText: replyText,
      );
    }
    return m.copyWith(decryptedText: text, replyTo: reply);
  }

  void _listenThreadEvents(String conversationId) {
    final socket = ref.read(socketServiceProvider);

    _subs.add(
      socket.onNewMessage.listen((raw) async {
        final incoming = MessageModel.fromJson(raw);
        if (incoming.conversationId != conversationId) return;
        final peerId = state.valueOrNull?.conversation?.peer?.userId;
        if (incoming.senderId == peerId && (incoming.ephemeralPubKey?.isNotEmpty ?? false)) {
          _peerKeys.add(incoming.ephemeralPubKey!);
        }
        final decrypted = await _decryptMessage(incoming, state.valueOrNull?.peerPublicKey);
        _insert(decrypted);
        if (incoming.senderId == peerId) {
          // The peer stopped typing once the message arrived.
          final current = state.valueOrNull;
          if (current != null && current.isPeerTyping) state = AsyncData(current.copyWith(isPeerTyping: false));
          await markAsRead().catchError((Object _) {});
        }
      }),
    );

    _subs.add(
      socket.onDelivered.listen((raw) {
        if (raw['conversationId'] != conversationId) return;
        final messageId = raw['messageId'] as String?;
        final userId = raw['userId'] as String?;
        final deliveredAt = DateTime.tryParse((raw['deliveredAt'] as String?) ?? '');
        if (messageId == null || userId == null || deliveredAt == null) return;
        _updateReceipts({messageId}, userId, deliveredAt: deliveredAt);
      }),
    );

    _subs.add(
      socket.onRead.listen((raw) {
        if (raw['conversationId'] != conversationId) return;
        final readerId = raw['readerId'] as String?;
        final ids = (raw['messageIds'] as List<dynamic>? ?? const []).whereType<String>().toSet();
        final readAt = DateTime.tryParse((raw['readAt'] as String?) ?? '');
        if (readerId == null || readAt == null || ids.isEmpty) return;
        _updateReceipts(ids, readerId, deliveredAt: readAt, readAt: readAt);
      }),
    );

    _subs.add(
      socket.onDeleted.listen((raw) {
        if (raw['conversationId'] != conversationId) return;
        final messageId = raw['messageId'] as String?;
        final deletedAt = DateTime.tryParse((raw['deletedForEveryoneAt'] as String?) ?? '');
        if (messageId == null || deletedAt == null) return;
        _markDeleted(messageId, deletedAt);
      }),
    );

    _subs.add(
      socket.onTyping.listen((raw) {
        if (raw['conversationId'] != conversationId) return;
        final currentUserId = ref.read(authControllerProvider).valueOrNull?.id;
        if (raw['userId'] == currentUserId) return;
        final isTyping = (raw['isTyping'] as bool?) ?? false;
        final current = state.valueOrNull;
        if (current == null) return;
        state = AsyncData(current.copyWith(isPeerTyping: isTyping));
        _typingResetTimer?.cancel();
        if (isTyping) {
          _typingResetTimer = Timer(const Duration(seconds: 6), () {
            final latest = state.valueOrNull;
            if (latest != null) state = AsyncData(latest.copyWith(isPeerTyping: false));
          });
        }
      }),
    );

    _subs.add(
      socket.onPresence.listen((raw) {
        final current = state.valueOrNull;
        final peer = current?.conversation?.peer;
        if (current == null || peer == null || raw['userId'] != peer.userId || !raw.containsKey('isOnline')) return;
        state = AsyncData(current.copyWith(
          conversation: current.conversation!.copyWith(
            peer: peer.copyWith(
              isOnline: (raw['isOnline'] as bool?) ?? false,
              lastSeenAt: DateTime.tryParse((raw['lastSeenAt'] as String?) ?? ''),
            ),
          ),
        ));
      }),
    );

    _subs.add(
      socket.onKeyChanged.listen((raw) {
        if (raw['userId'] != state.valueOrNull?.conversation?.peer?.userId) return;
        unawaited(_reloadConversation(keyChanged: true));
      }),
    );

    _subs.add(socket.onConnected.listen((_) => unawaited(resync())));
  }

  void _insert(MessageModel message) {
    final current = state.valueOrNull;
    if (current == null) return;
    if (current.messages.any((m) => m.id == message.id)) return;
    state = AsyncData(current.copyWith(messages: [message, ...current.messages]));
  }

  void _markDeleted(String messageId, DateTime deletedAt) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(current.copyWith(
      messages: [
        for (final m in current.messages)
          m.id == messageId
              ? m.copyWith(deletedForEveryoneAt: deletedAt, decryptedText: 'This message was deleted')
              : m,
      ],
    ));
  }

  void _updateReceipts(Set<String> messageIds, String userId, {DateTime? deliveredAt, DateTime? readAt}) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(current.copyWith(
      messages: [
        for (final m in current.messages)
          if (!messageIds.contains(m.id))
            m
          else
            m.copyWith(receipts: _mergeReceipt(m, userId, deliveredAt: deliveredAt, readAt: readAt)),
      ],
    ));
  }

  static List<MessageReceiptModel> _mergeReceipt(MessageModel m, String userId, {DateTime? deliveredAt, DateTime? readAt}) {
    final receipts = [...m.receipts];
    final idx = receipts.indexWhere((r) => r.userId == userId);
    final previous = idx >= 0 ? receipts[idx] : null;
    final updated = MessageReceiptModel(
      messageId: m.id,
      userId: userId,
      deliveredAt: previous?.deliveredAt ?? deliveredAt,
      readAt: previous?.readAt ?? readAt,
    );
    if (idx >= 0) {
      receipts[idx] = updated;
    } else {
      receipts.add(updated);
    }
    return receipts;
  }

  Future<void> _reloadConversation({bool keyChanged = false}) async {
    try {
      final detail = await ref.read(chatRepositoryProvider).fetchConversation(_conversationId);
      ref.read(conversationsProvider.notifier).updatePeer(detail);
      final current = state.valueOrNull;
      if (current == null) return;
      final oldKey = current.peerPublicKey;
      if (oldKey != null && oldKey.isNotEmpty) _peerKeys.add(oldKey);
      state = AsyncData(current.copyWith(
        conversation: detail,
        peerKeyChanged: keyChanged && oldKey != detail.peer?.publicIdentityKey ? true : null,
      ));
    } catch (_) {
      // Retried on the next reconnect.
    }
  }

  /// Merges the newest page from the server after a reconnect: new messages,
  /// receipts and deletions that happened while offline.
  Future<void> resync() async {
    try {
      final page = await ref.read(chatRepositoryProvider).fetchMessages(_conversationId);
      final current = state.valueOrNull;
      if (current == null) return;
      _peerKeys.addAll(peerKeysFrom(page.items, current.conversation?.peer?.userId));
      final fresh = await Future.wait(page.items.map((m) => _decryptMessage(m, current.peerPublicKey)));
      final latest = state.valueOrNull ?? current;
      final freshIds = {for (final m in fresh) m.id};
      final overlaps = latest.messages.any((m) => freshIds.contains(m.id));
      if (!overlaps) {
        // Too much happened offline to stitch the pages together: start over
        // from the newest page.
        state = AsyncData(latest.copyWith(messages: fresh, nextCursor: page.nextCursor, clearCursor: page.nextCursor == null));
      } else {
        // Older messages are kept; anything inside the fresh page's time range
        // follows the server (receipts, deletions, deleted-for-me removals).
        final oldestFresh = fresh.last.createdAt;
        final kept = latest.messages.where((m) => !freshIds.contains(m.id) && m.createdAt.isBefore(oldestFresh));
        state = AsyncData(latest.copyWith(messages: [...fresh, ...kept]));
      }
      await markAsRead();
    } catch (_) {
      // Still offline; the next reconnect tries again.
    }
  }

  Future<void> loadMore() async {
    final cursor = state.valueOrNull?.nextCursor;
    if (_fetching || cursor == null) return;
    _fetching = true;
    try {
      final page = await ref.read(chatRepositoryProvider).fetchMessages(_conversationId, cursor: cursor);
      final current = state.valueOrNull;
      if (current == null) return;
      _peerKeys.addAll(peerKeysFrom(page.items, current.conversation?.peer?.userId));
      final older = await Future.wait(page.items.map((m) => _decryptMessage(m, current.peerPublicKey)));
      final latest = state.valueOrNull ?? current;
      final known = {for (final m in latest.messages) m.id};
      state = AsyncData(latest.copyWith(
        messages: [...latest.messages, ...older.where((m) => !known.contains(m.id))],
        nextCursor: page.nextCursor,
        clearCursor: page.nextCursor == null,
      ));
    } finally {
      _fetching = false;
    }
  }

  /// Marks the conversation read (only while the app is visible).
  Future<void> markAsRead() async {
    if (!_appVisible()) {
      _readPending = true;
      return;
    }
    _readPending = false;
    ref.read(conversationsProvider.notifier).clearUnreadLocally(_conversationId);
    final socket = ref.read(socketServiceProvider);
    socket.alerts.dismiss(_conversationId);
    if (socket.isConnected) {
      socket.emit('message:read', {'conversationId': _conversationId});
    } else {
      await ref.read(chatRepositoryProvider).markConversationRead(_conversationId);
    }
  }

  /// The app returned to the foreground with this chat open.
  Future<void> onAppResumed() async {
    if (_readPending) await markAsRead().catchError((Object _) {});
  }

  void acknowledgeKeyChange() {
    final current = state.valueOrNull;
    if (current != null && current.peerKeyChanged) state = AsyncData(current.copyWith(peerKeyChanged: false));
  }

  Map<String, dynamic> _payload({
    required String clientMsgId,
    required String type,
    required EncryptedPayload encrypted,
    String? replyToId,
    List<String>? attachmentIds,
  }) =>
      {
        'conversationId': _conversationId,
        'clientMsgId': clientMsgId,
        'type': type,
        'ciphertext': encrypted.ciphertextB64,
        'nonce': encrypted.nonceB64,
        'ephemeralPubKey': encrypted.ephemeralPubKeyB64,
        if (replyToId != null) 'replyToId': replyToId,
        if (attachmentIds != null) 'attachmentIds': attachmentIds,
      };

  /// Sends over the socket when connected, otherwise (or when the socket does
  /// not answer) over HTTPS. The server de-duplicates by clientMsgId, so a
  /// retry after a lost acknowledgement never creates a second message.
  Future<MessageModel> _deliver(Map<String, dynamic> payload) async {
    final socket = ref.read(socketServiceProvider);
    final ack = await socket.emitWithAck('message:send', payload);
    if (ack != null && ack['ok'] == true && ack['message'] is Map) {
      return MessageModel.fromJson(Map<String, dynamic>.from(ack['message'] as Map));
    }
    if (ack != null && ack['ok'] == false && ack['error'] is String) {
      final status = ack['status'];
      // A definite rejection (blocked, invalid) must not be retried.
      if (status is int && status >= 400 && status < 500) throw StateError(ack['error'] as String);
    }
    final repo = ref.read(chatRepositoryProvider);
    return repo.sendMessageRest(
      conversationId: _conversationId,
      clientMsgId: payload['clientMsgId'] as String,
      type: payload['type'] as String,
      ciphertext: payload['ciphertext'] as String,
      nonce: payload['nonce'] as String?,
      ephemeralPubKey: payload['ephemeralPubKey'] as String?,
      replyToId: payload['replyToId'] as String?,
      attachmentIds: (payload['attachmentIds'] as List<String>?),
    );
  }

  String _requirePeerKey() {
    final key = state.valueOrNull?.peerPublicKey;
    if (key == null || key.isEmpty) {
      throw StateError('This contact has not set up encryption yet. Ask them to open Vela once.');
    }
    return key;
  }

  Future<void> sendText({required String text, MessageModel? replyTo}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final peerKey = _requirePeerKey();
    final encrypted = await ref.read(e2eeServiceProvider).encryptText(plaintext: trimmed, peerPublicKeyB64: peerKey);
    final sent = await _deliver(_payload(
      clientMsgId: _uuid.v4(),
      type: 'TEXT',
      encrypted: encrypted,
      replyToId: replyTo?.id,
    ));
    _insert(await _decryptMessage(sent, peerKey));
    stopTyping();
    unawaited(ref.read(conversationsProvider.notifier).refresh().catchError((Object _) {}));
  }

  /// Encrypts and uploads an attachment, then sends the message referencing it.
  Future<void> sendAttachment({
    required File file,
    required AttachmentKind kind,
    required String caption,
    String? fileName,
    String? fileMimeType,
    MessageModel? replyTo,
    void Function(double progress)? onProgress,
  }) async {
    final peerKey = _requirePeerKey();
    final isFile = kind == AttachmentKind.file;
    final transportMime = isFile
        ? fileTransportMime
        : MediaRepository.mediaMimeFor(file.path, isVideo: kind == AttachmentKind.video);
    final size = await file.length();
    final mediaId = await ref.read(mediaRepositoryProvider).uploadEncryptedMedia(
          conversationId: _conversationId,
          file: file,
          mimeType: transportMime,
          peerPublicKey: peerKey,
          onProgress: onProgress,
        );

    final text = isFile
        ? FileMessageInfo(
            name: fileName ?? file.uri.pathSegments.last,
            mimeType: fileMimeType ?? 'application/octet-stream',
            sizeBytes: size,
            caption: caption.trim(),
          ).encode()
        : caption.trim();
    final encrypted = await ref.read(e2eeServiceProvider).encryptText(plaintext: text, peerPublicKeyB64: peerKey);
    final sent = await _deliver(_payload(
      clientMsgId: _uuid.v4(),
      type: switch (kind) { AttachmentKind.image => 'IMAGE', AttachmentKind.video => 'VIDEO', AttachmentKind.file => 'FILE' },
      encrypted: encrypted,
      replyToId: replyTo?.id,
      attachmentIds: [mediaId],
    ));
    _insert(sent.copyWith(decryptedText: text));
    unawaited(ref.read(conversationsProvider.notifier).refresh().catchError((Object _) {}));
  }

  Future<void> deleteMessage(String messageId, {required String scope}) async {
    await ref.read(chatRepositoryProvider).deleteMessage(messageId, scope: scope);
    final current = state.valueOrNull;
    if (current != null) {
      if (scope == 'me') {
        state = AsyncData(current.copyWith(messages: current.messages.where((m) => m.id != messageId).toList()));
      } else {
        _markDeleted(messageId, DateTime.now());
      }
    }
    unawaited(ref.read(conversationsProvider.notifier).refresh().catchError((Object _) {}));
  }

  /// Called on every keystroke; only state changes are sent to the server.
  void onComposerChanged(String value) {
    final typing = value.trim().isNotEmpty;
    if (typing != _typingSent) {
      _typingSent = typing;
      ref.read(socketServiceProvider).emit(typing ? 'typing:start' : 'typing:stop', {'conversationId': _conversationId});
    }
  }

  void stopTyping() => onComposerChanged('');

  /// Applies the latest conversation detail (e.g. after block / unblock).
  Future<void> reloadConversation() => _reloadConversation();
}

final chatThreadProvider = AsyncNotifierProvider.autoDispose.family<ChatThreadNotifier, ThreadState, String>(
  ChatThreadNotifier.new,
);
