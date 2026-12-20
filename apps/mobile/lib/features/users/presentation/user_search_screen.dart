import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/vela_theme.dart';
import '../../../core/widgets/user_avatar.dart';
import '../../auth/data/auth_models.dart';
import '../../auth/data/auth_repository.dart';
import '../../chat/presentation/chat_controller.dart';

class UserSearchScreen extends ConsumerStatefulWidget {
  const UserSearchScreen({super.key});

  @override
  ConsumerState<UserSearchScreen> createState() => _UserSearchScreenState();
}

class _UserSearchScreenState extends ConsumerState<UserSearchScreen> {
  final _queryController = TextEditingController();
  Timer? _debounce;
  List<UserProfileModel> _results = [];
  bool _loading = false;
  bool _searched = false;
  String? _error;
  String? _opening;
  int _generation = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _queryController.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => _search(value));
  }

  Future<void> _search(String q) async {
    _debounce?.cancel();
    final trimmed = q.trim().replaceFirst(RegExp(r'^@'), '');
    final generation = ++_generation;
    if (trimmed.isEmpty) {
      setState(() {
        _results = [];
        _error = null;
        _loading = false;
        _searched = false;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await ref.read(authRepositoryProvider).searchUsers(trimmed);
      // Ignore answers to older queries that arrive late.
      if (mounted && generation == _generation) {
        setState(() {
          _results = list;
          _searched = true;
        });
      }
    } catch (e) {
      if (mounted && generation == _generation) setState(() => _error = ApiClient.parseError(e).message);
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  Future<void> _open(UserProfileModel user) async {
    if (_opening != null) return;
    setState(() => _opening = user.userId);
    try {
      final conv = await ref.read(conversationsProvider.notifier).openDirectConversation(user.userId);
      if (mounted) context.pushReplacement('/chat/${conv.id}');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ApiClient.parseError(e).message)));
      }
    } finally {
      if (mounted) setState(() => _opening = null);
    }
  }

  Future<void> _blockUser(UserProfileModel user) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Block ${user.displayName}?'),
        content: const Text('They will not be able to message or call you. You can unblock them in Settings.'),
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
      await ref.read(authRepositoryProvider).blockUser(user.userId);
      if (!mounted) return;
      setState(() => _results.removeWhere((u) => u.userId == user.userId));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Blocked @${user.username}')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ApiClient.parseError(e).message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (_error != null) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton.tonal(onPressed: () => _search(_queryController.text), child: const Text('Try again')),
          ],
        ),
      );
    } else if (_results.isEmpty) {
      body = Center(
        child: Text(
          _loading
              ? 'Searching…'
              : _searched
                  ? 'Nobody found. Check the spelling of the username.'
                  : 'Search for people by @username or name.',
          textAlign: TextAlign.center,
        ),
      );
    } else {
      body = ListView.separated(
        itemCount: _results.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final u = _results[index];
          return ListTile(
            leading: UserAvatar(userId: u.userId, name: u.displayName, objectKey: u.avatarObjectKey),
            title: Text(u.displayName),
            subtitle: Text('@${u.username}'),
            onTap: () => _open(u),
            trailing: _opening == u.userId
                ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                : PopupMenuButton<String>(
                    tooltip: 'More options',
                    onSelected: (action) {
                      if (action == 'block') _blockUser(u);
                    },
                    itemBuilder: (_) => const [PopupMenuItem(value: 'block', child: Text('Block user'))],
                  ),
          );
        },
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Find people')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            TextField(
              controller: _queryController,
              autofocus: true,
              autocorrect: false,
              textInputAction: TextInputAction.search,
              onChanged: _onChanged,
              onSubmitted: _search,
              decoration: const InputDecoration(
                hintText: 'Username or display name',
                prefixIcon: Icon(Icons.search_rounded),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(height: 4, child: _loading ? const LinearProgressIndicator() : null),
            const SizedBox(height: 8),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}
