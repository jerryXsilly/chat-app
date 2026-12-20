import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/config/app_config.dart';
import '../../../core/crypto/e2ee_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/platform/background_connection.dart';
import '../../../core/theme/vela_theme.dart';
import '../../../core/widgets/user_avatar.dart';
import '../../auth/data/auth_repository.dart';
import '../../auth/presentation/account_code.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../vault/presentation/vault_settings_screen.dart';
import 'link_device.dart';

/// Background connection preference plus Android's battery exemption state.
final _backgroundStatusProvider = FutureProvider.autoDispose<({bool enabled, bool exempt})>((ref) async {
  final bg = ref.read(backgroundConnectionProvider);
  return (enabled: await bg.isEnabled(), exempt: await bg.isIgnoringBatteryOptimizations());
});

void _toast(BuildContext context, String text) {
  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

/// Asks for the account password. Returns null when cancelled.
Future<String?> askPassword(BuildContext context, {required String title, String? message, String action = 'Continue', bool danger = false}) async {
  final ctrl = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (message != null) ...[Text(message), const SizedBox(height: 12)],
          TextField(
            controller: ctrl,
            obscureText: true,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Account password'),
            onSubmitted: (_) => Navigator.pop(ctx, true),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          style: danger ? FilledButton.styleFrom(backgroundColor: VelaColors.danger) : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(action),
        ),
      ],
    ),
  );
  final value = ctrl.text;
  ctrl.dispose();
  if (ok != true || value.isEmpty) return null;
  return value;
}

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  Future<void> _showChangePasswordDialog(BuildContext context, WidgetRef ref) async {
    final currentCtrl = TextEditingController();
    final nextCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    String? error;
    var busy = false;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('Change password'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: currentCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Current password'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nextCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'New password', helperText: 'At least 8 characters'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: confirmCtrl,
                  obscureText: true,
                  decoration: InputDecoration(labelText: 'Repeat new password', errorText: error, errorMaxLines: 3),
                ),
                const SizedBox(height: 8),
                Text(
                  'Your other devices will be signed out.',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: busy ? null : () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      if (nextCtrl.text.length < 8) {
                        update(() => error = 'The new password needs at least 8 characters.');
                        return;
                      }
                      if (nextCtrl.text != confirmCtrl.text) {
                        update(() => error = 'The new passwords do not match.');
                        return;
                      }
                      update(() {
                        busy = true;
                        error = null;
                      });
                      try {
                        await ref.read(authRepositoryProvider).changePassword(
                              currentPassword: currentCtrl.text,
                              newPassword: nextCtrl.text,
                            );
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (context.mounted) _toast(context, 'Password updated');
                      } catch (e) {
                        if (ctx.mounted) {
                          update(() {
                            busy = false;
                            error = ApiClient.parseError(e).message;
                          });
                        }
                      }
                    },
              child: Text(busy ? 'Saving…' : 'Save'),
            ),
          ],
        ),
      ),
    );
    currentCtrl.dispose();
    nextCtrl.dispose();
    confirmCtrl.dispose();
  }

  Future<void> _replaceRecoveryCode(BuildContext context, WidgetRef ref) async {
    final password = await askPassword(
      context,
      title: 'Replace recovery code',
      message: 'Your current recovery code stops working once the new one is activated.',
    );
    if (!context.mounted || password == null) return;
    final code = await showNewAccountCode(context);
    if (code == null || !context.mounted) return;
    try {
      await ref.read(authRepositoryProvider).rotateCode(password, code);
      _toast(context, 'New recovery code activated.');
    } catch (e) {
      _toast(context, 'Code not activated. ${ApiClient.parseError(e).message}');
    }
  }

  Future<void> _deleteAccount(BuildContext context, WidgetRef ref) async {
    final password = await askPassword(
      context,
      title: 'Delete account permanently?',
      message: 'This cannot be undone. Your profile, vault backup and uploaded media are deleted from the server, '
          'and every device is signed out. People you chatted with keep their copy of past messages.',
      action: 'Delete account',
      danger: true,
    );
    if (password == null || !context.mounted) return;
    try {
      await ref.read(authControllerProvider.notifier).deleteAccount(password);
    } catch (e) {
      _toast(context, 'Account not deleted. ${ApiClient.parseError(e).message}');
    }
  }

  Future<void> _setBackground(BuildContext context, WidgetRef ref, bool enabled) async {
    final bg = ref.read(backgroundConnectionProvider);
    await bg.setEnabled(enabled);
    ref.invalidate(_backgroundStatusProvider);
    if (enabled && context.mounted && !await bg.isIgnoringBatteryOptimizations() && context.mounted) {
      final open = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Allow Vela to run in the background?'),
          content: const Text(
            'Android may pause Vela to save battery, which delays messages and calls. '
            'Allow "unrestricted" battery use for Vela on the next screen for reliable delivery.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Not now')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Open settings')),
          ],
        ),
      );
      if (open == true) await bg.openBatterySettings();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider).valueOrNull;
    final themeMode = ref.watch(themeModeProvider);
    final bg = ref.watch(backgroundConnectionProvider);
    final bgStatus = ref.watch(_backgroundStatusProvider).valueOrNull;
    final hasKeys = ref.read(e2eeServiceProvider).ready;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (user != null)
            Card(
              child: ListTile(
                contentPadding: const EdgeInsets.all(16),
                leading: UserAvatar(
                  userId: user.id,
                  name: user.profile.displayName,
                  objectKey: user.profile.avatarObjectKey,
                  radius: 26,
                ),
                title: Text(user.profile.displayName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
                subtitle: Text('@${user.profile.username}'),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () => context.push('/settings/edit-profile'),
              ),
            ),
          const SizedBox(height: 16),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.lock_person_outlined),
                  title: const Text('Privacy & read receipts'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/settings/privacy'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.block_outlined),
                  title: const Text('Blocked users'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/settings/blocked'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(hasKeys ? Icons.link : Icons.key_off_outlined),
                  title: const Text('Link chat keys'),
                  subtitle: Text(hasKeys
                      ? 'This device has your chat key. Tap to link another device.'
                      : 'Not linked yet. Tap to link from your other device.'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => linkDevice(context, ref),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.devices_outlined),
                  title: const Text('Devices & active sessions'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/settings/sessions'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.shield_outlined),
                  title: const Text('Vault security'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => const VaultSettingsScreen()),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.password_rounded),
                  title: const Text('Change account password'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _showChangePasswordDialog(context, ref),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.key),
                  title: const Text('Replace account recovery code'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _replaceRecoveryCode(context, ref),
                ),
              ],
            ),
          ),
          if (bg.supported) ...[
            const SizedBox(height: 16),
            Card(
              child: Column(
                children: [
                  SwitchListTile(
                    secondary: const Icon(Icons.sync_rounded),
                    title: const Text('Stay connected in the background'),
                    subtitle: const Text(
                      'Receive messages and calls while Vela is closed. Android shows a small permanent notification.',
                    ),
                    value: bgStatus?.enabled ?? true,
                    onChanged: bgStatus == null ? null : (v) => _setBackground(context, ref, v),
                  ),
                  if ((bgStatus?.enabled ?? false) && !(bgStatus?.exempt ?? true)) ...[
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.battery_alert_outlined, color: VelaColors.danger),
                      title: const Text('Battery optimisation is on'),
                      subtitle: const Text('Android may delay messages. Tap to allow unrestricted background use.'),
                      onTap: () async {
                        await bg.openBatterySettings();
                        ref.invalidate(_backgroundStatusProvider);
                      },
                    ),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Appearance', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 10),
                  SegmentedButton<ThemeMode>(
                    segments: const [
                      ButtonSegment(value: ThemeMode.system, label: Text('System')),
                      ButtonSegment(value: ThemeMode.light, label: Text('Light')),
                      ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
                    ],
                    selected: {themeMode},
                    onSelectionChanged: (s) => ref.read(themeModeProvider.notifier).state = s.first,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: ListTile(
              leading: const Icon(Icons.dns_outlined),
              title: const Text('Server'),
              subtitle: Text(Uri.parse(AppConfig.apiBaseUrl).origin),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.logout_rounded),
                  title: const Text('Log out'),
                  onTap: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Log out of Vela?'),
                        content: const Text('Your chat key stays on this device, so you can read your chats after signing in again.'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Log out')),
                        ],
                      ),
                    );
                    if (ok == true) await ref.read(authControllerProvider.notifier).logout();
                  },
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.delete_forever_outlined, color: VelaColors.danger),
                  title: const Text('Delete account', style: TextStyle(color: VelaColors.danger)),
                  onTap: () => _deleteAccount(context, ref),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
