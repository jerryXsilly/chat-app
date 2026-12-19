import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/vela_theme.dart';
import '../data/calls_repository.dart';
import 'call_controller.dart';

class CallsHistoryScreen extends ConsumerStatefulWidget {
  const CallsHistoryScreen({super.key});

  @override
  ConsumerState<CallsHistoryScreen> createState() => _CallsHistoryScreenState();
}

class _CallsHistoryScreenState extends ConsumerState<CallsHistoryScreen> {
  late Future<List<CallHistoryModel>> _future;

  @override
  void initState() {
    super.initState();
    _future = ref.read(callsRepositoryProvider).getHistory();
  }

  Future<void> _refresh() async {
    setState(() {
      _future = ref.read(callsRepositoryProvider).getHistory();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Calls')),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: FutureBuilder<List<CallHistoryModel>>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.hasError) {
              return Center(child: Text(snap.error.toString()));
            }
            final items = snap.data ?? [];
            if (items.isEmpty) {
              return ListView(
                children: const [
                  SizedBox(height: 160),
                  Center(child: Text('No recent video calls')),
                ],
              );
            }
            return ListView.separated(
              itemCount: items.length,
              separatorBuilder: (_, __) => const Divider(height: 1, indent: 72),
              itemBuilder: (context, i) {
                final c = items[i];
                final name = c.peer?.displayName ?? 'Vela User';
                final isMissed = c.isMissed;
                return ListTile(
                  leading: CircleAvatar(
                    child: Text(name.isNotEmpty ? name[0].toUpperCase() : '?'),
                  ),
                  title: Text(
                    name,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: isMissed ? VelaColors.danger : null,
                    ),
                  ),
                  subtitle: Row(
                    children: [
                      Icon(
                        c.direction == 'OUTGOING'
                            ? Icons.call_made_rounded
                            : Icons.call_received_rounded,
                        size: 14,
                        color: isMissed ? VelaColors.danger : VelaColors.vaultShield,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${DateFormat.MMMd().add_jm().format(c.startedAt.toLocal())}'
                        '${c.durationSeconds > 0 ? ' • ${c.durationSeconds}s' : ''}',
                      ),
                    ],
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.videocam_outlined),
                    onPressed: () async {
                      await ref.read(callControllerProvider.notifier).startCall(
                            conversationId: c.conversationId,
                            peerName: name,
                          );
                      if (context.mounted) context.push('/call');
                    },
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
