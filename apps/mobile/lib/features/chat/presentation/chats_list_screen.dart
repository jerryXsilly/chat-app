import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../core/crypto/e2ee_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/widgets/user_avatar.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../settings/presentation/link_device.dart';
import 'chat_controller.dart';
import 'inbox.dart';

String _timeLabel(DateTime? at) {
  if (at == null) return '';
  final local = at.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(local.year, local.month, local.day);
  if (day == today) return DateFormat.jm().format(local);
  if (day == today.subtract(const Duration(days: 1))) return 'Yesterday';
  if (today.difference(day).inDays < 7) return DateFormat.E().format(local);
  return DateFormat.yMd().format(local);
}

class ChatsListScreen extends ConsumerStatefulWidget {
  const ChatsListScreen({super.key});

  @override
  ConsumerState<ChatsListScreen> createState() => _ChatsListScreenState();
}

class _ChatsListScreenState extends ConsumerState<ChatsListScreen> {
  String _searchQuery = '';

  @override
  Widget build(BuildContext context) {
    final conversationsAsync = ref.watch(conversationsProvider);
    final currentUserId = ref.watch(authControllerProvider).valueOrNull?.id;
    final unreadNotifications = ref.watch(unreadNotificationsProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Chats'),
        actions: [
          IconButton(
            tooltip: unreadNotifications > 0 ? 'Notifications, $unreadNotifications unread' : 'Notifications',
            icon: Badge(
              isLabelVisible: unreadNotifications > 0,
              label: Text(unreadNotifications > 99 ? '99+' : '$unreadNotifications'),
              child: const Icon(Icons.notifications_outlined),
            ),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const Inbox())),
          ),
          IconButton(
            tooltip: 'New chat',
            icon: const Icon(Icons.edit_square),
            onPressed: () => context.push('/users/search'),
          ),
        ],
      ),
      body: Column(
        children: [
          if (!ref.read(e2eeServiceProvider).ready)
            ListTile(
              leading: const Icon(Icons.key),
              title: const Text('Link chat keys'),
              subtitle: const Text('Restore encrypted chats from your original device.'),
              onTap: () => linkDevice(context, ref),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: TextField(
              onChanged: (v) => setState(() => _searchQuery = v.trim().toLowerCase()),
              decoration: const InputDecoration(
                hintText: 'Search conversations',
                prefixIcon: Icon(Icons.search_rounded),
                isDense: true,
              ),
            ),
          ),
          Expanded(
            child: conversationsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.cloud_off_rounded, size: 40),
                      const SizedBox(height: 12),
                      Text(ApiClient.parseError(err).message, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      FilledButton.tonal(
                        onPressed: () => ref.invalidate(conversationsProvider),
                        child: const Text('Try again'),
                      ),
                    ],
                  ),
                ),
              ),
              data: (conversations) {
                final filtered = conversations.where((c) {
                  if (_searchQuery.isEmpty) return true;
                  final name = c.peer?.displayName.toLowerCase() ?? '';
                  final handle = c.peer?.username.toLowerCase() ?? '';
                  final preview = c.lastMessagePreview?.toLowerCase() ?? '';
                  return name.contains(_searchQuery) || handle.contains(_searchQuery) || preview.contains(_searchQuery);
                }).toList();

                if (filtered.isEmpty) {
                  return RefreshIndicator(
                    onRefresh: () => ref.read(conversationsProvider.notifier).refresh(),
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(28),
                      children: [
                        const SizedBox(height: 60),
                        Icon(Icons.forum_outlined, size: 46, color: theme.colorScheme.primary),
                        const SizedBox(height: 12),
                        Text(
                          _searchQuery.isEmpty ? 'No conversations yet' : 'No matching conversations',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 12),
                        Center(
                          child: FilledButton.icon(
                            onPressed: () => context.push('/users/search'),
                            icon: const Icon(Icons.person_search_rounded),
                            label: const Text('Find people'),
                          ),
                        ),
                      ],
                    ),
                  );
                }

                return RefreshIndicator(
                  onRefresh: () => ref.read(conversationsProvider.notifier).refresh(),
                  child: ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const Divider(height: 1, indent: 78),
                    itemBuilder: (context, index) {
                      final conv = filtered[index];
                      final peer = conv.peer;
                      final displayName = peer?.displayName ?? 'Vela user';
                      final isMine = conv.lastMessageSenderId == currentUserId;
                      final preview = conv.lastMessagePreview ?? 'Start an encrypted chat';
                      final unread = conv.unreadCount;

                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                        leading: peer == null
                            ? const CircleAvatar(radius: 26, child: Icon(Icons.person_outline))
                            : UserAvatar(
                                userId: peer.userId,
                                name: displayName,
                                objectKey: peer.avatarObjectKey,
                                radius: 26,
                                online: peer.isOnline,
                              ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                            Text(
                              _timeLabel(conv.lastMessageAt),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: unread > 0
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.onSurface.withValues(alpha: 0.6),
                              ),
                            ),
                          ],
                        ),
                        subtitle: Row(
                          children: [
                            Expanded(
                              child: Text(
                                isMine ? 'You: $preview' : preview,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: theme.colorScheme.onSurface.withValues(alpha: 0.68),
                                  fontWeight: unread > 0 ? FontWeight.w600 : FontWeight.normal,
                                ),
                              ),
                            ),
                            if (unread > 0)
                              Semantics(
                                label: '$unread unread',
                                child: Container(
                                  margin: const EdgeInsets.only(left: 8),
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.primary,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    unread > 99 ? '99+' : '$unread',
                                    style: TextStyle(
                                      color: theme.colorScheme.onPrimary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        onTap: () => context.push('/chat/${conv.id}'),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
