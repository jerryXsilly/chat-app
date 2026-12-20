import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/socket_service.dart';
import '../../../core/theme/vela_theme.dart';
import '../../../core/widgets/user_avatar.dart';
import '../data/calls_repository.dart';
import 'call_controller.dart';

/// "1:05" / "1:02:03".
String formatCallDuration(int seconds) {
  final d = Duration(seconds: seconds);
  final mm = (d.inMinutes % 60).toString().padLeft(d.inHours > 0 ? 2 : 1, '0');
  final ss = (d.inSeconds % 60).toString().padLeft(2, '0');
  return d.inHours > 0 ? '${d.inHours}:$mm:$ss' : '$mm:$ss';
}

/// Short human label for a call history entry.
String callOutcomeLabel(CallHistoryModel c) {
  final outgoing = c.direction == 'OUTGOING';
  switch (c.status) {
    case 'MISSED':
      return outgoing ? 'No answer' : 'Missed call';
    case 'REJECTED':
      return 'Declined';
    case 'FAILED':
      return 'Call failed';
    case 'RINGING':
      return 'Ringing';
    case 'CONNECTED':
      return 'In progress';
    default:
      if (c.durationSeconds > 0) {
        return '${outgoing ? 'Outgoing' : 'Incoming'} • ${formatCallDuration(c.durationSeconds)}';
      }
      return outgoing ? 'Cancelled' : 'Incoming';
  }
}

class CallsHistoryScreen extends ConsumerStatefulWidget {
  const CallsHistoryScreen({super.key});

  @override
  ConsumerState<CallsHistoryScreen> createState() => _CallsHistoryScreenState();
}

class _CallsHistoryScreenState extends ConsumerState<CallsHistoryScreen> {
  late Future<List<CallHistoryModel>> _future;
  final _subscriptions = <StreamSubscription<Object?>>[];
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _future = ref.read(callsRepositoryProvider).getHistory();
    final socket = ref.read(socketServiceProvider);
    _subscriptions
      ..add(socket.onConnected.listen((_) => _scheduleRefresh()))
      ..add(socket.onNotification.listen((n) {
        if ('${n['type']}'.contains('CALL')) _scheduleRefresh();
      }));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    for (final s in _subscriptions) {
      s.cancel();
    }
    super.dispose();
  }

  void _scheduleRefresh() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), () {
      if (mounted) _refresh();
    });
  }

  Future<void> _refresh() async {
    final next = ref.read(callsRepositoryProvider).getHistory();
    setState(() => _future = next);
    try {
      await next;
    } catch (_) {
      // Shown by the FutureBuilder.
    }
  }

  Future<void> _callBack(CallHistoryModel c, String name, {required bool video}) async {
    if (!ref.read(socketServiceProvider).isConnected) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You are offline. Calls need a connection to the Vela server.')),
      );
      return;
    }
    context.push('/call');
    if (ref.read(callControllerProvider).isActive) return;
    // Errors (busy, permission denied, blocked) are shown on the call screen.
    await ref
        .read(callControllerProvider.notifier)
        .startCall(conversationId: c.conversationId, peerName: name, video: video);
  }

  static String _dateLabel(DateTime when) {
    final local = when.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(local.year, local.month, local.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return DateFormat.jm().format(local);
    if (diff == 1) return 'Yesterday';
    if (diff < 7) return DateFormat.EEEE().format(local);
    return DateFormat.yMMMd().format(local);
  }

  @override
  Widget build(BuildContext context) {
    // Refresh after a call finishes so the newest entry appears.
    ref.listen(callControllerProvider.select((s) => s.isActive), (was, now) {
      if (was == true && !now) _scheduleRefresh();
    });

    return Scaffold(
      appBar: AppBar(title: const Text('Calls')),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: FutureBuilder<List<CallHistoryModel>>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting && !snap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.hasError) {
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(24),
                children: [
                  const SizedBox(height: 120),
                  Text(ApiClient.parseError(snap.error!).message, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  Center(child: FilledButton.tonal(onPressed: _refresh, child: const Text('Try again'))),
                ],
              );
            }
            final items = snap.data ?? [];
            if (items.isEmpty) {
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: const [
                  SizedBox(height: 160),
                  Icon(Icons.videocam_outlined, size: 48),
                  SizedBox(height: 12),
                  Center(child: Text('No calls yet')),
                  SizedBox(height: 4),
                  Center(child: Text('Start a voice or video call from any chat.')),
                ],
              );
            }
            return ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: items.length,
              separatorBuilder: (_, __) => const Divider(height: 1, indent: 72),
              itemBuilder: (context, i) {
                final c = items[i];
                final peer = c.peer;
                final name = peer?.displayName ?? 'Vela user';
                final missed = c.isMissed && c.direction != 'OUTGOING';
                final outcome = callOutcomeLabel(c);
                return ListTile(
                  leading: peer == null
                      ? const CircleAvatar(child: Icon(Icons.person_outline))
                      : UserAvatar(userId: peer.userId, name: name, objectKey: peer.avatarObjectKey),
                  title: Text(
                    name,
                    style: TextStyle(fontWeight: FontWeight.w700, color: missed ? VelaColors.danger : null),
                  ),
                  subtitle: Row(
                    children: [
                      Icon(
                        c.direction == 'OUTGOING' ? Icons.call_made_rounded : Icons.call_received_rounded,
                        size: 14,
                        color: missed ? VelaColors.danger : VelaColors.vaultShield,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '$outcome • ${_dateLabel(c.startedAt)}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  onTap: () => context.push('/chat/${c.conversationId}'),
                  trailing: peer == null
                      ? null
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Voice call $name',
                              icon: const Icon(Icons.call_outlined),
                              onPressed: () => _callBack(c, name, video: false),
                            ),
                            IconButton(
                              tooltip: 'Video call $name',
                              icon: const Icon(Icons.videocam_outlined),
                              onPressed: () => _callBack(c, name, video: true),
                            ),
                          ],
                        ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
