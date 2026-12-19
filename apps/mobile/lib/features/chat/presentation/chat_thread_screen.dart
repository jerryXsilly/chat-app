import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/vela_theme.dart';
import '../../auth/data/auth_repository.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../calls/presentation/call_controller.dart';
import '../../media/presentation/media_preview_sheet.dart';
import '../../media/presentation/media_viewer_screen.dart';
import '../data/chat_models.dart';
import 'chat_controller.dart';

class ChatThreadScreen extends ConsumerStatefulWidget {
  const ChatThreadScreen({super.key, required this.conversationId});

  final String conversationId;

  @override
  ConsumerState<ChatThreadScreen> createState() => _ChatThreadScreenState();
}

class _ChatThreadScreenState extends ConsumerState<ChatThreadScreen> {
  final _composerController = TextEditingController();
  final _searchController = TextEditingController();
  MessageModel? _replyingTo;
  bool _showSearch = false;
  String _searchFilter = '';
  Timer? _typingDebounce;
  bool _sending = false;
  double? _uploadProgress;

  @override
  void dispose() {
    _typingDebounce?.cancel();
    _composerController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onTextChanged(String value) {
    final notifier = ref.read(chatThreadProvider(widget.conversationId).notifier);
    notifier.setTyping(widget.conversationId, value.isNotEmpty);
    _typingDebounce?.cancel();
    if (value.isNotEmpty) {
      _typingDebounce = Timer(const Duration(seconds: 2), () {
        notifier.setTyping(widget.conversationId, false);
      });
    }
  }

  Future<void> _send(ConversationModel? conv) async {
    final text = _composerController.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await ref.read(chatThreadProvider(widget.conversationId).notifier).sendText(
            conversationId: widget.conversationId,
            text: text,
            peerPublicKey: conv?.peer?.publicIdentityKey,
            replyTo: _replyingTo,
          );
      _composerController.clear();
      setState(() => _replyingTo = null);
      ref
          .read(chatThreadProvider(widget.conversationId).notifier)
          .setTyping(widget.conversationId, false);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pickAndSendMedia(
    ConversationModel? conv, {
    required ImageSource source,
    required bool isVideo,
  }) async {
    final picker = ImagePicker();
    final XFile? picked = isVideo
        ? await picker.pickVideo(source: source)
        : await picker.pickImage(source: source, imageQuality: 85, maxWidth: 1920);
    if (picked == null || !mounted) return;

    final file = File(picked.path);
    final caption = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => MediaPreviewDialog(file: file, isVideo: isVideo),
      ),
    );
    if (caption == null || !mounted) return;

    setState(() => _uploadProgress = 0.01);
    try {
      await ref.read(chatThreadProvider(widget.conversationId).notifier).sendMedia(
            conversationId: widget.conversationId,
            file: file,
            isVideo: isVideo,
            caption: caption,
            peerPublicKey: conv?.peer?.publicIdentityKey,
            onProgress: (p) {
              if (mounted) setState(() => _uploadProgress = p);
            },
          );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    } finally {
      if (mounted) setState(() => _uploadProgress = null);
    }
  }

  void _showAttachmentMenu(ConversationModel? conv) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take Photo'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSendMedia(conv, source: ImageSource.camera, isVideo: false);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Photo from Gallery'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSendMedia(conv, source: ImageSource.gallery, isVideo: false);
              },
            ),
            ListTile(
              leading: const Icon(Icons.video_library_outlined),
              title: const Text('Video from Gallery'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSendMedia(conv, source: ImageSource.gallery, isVideo: true);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showMessageActions(MessageModel msg, bool isMine) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.reply_rounded),
              title: const Text('Reply'),
              onTap: () {
                Navigator.pop(ctx);
                setState(() => _replyingTo = msg);
              },
            ),
            if (!msg.isDeletedForEveryone && (msg.decryptedText?.isNotEmpty ?? false))
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: const Text('Copy Text'),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: msg.decryptedText ?? ''));
                  Navigator.pop(ctx);
                },
              ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded),
              title: const Text('Delete for Me'),
              onTap: () {
                Navigator.pop(ctx);
                ref
                    .read(chatThreadProvider(widget.conversationId).notifier)
                    .deleteMessage(msg.id, scope: 'me');
              },
            ),
            if (isMine && !msg.isDeletedForEveryone)
              ListTile(
                leading: const Icon(Icons.delete_forever_rounded, color: VelaColors.danger),
                title: const Text(
                  'Delete for Everyone',
                  style: TextStyle(color: VelaColors.danger),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  ref
                      .read(chatThreadProvider(widget.conversationId).notifier)
                      .deleteMessage(msg.id, scope: 'everyone');
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final conv = ref
        .watch(conversationsProvider)
        .valueOrNull
        ?.where((c) => c.id == widget.conversationId)
        .firstOrNull;
    final threadAsync = ref.watch(chatThreadProvider(widget.conversationId));
    final currentUserId = ref.watch(authControllerProvider).valueOrNull?.id;
    final theme = Theme.of(context);

    final peerName = conv?.peer?.displayName ?? 'Private Chat';
    final isTyping = threadAsync.valueOrNull?.isPeerTyping ?? false;
    final statusText = isTyping
        ? 'typing...'
        : (conv?.peer?.isOnline ?? false)
            ? 'online'
            : conv?.peer?.lastSeenAt != null
                ? 'last seen ${DateFormat.jm().format(conv!.peer!.lastSeenAt!.toLocal())}'
                : 'end-to-end encrypted';

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(peerName, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            Text(
              statusText,
              style: TextStyle(
                fontSize: 12,
                color: isTyping
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurface.withValues(alpha: 0.65),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Video Call',
            icon: const Icon(Icons.videocam_outlined),
            onPressed: () async {
              await ref.read(callControllerProvider.notifier).startCall(
                    conversationId: widget.conversationId,
                    peerName: peerName,
                  );
              if (context.mounted) context.push('/call');
            },
          ),
          IconButton(
            tooltip: 'Search chat',
            icon: Icon(_showSearch ? Icons.close_rounded : Icons.search_rounded),
            onPressed: () {
              setState(() {
                _showSearch = !_showSearch;
                if (!_showSearch) {
                  _searchFilter = '';
                  _searchController.clear();
                }
              });
            },
          ),
          if (conv?.peer != null)
            PopupMenuButton<String>(
              onSelected: (action) async {
                final repo = ref.read(authRepositoryProvider);
                if (action == 'block') {
                  await repo.blockUser(conv!.peer!.userId);
                  if (context.mounted) context.pop();
                } else if (action == 'report') {
                  await repo.reportUser(
                    userId: conv!.peer!.userId,
                    reason: 'Abuse or spam',
                  );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('User reported')),
                    );
                  }
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'block', child: Text('Block User')),
                PopupMenuItem(value: 'report', child: Text('Report User')),
              ],
            ),
        ],
      ),
      body: Column(
        children: [
          if (_showSearch)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: TextField(
                controller: _searchController,
                onChanged: (v) => setState(() => _searchFilter = v.trim().toLowerCase()),
                decoration: const InputDecoration(
                  hintText: 'Search messages in this chat',
                  prefixIcon: Icon(Icons.search_rounded),
                  isDense: true,
                ),
              ),
            ),
          Expanded(
            child: threadAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(child: Text(err.toString())),
              data: (state) {
                final visible = state.messages.where((m) {
                  if (_searchFilter.isEmpty) return true;
                  return (m.decryptedText ?? '').toLowerCase().contains(_searchFilter);
                }).toList();

                if (visible.isEmpty) {
                  return const Center(
                    child: Text('Messages are end-to-end encrypted. Say hello!'),
                  );
                }

                return ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  itemCount: visible.length,
                  itemBuilder: (context, index) {
                    final msg = visible[index];
                    final isMine = msg.senderId == currentUserId;
                    return _MessageBubble(
                      message: msg,
                      isMine: isMine,
                      onLongPress: () => _showMessageActions(msg, isMine),
                      onOpenMedia: msg.attachments.isNotEmpty && conv?.peer?.publicIdentityKey != null
                          ? () {
                              final att = msg.attachments.first;
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => MediaViewerScreen(
                                    mediaId: att.id,
                                    peerPublicKey: conv!.peer!.publicIdentityKey!,
                                    isVideo: att.isVideo || msg.type == 'VIDEO',
                                  ),
                                ),
                              );
                            }
                          : null,
                    );
                  },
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
                      'Replying to: ${_replyingTo!.decryptedText ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () => setState(() => _replyingTo = null),
                  ),
                ],
              ),
            ),
          if (_uploadProgress != null)
            LinearProgressIndicator(value: _uploadProgress),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Attach photo or video',
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    onPressed: () => _showAttachmentMenu(conv),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _composerController,
                      onChanged: _onTextChanged,
                      minLines: 1,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        hintText: 'Message...',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _sending ? null : () => _send(conv),
                    icon: const Icon(Icons.send_rounded),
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

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.isMine,
    required this.onLongPress,
    this.onOpenMedia,
  });

  final MessageModel message;
  final bool isMine;
  final VoidCallback onLongPress;
  final VoidCallback? onOpenMedia;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bubbleColor = isMine
        ? theme.colorScheme.primary
        : theme.colorScheme.surface;
    final textColor = isMine
        ? theme.colorScheme.onPrimary
        : theme.colorScheme.onSurface;

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: onLongPress,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.76,
          ),
          decoration: BoxDecoration(
            color: bubbleColor,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(18),
              topRight: const Radius.circular(18),
              bottomLeft: Radius.circular(isMine ? 18 : 4),
              bottomRight: Radius.circular(isMine ? 4 : 18),
            ),
            border: isMine
                ? null
                : Border.all(color: theme.colorScheme.outline.withValues(alpha: 0.4)),
          ),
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
              if (message.attachments.isNotEmpty && !message.isDeletedForEveryone)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: InkWell(
                    onTap: onOpenMedia,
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
                          Icon(
                            message.type == 'VIDEO'
                                ? Icons.play_circle_fill_rounded
                                : Icons.photo_rounded,
                            color: textColor,
                            size: 26,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              message.type == 'VIDEO'
                                  ? 'Encrypted Video • Tap to play'
                                  : 'Encrypted Photo • Tap to view',
                              style: TextStyle(
                                color: textColor,
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  message.decryptedText ?? '',
                  style: TextStyle(
                    color: textColor,
                    fontStyle:
                        message.isDeletedForEveryone ? FontStyle.italic : FontStyle.normal,
                    fontSize: 15,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    DateFormat.jm().format(message.createdAt.toLocal()),
                    style: TextStyle(
                      fontSize: 11,
                      color: textColor.withValues(alpha: 0.72),
                    ),
                  ),
                  if (isMine) ...[
                    const SizedBox(width: 4),
                    Icon(
                      message.isRead || message.isDelivered
                          ? Icons.done_all_rounded
                          : Icons.check_rounded,
                      size: 15,
                      color: message.isRead
                          ? Colors.lightBlueAccent
                          : textColor.withValues(alpha: 0.8),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
