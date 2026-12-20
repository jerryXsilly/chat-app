import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/socket_service.dart';
import '../../auth/presentation/auth_controller.dart';

/// One entry of the notification history kept by the server.
class NotificationEntry {
  const NotificationEntry({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    required this.createdAt,
    required this.read,
    this.conversationId,
  });

  final String id;
  final String type;
  final String title;
  final String body;
  final DateTime createdAt;
  final bool read;
  final String? conversationId;

  NotificationEntry markRead() => NotificationEntry(
        id: id,
        type: type,
        title: title,
        body: body,
        createdAt: createdAt,
        read: true,
        conversationId: conversationId,
      );

  factory NotificationEntry.fromJson(Map<String, dynamic> json) {
    final payload = json['payloadJson'];
    return NotificationEntry(
      id: json['id'] as String,
      type: (json['type'] as String?) ?? 'NEW_MESSAGE',
      title: (json['title'] as String?) ?? 'Vela',
      body: (json['bodyPreview'] as String?) ?? '',
      createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ?? DateTime.now(),
      read: json['readAt'] != null,
      conversationId: payload is Map ? payload['conversationId'] as String? : null,
    );
  }
}

class NotificationsNotifier extends AsyncNotifier<List<NotificationEntry>> {
  StreamSubscription<dynamic>? _sub;
  Timer? _debounce;

  @override
  FutureOr<List<NotificationEntry>> build() async {
    final user = ref.watch(authControllerProvider).valueOrNull;
    ref.onDispose(() {
      _sub?.cancel();
      _debounce?.cancel();
    });
    if (user == null) return [];
    final socket = ref.read(socketServiceProvider);
    _sub?.cancel();
    // New entries (and reconnects) refresh the list and the badge.
    _sub = _merge([socket.onNotification, socket.onConnected, socket.onReadSync]).listen((_) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 600), () => refresh().catchError((Object _) {}));
    });
    return _load();
  }

  Future<List<NotificationEntry>> _load() async {
    try {
      final res = await ref.read(apiClientProvider).dio.get<List<dynamic>>('/notifications');
      return [for (final e in res.data ?? const []) NotificationEntry.fromJson(Map<String, dynamic>.from(e as Map))];
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<void> refresh() async => state = AsyncData(await _load());

  Future<void> markRead(NotificationEntry entry) async {
    if (entry.read) return;
    await ref.read(apiClientProvider).dio.post<void>('/notifications/${entry.id}/read');
    final current = state.valueOrNull ?? const [];
    state = AsyncData([for (final n in current) n.id == entry.id ? n.markRead() : n]);
  }

  Future<void> markAllRead() async {
    try {
      await ref.read(apiClientProvider).dio.post<void>('/notifications/read-all');
    } catch (e) {
      throw ApiClient.parseError(e);
    }
    final current = state.valueOrNull ?? const [];
    state = AsyncData([for (final n in current) n.markRead()]);
    await ref.read(socketServiceProvider).alerts.clear();
  }
}

/// Minimal stream merge (avoids an extra package).
Stream<Object?> _merge(List<Stream<Object?>> streams) {
  late StreamController<Object?> controller;
  final subs = <StreamSubscription<Object?>>[];
  controller = StreamController<Object?>(
    onListen: () {
      for (final s in streams) {
        subs.add(s.listen(controller.add, onError: controller.addError));
      }
    },
    onCancel: () async {
      for (final s in subs) {
        await s.cancel();
      }
    },
  );
  return controller.stream;
}

final notificationsProvider =
    AsyncNotifierProvider<NotificationsNotifier, List<NotificationEntry>>(NotificationsNotifier.new);

final unreadNotificationsProvider = Provider<int>((ref) {
  final list = ref.watch(notificationsProvider).valueOrNull ?? const [];
  return list.where((n) => !n.read).length;
});

class Inbox extends ConsumerWidget {
  const Inbox({super.key});

  IconData _icon(String type) => switch (type) {
        'MISSED_CALL' => Icons.phone_missed_rounded,
        'INCOMING_CALL' => Icons.videocam_outlined,
        'SECURITY_ALERT' => Icons.security_rounded,
        _ => Icons.chat_bubble_outline_rounded,
      };

  String _when(DateTime at) {
    final local = at.toLocal();
    final now = DateTime.now();
    if (local.year == now.year && local.month == now.month && local.day == now.day) {
      return DateFormat.jm().format(local);
    }
    return DateFormat.MMMd().format(local);
  }

  Future<void> _open(BuildContext context, WidgetRef ref, NotificationEntry n) async {
    try {
      await ref.read(notificationsProvider.notifier).markRead(n);
    } catch (_) {
      // Opening still works offline; the entry stays unread.
    }
    if (!context.mounted) return;
    if (n.conversationId != null && n.type == 'NEW_MESSAGE') {
      context.push('/chat/${n.conversationId}');
    } else if (n.type == 'MISSED_CALL' || n.type == 'INCOMING_CALL') {
      context.push('/calls');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(notificationsProvider);
    final unread = ref.watch(unreadNotificationsProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          if (unread > 0)
            TextButton(
              onPressed: () async {
                try {
                  await ref.read(notificationsProvider.notifier).markAllRead();
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ApiClient.parseError(e).message)));
                  }
                }
              },
              child: const Text('Mark all read'),
            ),
        ],
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(ApiClient.parseError(e).message, textAlign: TextAlign.center),
                const SizedBox(height: 12),
                FilledButton.tonal(
                  onPressed: () => ref.invalidate(notificationsProvider),
                  child: const Text('Try again'),
                ),
              ],
            ),
          ),
        ),
        data: (items) => RefreshIndicator(
          onRefresh: () => ref.read(notificationsProvider.notifier).refresh(),
          child: items.isEmpty
              ? ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: const [
                    SizedBox(height: 160),
                    Icon(Icons.notifications_none_rounded, size: 46),
                    SizedBox(height: 12),
                    Center(child: Text('No notifications yet')),
                  ],
                )
              : ListView.separated(
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const Divider(height: 1, indent: 72),
                  itemBuilder: (context, i) {
                    final n = items[i];
                    return ListTile(
                      leading: CircleAvatar(
                        backgroundColor: theme.colorScheme.primaryContainer,
                        child: Icon(_icon(n.type), color: theme.colorScheme.onPrimaryContainer),
                      ),
                      title: Text(n.title, style: TextStyle(fontWeight: n.read ? FontWeight.normal : FontWeight.w700)),
                      subtitle: Text(n.body, maxLines: 2, overflow: TextOverflow.ellipsis),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(_when(n.createdAt), style: theme.textTheme.bodySmall),
                          if (!n.read) ...[
                            const SizedBox(height: 6),
                            Semantics(
                              label: 'Unread',
                              child: Container(
                                width: 9,
                                height: 9,
                                decoration: BoxDecoration(color: theme.colorScheme.primary, shape: BoxShape.circle),
                              ),
                            ),
                          ],
                        ],
                      ),
                      onTap: () => _open(context, ref, n),
                    );
                  },
                ),
        ),
      ),
    );
  }
}
