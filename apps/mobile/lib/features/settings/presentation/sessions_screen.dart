import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/vela_theme.dart';
import '../../auth/data/auth_models.dart';
import '../../auth/data/auth_repository.dart';

class SessionsScreen extends ConsumerStatefulWidget {
  const SessionsScreen({super.key});

  @override
  ConsumerState<SessionsScreen> createState() => _SessionsScreenState();
}

class _SessionsScreenState extends ConsumerState<SessionsScreen> {
  late Future<List<DeviceSessionModel>> _future;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _future = ref.read(authRepositoryProvider).listSessions();
  }

  Future<void> _reload() async {
    final next = ref.read(authRepositoryProvider).listSessions();
    setState(() => _future = next);
    try {
      await next;
    } catch (_) {
      // Shown by the FutureBuilder.
    }
  }

  void _toast(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<bool> _confirm(String title, String body, String action) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: VelaColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _revoke(DeviceSessionModel session) async {
    final ok = await _confirm(
      'Sign out ${session.deviceName}?',
      'That device will be signed out right away and will need the password to sign in again.',
      'Sign out',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(authRepositoryProvider).revokeSession(session.id);
      if (mounted) _toast('${session.deviceName} was signed out.');
    } catch (e) {
      if (mounted) _toast(ApiClient.parseError(e).message);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _reload();
      }
    }
  }

  Future<void> _revokeOthers() async {
    final ok = await _confirm(
      'Sign out all other devices?',
      'Every device except this one will be signed out right away.',
      'Sign out others',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final count = await ref.read(authRepositoryProvider).revokeOtherSessions();
      if (mounted) _toast(count == 1 ? '1 device was signed out.' : '$count devices were signed out.');
    } catch (e) {
      if (mounted) _toast(ApiClient.parseError(e).message);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _reload();
      }
    }
  }

  static String _platformLabel(String platform) => switch (platform) {
        'ANDROID' => 'Android',
        'IOS' => 'iOS',
        'WEB' => 'Web',
        _ => platform,
      };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Devices & Sessions'),
        bottom: _busy ? const PreferredSize(preferredSize: Size.fromHeight(4), child: LinearProgressIndicator()) : null,
      ),
      body: FutureBuilder<List<DeviceSessionModel>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting && !snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(ApiClient.parseError(snap.error!).message, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton.tonal(onPressed: _reload, child: const Text('Try again')),
                  ],
                ),
              ),
            );
          }
          final sessions = snap.data ?? [];
          final others = sessions.where((s) => !s.isCurrent).length;
          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  'These devices are signed in to your account. Sign out any device you do not recognise, '
                  'then change your password.',
                ),
                const SizedBox(height: 12),
                for (final s in sessions)
                  Card(
                    child: ListTile(
                      leading: Icon(
                        s.platform == 'IOS'
                            ? Icons.phone_iphone
                            : s.platform == 'WEB'
                                ? Icons.computer_outlined
                                : Icons.phone_android,
                      ),
                      title: Text(s.deviceName),
                      subtitle: Text(
                        '${_platformLabel(s.platform)} • Active ${DateFormat.yMMMd().add_jm().format(s.lastActiveAt.toLocal())}\n'
                        'Signed in ${DateFormat.yMMMd().format(s.createdAt.toLocal())}',
                      ),
                      isThreeLine: true,
                      trailing: s.isCurrent
                          ? const Chip(label: Text('This device'))
                          : TextButton(
                              onPressed: _busy ? null : () => _revoke(s),
                              child: const Text('Sign out'),
                            ),
                    ),
                  ),
                if (others > 0) ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _revokeOthers,
                    icon: const Icon(Icons.logout_rounded),
                    label: const Text('Sign out all other devices'),
                    style: OutlinedButton.styleFrom(foregroundColor: VelaColors.danger),
                  ),
                ] else if (sessions.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Text('No other devices are signed in.'),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
