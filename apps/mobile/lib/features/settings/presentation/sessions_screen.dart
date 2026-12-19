import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../auth/data/auth_models.dart';
import '../../auth/data/auth_repository.dart';

class SessionsScreen extends ConsumerStatefulWidget {
  const SessionsScreen({super.key});

  @override
  ConsumerState<SessionsScreen> createState() => _SessionsScreenState();
}

class _SessionsScreenState extends ConsumerState<SessionsScreen> {
  late Future<List<DeviceSessionModel>> _future;

  @override
  void initState() {
    super.initState();
    _future = ref.read(authRepositoryProvider).listSessions();
  }

  void _reload() {
    setState(() {
      _future = ref.read(authRepositoryProvider).listSessions();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Devices & Sessions')),
      body: FutureBuilder<List<DeviceSessionModel>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Text(snap.error.toString()));
          }
          final sessions = snap.data ?? [];
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: sessions.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, i) {
              final s = sessions[i];
              return Card(
                child: ListTile(
                  leading: Icon(
                    s.platform == 'IOS' ? Icons.phone_iphone : Icons.phone_android,
                  ),
                  title: Text(s.deviceName),
                  subtitle: Text(
                    '${s.platform} • Active ${DateFormat.yMMMd().add_jm().format(s.lastActiveAt.toLocal())}',
                  ),
                  trailing: s.isCurrent
                      ? const Chip(label: Text('This device'))
                      : TextButton(
                          onPressed: () async {
                            await ref.read(authRepositoryProvider).revokeSession(s.id);
                            _reload();
                          },
                          child: const Text('Revoke'),
                        ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
