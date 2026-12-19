import 'dart:async';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../../core/crypto/e2ee_service.dart';
import '../../../core/network/socket_service.dart';
import '../../auth/data/auth_models.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../media/data/media_repository.dart';
import '../data/chat_models.dart';
import '../data/chat_repository.dart';

class ConversationsNotifier extends AsyncNotifier<List<ConversationModel>> {
  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  FutureOr<List<ConversationModel>> build() async {
    ref.onDispose(_cancelSubs);
    final user = ref.watch(authControllerProvider).valueOrNull;
    if (user == null) return [];

    _listenSocketEvents(user.id);
    return _loadAndDecrypt();
  }

  void _cancelSubs() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
  }

  Future<List<ConversationModel>> _loadAndDecrypt() async {
    final rawList = await ref.read(chatRepositoryProvider).fetchConversationsRaw();
    final e2ee = ref.read(e2eeServiceProvider);
    final results = <ConversationModel>[];

    for (final raw in rawList) {
      final conv = ConversationModel.fromJson(raw);
      final lastMsgRaw = raw['lastMessage'] as Map<String, dynamic>?;
      String? preview;
      String? senderId;
      if (lastMsgRaw != null) {
        senderId = lastMsgRaw['senderId'] as String?;
        final deleted = lastMsgRaw['deletedForEveryoneAt'] != null;
        if (deleted) {
          preview = 'This message was deleted';
        } else {
          final type = (lastMsgRaw['type'] as String?) ?? 'TEXT';
          if (type == 'IMAGE') {
            preview = 'Photo';
          } else if (type == 'VIDEO') {
            preview = 'Video';
          } else {
            preview = await e2ee.decryptText(
              ciphertextB64: (lastMsgRaw['ciphertext'] as String?) ?? '',
              nonceB64: lastMsgRaw['nonce'] as String?,
              peerPublicKeyB64: conv.peer?.publicIdentityKey,
            );
          }
        }
      }
      results.add(
        conv.copyWith(
          lastMessagePreview: preview,
          lastMessageSenderId: senderId,
        ),
      );
    }
    return results;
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
          await refresh();
          return;
        }
        final conv = current[idx];
        final decrypted = msg.isDeletedForEveryone
            ? 'This message was deleted'
            : await e2ee.decryptText(
                ciphertextB64: msg.ciphertext,
                nonceB64: msg.nonce,
                peerPublicKeyB64: conv.peer?.publicIdentityKey,
              );
        final updatedConv = conv.copyWith(
          lastMessageAt: msg.createdAt,
          lastMessagePreview: decrypted,
          lastMessageSenderId: msg.senderId,
          unreadCount: msg.senderId == currentUserId ? conv.unreadCount : conv.unreadCount + 1,
        );
        final next = [...current]..removeAt(idx);
        next.insert(0, updatedConv);
        state = AsyncData(next);
      }),
    );

    _subs.add(
      socket.onPresence.listen((raw) {
        final userId = raw['userId'] as String?;
        final isOnline = (raw['isOnline'] as bool?) ?? false;
        final lastSeenStr = raw['lastSeenAt'] as String?;
        if (userId == null) return;
        final current = state.valueOrNull ?? [];
        state = AsyncData(
          current.map((c) {
            if (c.peer?.userId != userId) return c;
            return c.copyWith(
              peer: UserProfileModel(
                userId: c.peer!.userId,
                username: c.peer!.username,
                displayName: c.peer!.displayName,
                bio: c.peer!.bio,
                avatarObjectKey: c.peer!.avatarObjectKey,
                publicIdentityKey: c.peer!.publicIdentityKey,
                isOnline: isOnline,
                lastSeenAt: lastSeenStr != null
                    ? DateTime.tryParse(lastSeenStr)
                    : c.peer!.lastSeenAt,
              ),
            );
          }).toList(),
        );
      }),
    );
  }

  Future<void> refresh() async {
    state = AsyncData(await _loadAndDecrypt());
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
    state = AsyncData(
      current
          .map((c) => c.id == conversationId ? c.copyWith(unreadCount: 0) : c)
          .toList(),
    );
  }
}

final conversationsProvider =
    AsyncNotifierProvider<ConversationsNotifier, List<ConversationModel>>(
  ConversationsNotifier.new,
);

class ThreadState {
  const ThreadState({
    required this.messages,
    required this.isPeerTyping,
    this.nextCursor,
  });

  final List<MessageModel> messages;
  final bool isPeerTyping;
  final String? nextCursor;

  ThreadState copyWith({
    List<MessageModel>? messages,
    bool? isPeerTyping,
    String? nextCursor,
  }) {
    return ThreadState(
      messages: messages ?? this.messages,
      isPeerTyping: isPeerTyping ?? this.isPeerTyping,
      nextCursor: nextCursor ?? this.nextCursor,
    );
  }
}

class ChatThreadNotifier extends FamilyAsyncNotifier<ThreadState, String> {
  final List<StreamSubscription<dynamic>> _subs = [];
  final _uuid = const Uuid();
  Timer? _typingResetTimer;

  @override
  FutureOr<ThreadState> build(String conversationId) async {
    ref.onDispose(() {
      for (final s in _subs) {
        s.cancel();
      }
      _subs.clear();
      _typingResetTimer?.cancel();
    });

    final conv = ref
        .read(conversationsProvider)
        .valueOrNull
        ?.where((c) => c.id == conversationId)
        .firstOrNull;
    final peerPubKey = conv?.peer?.publicIdentityKey;

    final page = await ref.read(chatRepositoryProvider).fetchMessages(conversationId);
    final decrypted = await Future.wait(
      page.items.map((m) => _decryptMessage(m, peerPubKey)),
    );

    _listenThreadEvents(conversationId, peerPubKey);
    await markAsRead(conversationId);

    return ThreadState(
      messages: decrypted,
      isPeerTyping: false,
      nextCursor: page.nextCursor,
    );
  }

  Future<MessageModel> _decryptMessage(MessageModel m, String? peerPubKey) async {
    final e2ee = ref.read(e2eeServiceProvider);
    final text = m.isDeletedForEveryone
        ? 'This message was deleted'
        : await e2ee.decryptText(
            ciphertextB64: m.ciphertext,
            nonceB64: m.nonce,
            peerPublicKeyB64: peerPubKey,
          );
    ReplyPreviewModel? reply = m.replyTo;
    if (reply != null) {
      final replyText = reply.deletedForEveryoneAt != null
          ? 'This message was deleted'
          : await e2ee.decryptText(
              ciphertextB64: reply.ciphertext,
              nonceB64: reply.nonce,
              peerPublicKeyB64: peerPubKey,
            );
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

  void _listenThreadEvents(String conversationId, String? peerPubKey) {
    final socket = ref.read(socketServiceProvider);

    _subs.add(
      socket.onNewMessage.listen((raw) async {
        final incoming = MessageModel.fromJson(raw);
        if (incoming.conversationId != conversationId) return;
        final decrypted = await _decryptMessage(incoming, peerPubKey);
        final current = state.valueOrNull;
        if (current == null) return;
        if (current.messages.any((m) => m.id == decrypted.id)) return;
        state = AsyncData(
          current.copyWith(messages: [decrypted, ...current.messages]),
        );
        await markAsRead(conversationId);
      }),
    );

    _subs.add(
      socket.onDelivered.listen((raw) {
        if (raw['conversationId'] != conversationId) return;
        final messageId = raw['messageId'] as String?;
        final userId = raw['userId'] as String?;
        final deliveredAt = DateTime.tryParse((raw['deliveredAt'] as String?) ?? '');
        if (messageId == null || userId == null || deliveredAt == null) return;
        _updateReceipt(messageId, userId, deliveredAt: deliveredAt);
      }),
    );

    _subs.add(
      socket.onRead.listen((raw) {
        if (raw['conversationId'] != conversationId) return;
        final readerId = raw['readerId'] as String?;
        final ids = (raw['messageIds'] as List<dynamic>? ?? const []).cast<String>();
        final readAt = DateTime.tryParse((raw['readAt'] as String?) ?? '');
        if (readerId == null || readAt == null) return;
        for (final id in ids) {
          _updateReceipt(id, readerId, deliveredAt: readAt, readAt: readAt);
        }
      }),
    );

    _subs.add(
      socket.onDeleted.listen((raw) {
        if (raw['conversationId'] != conversationId) return;
        final messageId = raw['messageId'] as String?;
        final deletedAt = DateTime.tryParse((raw['deletedForEveryoneAt'] as String?) ?? '');
        if (messageId == null || deletedAt == null) return;
        final current = state.valueOrNull;
        if (current == null) return;
        state = AsyncData(
          current.copyWith(
            messages: current.messages.map((m) {
              if (m.id != messageId) return m;
              return m.copyWith(
                deletedForEveryoneAt: deletedAt,
                decryptedText: 'This message was deleted',
              );
            }).toList(),
          ),
        );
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
          _typingResetTimer = Timer(const Duration(seconds: 5), () {
            final latest = state.valueOrNull;
            if (latest != null) {
              state = AsyncData(latest.copyWith(isPeerTyping: false));
            }
          });
        }
      }),
    );
  }

  void _updateReceipt(
    String messageId,
    String userId, {
    DateTime? deliveredAt,
    DateTime? readAt,
  }) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(
      current.copyWith(
        messages: current.messages.map((m) {
          if (m.id != messageId) return m;
          final receipts = [...m.receipts];
          final idx = receipts.indexWhere((r) => r.userId == userId);
          final updated = MessageReceiptModel(
            messageId: messageId,
            userId: userId,
            deliveredAt: deliveredAt ?? (idx >= 0 ? receipts[idx].deliveredAt : null),
            readAt: readAt ?? (idx >= 0 ? receipts[idx].readAt : null),
          );
          if (idx >= 0) {
            receipts[idx] = updated;
          } else {
            receipts.add(updated);
          }
          return m.copyWith(receipts: receipts);
        }).toList(),
      ),
    );
  }

  Future<void> markAsRead(String conversationId) async {
    ref.read(conversationsProvider.notifier).clearUnreadLocally(conversationId);
    final socket = ref.read(socketServiceProvider);
    if (socket.isConnected) {
      socket.emit('message:read', {'conversationId': conversationId});
    } else {
      await ref.read(chatRepositoryProvider).markConversationRead(conversationId);
    }
  }

  Future<void> sendText({
    required String conversationId,
    required String text,
    required String? peerPublicKey,
    MessageModel? replyTo,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    final e2ee = ref.read(e2eeServiceProvider);
    final encrypted = await e2ee.encryptText(
      plaintext: trimmed,
      peerPublicKeyB64: peerPublicKey,
    );

    final clientMsgId = _uuid.v4();
    final payload = {
      'conversationId': conversationId,
      'clientMsgId': clientMsgId,
      'type': 'TEXT',
      'ciphertext': encrypted.ciphertextB64,
      'nonce': encrypted.nonceB64,
      'ephemeralPubKey': encrypted.ephemeralPubKeyB64,
      if (replyTo != null) 'replyToId': replyTo.id,
    };

    MessageModel serverMsg;
    final socket = ref.read(socketServiceProvider);
    final ack = await socket.emitWithAck('message:send', payload);
    if (ack != null && ack['ok'] == true && ack['message'] is Map) {
      serverMsg = MessageModel.fromJson(
        Map<String, dynamic>.from(ack['message'] as Map),
      );
    } else {
      serverMsg = await ref.read(chatRepositoryProvider).sendMessageRest(
            conversationId: conversationId,
            clientMsgId: clientMsgId,
            type: 'TEXT',
            ciphertext: encrypted.ciphertextB64,
            nonce: encrypted.nonceB64,
            ephemeralPubKey: encrypted.ephemeralPubKeyB64,
            replyToId: replyTo?.id,
          );
    }

    final decryptedMsg = serverMsg.copyWith(decryptedText: trimmed);
    final current = state.valueOrNull;
    if (current != null && !current.messages.any((m) => m.id == decryptedMsg.id)) {
      state = AsyncData(
        current.copyWith(messages: [decryptedMsg, ...current.messages]),
      );
    }
    await ref.read(conversationsProvider.notifier).refresh();
  }

  Future<void> sendMedia({
    required String conversationId,
    required File file,
    required bool isVideo,
    required String caption,
    required String? peerPublicKey,
    void Function(double progress)? onProgress,
  }) async {
    final mimeType = isVideo ? 'video/mp4' : 'image/jpeg';
    final mediaId = await ref.read(mediaRepositoryProvider).uploadEncryptedMedia(
          conversationId: conversationId,
          file: file,
          mimeType: mimeType,
          peerPublicKey: peerPublicKey,
          onProgress: onProgress,
        );

    final label = caption.trim().isNotEmpty
        ? caption.trim()
        : (isVideo ? '[Video]' : '[Photo]');

    final e2ee = ref.read(e2eeServiceProvider);
    final encrypted = await e2ee.encryptText(
      plaintext: label,
      peerPublicKeyB64: peerPublicKey,
    );

    final clientMsgId = _uuid.v4();
    final msg = await ref.read(chatRepositoryProvider).sendMessageRest(
          conversationId: conversationId,
          clientMsgId: clientMsgId,
          type: isVideo ? 'VIDEO' : 'IMAGE',
          ciphertext: encrypted.ciphertextB64,
          nonce: encrypted.nonceB64,
          ephemeralPubKey: encrypted.ephemeralPubKeyB64,
          attachmentIds: [mediaId],
        );

    final decryptedMsg = msg.copyWith(decryptedText: label);
    final current = state.valueOrNull;
    if (current != null && !current.messages.any((m) => m.id == decryptedMsg.id)) {
      state = AsyncData(
        current.copyWith(messages: [decryptedMsg, ...current.messages]),
      );
    }
    await ref.read(conversationsProvider.notifier).refresh();
  }

  Future<void> deleteMessage(String messageId, {required String scope}) async {
    await ref.read(chatRepositoryProvider).deleteMessage(messageId, scope: scope);
    final current = state.valueOrNull;
    if (current == null) return;
    if (scope == 'me') {
      state = AsyncData(
        current.copyWith(
          messages: current.messages.where((m) => m.id != messageId).toList(),
        ),
      );
    } else {
      state = AsyncData(
        current.copyWith(
          messages: current.messages
              .map(
                (m) => m.id == messageId
                    ? m.copyWith(
                        deletedForEveryoneAt: DateTime.now(),
                        decryptedText: 'This message was deleted',
                      )
                    : m,
              )
              .toList(),
        ),
      );
    }
  }

  void setTyping(String conversationId, bool isTyping) {
    final socket = ref.read(socketServiceProvider);
    socket.emit(isTyping ? 'typing:start' : 'typing:stop', {
      'conversationId': conversationId,
    });
  }
}

final chatThreadProvider = AsyncNotifierProvider.family<ChatThreadNotifier, ThreadState, String>(
  ChatThreadNotifier.new,
);
