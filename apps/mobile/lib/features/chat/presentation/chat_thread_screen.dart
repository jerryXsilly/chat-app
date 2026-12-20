import 'dart:async';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import '../../../core/crypto/e2ee_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/socket_service.dart';
import '../../../core/platform/device_files.dart';
import '../../../core/theme/vela_theme.dart';
import '../../../core/widgets/user_avatar.dart';
import '../../auth/data/auth_models.dart';
import '../../auth/data/auth_repository.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../calls/presentation/call_controller.dart';
import '../../media/data/media_repository.dart';
import '../../media/presentation/media_preview_sheet.dart';
import '../../media/presentation/media_viewer_screen.dart';
import '../../settings/presentation/link_device.dart';
import '../data/chat_models.dart';
import 'chat_controller.dart';

String friendlyError(Object e) {
  if (e is DeviceFilesException) return e.message;
  return ApiClient.parseError(e).message;
}

/// "online", "last seen today at 14:05", "last seen 3 Mar at 09:12".
String presenceLabel(UserProfileModel? peer) {
  if (peer == null) return 'end-to-end encrypted';
  if (peer.isOnline) return 'online';
  final seen = peer.lastSeenAt?.toLocal();
  if (seen == null) return 'end-to-end encrypted';
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(seen.year, seen.month, seen.day);
  final time = DateFormat.jm().format(seen);
  if (day == today) return 'last seen today at $time';
  if (day == today.subtract(const Duration(days: 1))) return 'last seen yesterday at $time';
  return 'last seen ${DateFormat.MMMd().format(seen)} at $time';
}

class ChatThreadScreen extends ConsumerStatefulWidget {
  const ChatThreadScreen({super.key, required this.conversationId});

  final String conversationId;

  @override
  ConsumerState<ChatThreadScreen> createState() => _ChatThreadScreenState();
}

class _ChatThreadScreenState extends ConsumerState<ChatThreadScreen> with WidgetsBindingObserver {
  final _composerController = TextEditingController();
  final _searchController = TextEditingController();
  late final ConversationsNotifier _conversations;
  MessageModel? _replyingTo;
  bool _showSearch = false;
  String _searchFilter = '';
  Timer? _typingIdle;
  bool _sending = false;
  double? _uploadProgress;

  ChatThreadNotifier get _thread => ref.read(chatThreadProvider(widget.conversationId).notifier);

  @override
  void initState() {
    super.initState();
    _conversations = ref.read(conversationsProvider.notifier);
    _conversations.activeConversationId = widget.conversationId;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_conversations.activeConversationId == widget.conversationId) {
      _conversations.activeConversationId = null;
    }
    _typingIdle?.cancel();
    _composerController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _thread.onAppResumed();
    } else if (state == AppLifecycleState.paused) {
      _thread.stopTyping();
    }
  }

  void _toast(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _onTextChanged(String value) {
    _thread.onComposerChanged(value);
    _typingIdle?.cancel();
    if (value.trim().isNotEmpty) {
      _typingIdle = Timer(const Duration(seconds: 4), () => _thread.stopTyping());
    }
  }

  Future<void> _send() async {
    final text = _composerController.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await _thread.sendText(text: text, replyTo: _replyingTo);
      _composerController.clear();
      if (mounted) setState(() => _replyingTo = null);
    } catch (e) {
      // The text stays in the composer so nothing is lost while offline.
      _toast('Not sent. ${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pickAndSendMedia({required ImageSource source, required bool isVideo}) async {
    final picker = ImagePicker();
    final XFile? picked;
    try {
      picked = isVideo
          ? await picker.pickVideo(source: source, maxDuration: const Duration(minutes: 5))
          : await picker.pickImage(source: source, imageQuality: 85, maxWidth: 1920);
    } catch (_) {
      _toast(source == ImageSource.camera
          ? 'Vela needs camera access to take photos. Allow it in Android settings.'
          : 'Vela could not open your gallery. Allow photo access in Android settings.');
      return;
    }
    if (picked == null || !mounted) return;

    final file = File(picked.path);
    final caption = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => MediaPreviewDialog(file: file, isVideo: isVideo),
      ),
    );
    if (caption == null || !mounted) return;
    await _upload(() => _thread.sendAttachment(
          file: file,
          kind: isVideo ? AttachmentKind.video : AttachmentKind.image,
          caption: caption,
          replyTo: _replyingTo,
          onProgress: _onProgress,
        ));
  }

  Future<void> _pickAndSendFile() async {
    final PickedDeviceFile? picked;
    try {
      picked = await ref.read(deviceFilesProvider).pick();
    } catch (e) {
      _toast(friendlyError(e));
      return;
    }
    if (picked == null || !mounted) return;
    final file = picked;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Send file?'),
        content: Text('${file.name}\n${formatBytes(file.sizeBytes)}\n\nThe file is end-to-end encrypted before upload.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Send')),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      unawaited(File(file.path).delete().then((_) {}, onError: (Object _) {}));
      return;
    }
    await _upload(() => _thread.sendAttachment(
          file: File(file.path),
          kind: AttachmentKind.file,
          caption: '',
          fileName: file.name,
          fileMimeType: file.mimeType,
          replyTo: _replyingTo,
          onProgress: _onProgress,
        ));
    unawaited(File(file.path).delete().then((_) {}, onError: (Object _) {}));
  }

  void _onProgress(double p) {
    if (mounted) setState(() => _uploadProgress = p.clamp(0.02, 1.0));
  }

  Future<void> _upload(Future<void> Function() run) async {
    setState(() => _uploadProgress = 0.02);
    try {
      await run();
      if (mounted) setState(() => _replyingTo = null);
    } catch (e) {
      _toast('Not sent. ${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _uploadProgress = null);
    }
  }

  void _showAttachmentMenu() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take photo'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSendMedia(source: ImageSource.camera, isVideo: false);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Photo from gallery'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSendMedia(source: ImageSource.gallery, isVideo: false);
              },
            ),
            ListTile(
              leading: const Icon(Icons.video_library_outlined),
              title: const Text('Video from gallery'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSendMedia(source: ImageSource.gallery, isVideo: true);
              },
            ),
            ListTile(
              leading: const Icon(Icons.attach_file_rounded),
              title: const Text('Document or other file'),
              subtitle: const Text('Up to 64 MB'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSendFile();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteMessage(MessageModel msg, String scope) async {
    if (scope == 'everyone') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Delete for everyone?'),
          content: const Text('The message and any attachment are removed for both of you.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: VelaColors.danger),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    try {
      await _thread.deleteMessage(msg.id, scope: scope);
    } catch (e) {
      _toast('Not deleted. ${friendlyError(e)}');
    }
  }

  Future<void> _showMessageActions(MessageModel msg, bool isMine) async {
    final copyable = !msg.isDeletedForEveryone && msg.displayText.isNotEmpty;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!msg.isDeletedForEveryone)
              ListTile(
                leading: const Icon(Icons.reply_rounded),
                title: const Text('Reply'),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() => _replyingTo = msg);
                },
              ),
            if (copyable)
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: const Text('Copy text'),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: msg.displayText));
                  Navigator.pop(ctx);
                  _toast('Copied');
                },
              ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded),
              title: const Text('Delete for me'),
              onTap: () {
                Navigator.pop(ctx);
                _deleteMessage(msg, 'me');
              },
            ),
            if (isMine && !msg.isDeletedForEveryone)
              ListTile(
                leading: const Icon(Icons.delete_forever_rounded, color: VelaColors.danger),
                title: const Text('Delete for everyone', style: TextStyle(color: VelaColors.danger)),
                onTap: () {
                  Navigator.pop(ctx);
                  _deleteMessage(msg, 'everyone');
                },
              ),
          ],
        ),
      ),
    );
  }

  List<String> _alternateKeys(ThreadState state) => peerKeysFrom(state.messages, state.conversation?.peer?.userId).toList();

  void _openMedia(ThreadState state, MessageModel msg) {
    final peerKey = state.peerPublicKey;
    if (peerKey == null || msg.attachments.isEmpty) return;
    final att = msg.attachments.first;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MediaViewerScreen(
          mediaId: att.id,
          peerPublicKey: peerKey,
          alternatePeerKeys: _alternateKeys(state),
          isVideo: att.isVideo || msg.type == 'VIDEO',
        ),
      ),
    );
  }

  Future<void> _openFile(ThreadState state, MessageModel msg) async {
    final info = msg.fileInfo;
    final peerKey = state.peerPublicKey;
    if (info == null || peerKey == null || msg.attachments.isEmpty) return;
    final progress = ValueNotifier<double>(0);
    final navigator = Navigator.of(context, rootNavigator: true);
    showDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        content: ValueListenableBuilder<double>(
          valueListenable: progress,
          builder: (_, value, __) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(value: value > 0 ? value : null),
              const SizedBox(height: 12),
              Text('Downloading and decrypting ${info.name}…', textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
    ({File localFile, String mimeType})? result;
    Object? error;
    try {
      result = await ref.read(mediaRepositoryProvider).downloadAndDecryptMedia(
            mediaId: msg.attachments.first.id,
            peerPublicKey: peerKey,
            alternatePeerKeys: _alternateKeys(state),
            fileName: info.name,
            onProgress: (p) => progress.value = p,
          );
    } catch (e) {
      error = e;
    }
    navigator.pop();
    progress.dispose();
    if (!mounted) return;
    if (result == null) {
      _toast('Could not open the file. ${friendlyError(error ?? 'Unknown error')}');
      return;
    }
    final file = result.localFile;
    final files = ref.read(deviceFilesProvider);
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.insert_drive_file_outlined),
              title: Text(info.name, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(info.readableSize),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.open_in_new_rounded),
              title: const Text('Open with…'),
              onTap: () async {
                Navigator.pop(ctx);
                try {
                  await files.open(path: file.path, mimeType: info.mimeType);
                } catch (e) {
                  _toast(friendlyError(e));
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.save_alt_rounded),
              title: const Text('Save to device'),
              onTap: () async {
                Navigator.pop(ctx);
                try {
                  final saved = await files.save(path: file.path, name: info.name, mimeType: info.mimeType);
                  if (saved) _toast('File saved');
                } catch (e) {
                  _toast(friendlyError(e));
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  void _toggleSearch() {
    setState(() {
      _showSearch = !_showSearch;
      if (!_showSearch) {
        _searchFilter = '';
        _searchController.clear();
      }
    });
  }

  Future<void> _startCall(ConversationModel? conv, {bool video = true}) async {
    final peerName = conv?.peer?.displayName ?? 'Contact';
    if (!ref.read(socketServiceProvider).isConnected) {
      _toast('You are offline. Calls need a connection to the Vela server.');
      return;
    }
    if (ref.read(callControllerProvider).isActive) {
      context.push('/call');
      return;
    }
    context.push('/call');
    // Errors (busy, permission denied) are shown on the call screen.
    await ref.read(callControllerProvider.notifier).startCall(
          conversationId: widget.conversationId,
          peerName: peerName,
          video: video,
        );
  }

  Future<void> _toggleBlock(ConversationModel conv) async {
    final peer = conv.peer;
    if (peer == null) return;
    final repo = ref.read(authRepositoryProvider);
    if (conv.blockedByMe) {
      try {
        await repo.unblockUser(peer.userId);
        await _thread.reloadConversation();
        _toast('${peer.displayName} unblocked');
      } catch (e) {
        _toast(friendlyError(e));
      }
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Block ${peer.displayName}?'),
        content: const Text('Blocked people cannot message or call you, and they will not see your online status. You can unblock them later in Settings.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: VelaColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Block'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await repo.blockUser(peer.userId);
      await _thread.reloadConversation();
      _toast('${peer.displayName} blocked');
    } catch (e) {
      _toast(friendlyError(e));
    }
  }

  Future<void> _report(ConversationModel conv) async {
    final peer = conv.peer;
    if (peer == null) return;
    const reasons = ['Spam', 'Harassment or bullying', 'Inappropriate content', 'Impersonation', 'Other'];
    var reason = reasons.first;
    final detailsCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text('Report ${peer.displayName}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Reports go to the operator of this Vela server. Message contents stay encrypted and are not included.'),
                const SizedBox(height: 8),
                RadioGroup<String>(
                  groupValue: reason,
                  onChanged: (v) => update(() => reason = v ?? reason),
                  child: Column(
                    children: [
                      for (final r in reasons) RadioListTile<String>(value: r, title: Text(r), dense: true),
                    ],
                  ),
                ),
                TextField(
                  controller: detailsCtrl,
                  maxLength: 500,
                  maxLines: 3,
                  decoration: const InputDecoration(labelText: 'Details (optional)'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Report')),
          ],
        ),
      ),
    );
    final details = detailsCtrl.text.trim();
    detailsCtrl.dispose();
    if (ok != true) return;
    try {
      await ref.read(authRepositoryProvider).reportUser(userId: peer.userId, reason: reason, details: details);
      _toast('Report sent. Thank you.');
    } catch (e) {
      _toast(friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final listConv = ref
        .watch(conversationsProvider)
        .valueOrNull
        ?.where((c) => c.id == widget.conversationId)
        .firstOrNull;
    final threadAsync = ref.watch(chatThreadProvider(widget.conversationId));
    final thread = threadAsync.valueOrNull;
    final conv = thread?.conversation ?? listConv;
    final currentUserId = ref.watch(authControllerProvider).valueOrNull?.id;
    final theme = Theme.of(context);
    final peer = conv?.peer;
    final peerName = peer?.displayName ?? 'Private chat';
    final isTyping = thread?.isPeerTyping ?? false;
    final statusText = isTyping ? 'typing…' : presenceLabel(peer);
    final blocked = conv?.blocked ?? false;
    final hasKeys = ref.read(e2eeServiceProvider).ready;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: [
            if (peer != null) ...[
              UserAvatar(userId: peer.userId, name: peer.displayName, objectKey: peer.avatarObjectKey, radius: 18),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(peerName,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  Text(
                    statusText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: isTyping ? theme.colorScheme.primary : theme.colorScheme.onSurface.withValues(alpha: 0.65),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Voice call',
            icon: const Icon(Icons.call_outlined),
            onPressed: blocked || peer == null ? null : () => _startCall(conv, video: false),
          ),
          IconButton(
            tooltip: 'Video call',
            icon: const Icon(Icons.videocam_outlined),
            onPressed: blocked || peer == null ? null : () => _startCall(conv),
          ),
          PopupMenuButton<String>(
            tooltip: 'More options',
            onSelected: (action) {
              if (action == 'search') _toggleSearch();
              if (action == 'block') _toggleBlock(conv!);
              if (action == 'report') _report(conv!);
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'search', child: Text(_showSearch ? 'Close search' : 'Search this chat')),
              if (conv?.peer != null) ...[
                PopupMenuItem(value: 'block', child: Text(conv!.blockedByMe ? 'Unblock user' : 'Block user')),
                const PopupMenuItem(value: 'report', child: Text('Report user')),
              ],
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (!hasKeys)
            _Banner(
              icon: Icons.key_off_outlined,
              text: 'This device does not have your chat key yet, so messages cannot be read or sent.',
              action: 'Link chat keys',
              onAction: () => linkDevice(context, ref),
            ),
          if (thread?.peerKeyChanged ?? false)
            _Banner(
              icon: Icons.shield_outlined,
              text: '$peerName started new chat keys (for example on a new phone). New messages use the new key.',
              action: 'OK',
              onAction: () => _thread.acknowledgeKeyChange(),
            ),
          if (_showSearch)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: TextField(
                controller: _searchController,
                autofocus: true,
                onChanged: (v) => setState(() => _searchFilter = v.trim().toLowerCase()),
                decoration: InputDecoration(
                  hintText: 'Search loaded messages',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: IconButton(
                    tooltip: 'Close search',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: _toggleSearch,
                  ),
                  isDense: true,
                ),
              ),
            ),
          Expanded(
            child: threadAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => _ErrorState(
                message: friendlyError(err),
                onRetry: () => ref.invalidate(chatThreadProvider(widget.conversationId)),
              ),
              data: (state) {
                final visible = _searchFilter.isEmpty
                    ? state.messages
                    : state.messages.where((m) {
                        final haystack = '${m.displayText} ${m.fileInfo?.name ?? ''}'.toLowerCase();
                        return haystack.contains(_searchFilter);
                      }).toList();

                if (visible.isEmpty && (state.nextCursor == null || _searchFilter.isNotEmpty)) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        _searchFilter.isNotEmpty
                            ? 'No loaded messages match "$_searchFilter".'
                            : 'Messages are end-to-end encrypted. Say hello!',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  );
                }

                final showLoadMore = state.nextCursor != null && _searchFilter.isEmpty;
                return RefreshIndicator(
                  onRefresh: () => _thread.resync(),
                  child: ListView.builder(
                    reverse: true,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    itemCount: visible.length + (showLoadMore ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == visible.length) {
                        return Center(
                          child: TextButton(
                            onPressed: () async {
                              try {
                                await _thread.loadMore();
                              } catch (e) {
                                _toast(friendlyError(e));
                              }
                            },
                            child: const Text('Load earlier messages'),
                          ),
                        );
                      }
                      final msg = visible[index];
                      final isMine = msg.senderId == currentUserId;
                      final older = index + 1 < visible.length ? visible[index + 1] : null;
                      final bubble = _MessageBubble(
                        message: msg,
                        isMine: isMine,
                        onLongPress: () => _showMessageActions(msg, isMine),
                        onOpenAttachment: msg.attachments.isEmpty || state.peerPublicKey == null
                            ? null
                            : () => msg.type == 'FILE' ? _openFile(state, msg) : _openMedia(state, msg),
                      );
                      if (older != null && _sameDay(older.createdAt, msg.createdAt)) return bubble;
                      return Column(
                        children: [
                          _DayChip(date: msg.createdAt),
                          bubble,
                        ],
                      );
                    },
                  ),
                );
              },
            ),
          ),
          if (_replyingTo != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                border: Border(
                  top: BorderSide(color: theme.colorScheme.outline.withValues(alpha: 0.4)),
                  left: BorderSide(color: theme.colorScheme.primary, width: 4),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Replying to: ${_replyingTo!.preview}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Cancel reply',
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () => setState(() => _replyingTo = null),
                  ),
                ],
              ),
            ),
          if (_uploadProgress != null)
            Semantics(
              label: 'Uploading attachment',
              value: '${((_uploadProgress ?? 0) * 100).round()}%',
              child: LinearProgressIndicator(value: _uploadProgress),
            ),
          if (blocked)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    const Icon(Icons.block_rounded),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(conv!.blockedByMe
                          ? 'You blocked $peerName. Unblock to send messages.'
                          : 'You cannot message $peerName.'),
                    ),
                    if (conv.blockedByMe) TextButton(onPressed: () => _toggleBlock(conv), child: const Text('Unblock')),
                  ],
                ),
              ),
            )
          else
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Attach photo, video or file',
                      icon: const Icon(Icons.add_circle_outline_rounded),
                      onPressed: _uploadProgress != null || thread == null ? null : _showAttachmentMenu,
                    ),
                    Expanded(
                      child: TextField(
                        controller: _composerController,
                        onChanged: _onTextChanged,
                        minLines: 1,
                        maxLines: 5,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: const InputDecoration(hintText: 'Message…', isDense: true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: 'Send',
                      onPressed: _sending || thread == null ? null : _send,
                      icon: _sending
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.send_rounded),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

bool _sameDay(DateTime a, DateTime b) {
  final x = a.toLocal();
  final y = b.toLocal();
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

class _DayChip extends StatelessWidget {
  const _DayChip({required this.date});
  final DateTime date;

  @override
  Widget build(BuildContext context) {
    final local = date.toLocal();
    final now = DateTime.now();
    final String label;
    if (_sameDay(local, now)) {
      label = 'Today';
    } else if (_sameDay(local, now.subtract(const Duration(days: 1)))) {
      label = 'Yesterday';
    } else if (local.year == now.year) {
      label = DateFormat.MMMMd().format(local);
    } else {
      label = DateFormat.yMMMd().format(local);
    }
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
        child: Text(label, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.icon, required this.text, required this.action, required this.onAction});
  final IconData icon;
  final String text;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Icon(icon, color: scheme.onTertiaryContainer),
            const SizedBox(width: 12),
            Expanded(child: Text(text, style: TextStyle(color: scheme.onTertiaryContainer))),
            TextButton(onPressed: onAction, child: Text(action)),
          ],
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_rounded, size: 40),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton.tonal(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.isMine,
    required this.onLongPress,
    this.onOpenAttachment,
  });

  final MessageModel message;
  final bool isMine;
  final VoidCallback onLongPress;
  final VoidCallback? onOpenAttachment;

  String get _statusLabel {
    if (message.isRead) return 'Read';
    if (message.isDelivered) return 'Delivered';
    return 'Sent';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bubbleColor = isMine ? theme.colorScheme.primary : theme.colorScheme.surface;
    final textColor = isMine ? theme.colorScheme.onPrimary : theme.colorScheme.onSurface;
    final text = message.displayText;
    final file = message.fileInfo;
    final time = DateFormat.jm().format(message.createdAt.toLocal());

    Widget? attachment;
    if (message.attachments.isNotEmpty && !message.isDeletedForEveryone) {
      final isVideo = message.type == 'VIDEO';
      final IconData icon = file != null
          ? Icons.insert_drive_file_rounded
          : isVideo
              ? Icons.play_circle_fill_rounded
              : Icons.photo_rounded;
      final title = file != null
          ? file.name
          : isVideo
              ? 'Encrypted video'
              : 'Encrypted photo';
      final subtitle = file != null
          ? [file.readableSize, 'Tap to open'].where((s) => s.isNotEmpty).join(' • ')
          : isVideo
              ? 'Tap to play'
              : 'Tap to view';
      attachment = Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: InkWell(
          onTap: onOpenAttachment,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: textColor, size: 28),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: textColor, fontWeight: FontWeight.w600, fontSize: 13)),
                      Text(subtitle, style: TextStyle(color: textColor.withValues(alpha: 0.8), fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Semantics(
        label: '${isMine ? 'You' : 'They'} said ${message.preview}, $time${isMine ? ', $_statusLabel' : ''}',
        hint: 'Long press for options',
        child: GestureDetector(
          onLongPress: onLongPress,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
            decoration: BoxDecoration(
              color: bubbleColor,
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(18),
                topRight: const Radius.circular(18),
                bottomLeft: Radius.circular(isMine ? 18 : 4),
                bottomRight: Radius.circular(isMine ? 4 : 18),
              ),
              border: isMine ? null : Border.all(color: theme.colorScheme.outline.withValues(alpha: 0.4)),
            ),
            child: ExcludeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (message.replyTo != null)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        message.replyTo!.decryptedText ?? 'Reply',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: textColor.withValues(alpha: 0.85)),
                      ),
                    ),
                  if (attachment != null) attachment,
                  if (text.isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        text,
                        style: TextStyle(
                          color: textColor,
                          fontStyle: message.isDeletedForEveryone ? FontStyle.italic : FontStyle.normal,
                          fontSize: 15,
                        ),
                      ),
                    ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(time, style: TextStyle(fontSize: 11, color: textColor.withValues(alpha: 0.72))),
                      if (isMine) ...[
                        const SizedBox(width: 4),
                        Icon(
                          message.isRead || message.isDelivered ? Icons.done_all_rounded : Icons.check_rounded,
                          size: 15,
                          color: message.isRead ? Colors.lightBlueAccent : textColor.withValues(alpha: 0.8),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
