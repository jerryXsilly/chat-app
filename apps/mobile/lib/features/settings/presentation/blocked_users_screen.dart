import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../auth/data/auth_models.dart';
import '../../auth/data/auth_repository.dart';

class BlockedUsersScreen extends ConsumerStatefulWidget {
  const BlockedUsersScreen({super.key});

  @override
  ConsumerState<BlockedUsersScreen> createState() => _BlockedUsersScreenState();
}

class _BlockedUsersScreenState extends ConsumerState<BlockedUsersScreen> {
  late Future<List<BlockedUserModel>> _future;

  @override
  void initState() {
    super.initState();
    _future = ref.read(authRepositoryProvider).listBlockedUsers();
  }

  void _reload() {
    setState(() {
      _future = ref.read(authRepositoryProvider).listBlockedUsers();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Blocked Users')),
      body: FutureBuilder<List<BlockedUserModel>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          final blocked = snap.data ?? [];
          if (blocked.isEmpty) {
            return const Center(child: Text('No blocked users'));
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: blocked.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, i) {
              final u = blocked[i];
              return ListTile(
                title: Text(u.displayName),
                subtitle: Text('@${u.username}'),
                trailing: TextButton(
                  onPressed: () async {
                    await ref.read(authRepositoryProvider).unblockUser(u.userId);
                    _reload();
                  },
                  child: const Text('Unblock'),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
