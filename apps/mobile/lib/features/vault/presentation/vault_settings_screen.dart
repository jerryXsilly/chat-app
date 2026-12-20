import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/vault_models.dart';
import 'vault_controller.dart';

class VaultSettingsScreen extends ConsumerWidget {
  const VaultSettingsScreen({super.key});

  Future<void> _showChangeSecretDialog(BuildContext context, WidgetRef ref) async {
    final currentCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    var mode = VaultAuthMode.pin;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Change Vault PIN / Password'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SegmentedButton<VaultAuthMode>(
                segments: const [
                  ButtonSegment(value: VaultAuthMode.pin, label: Text('PIN')),
                  ButtonSegment(value: VaultAuthMode.password, label: Text('Password')),
                ],
                selected: {mode},
                onSelectionChanged: (s) => setLocal(() => mode = s.first),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: currentCtrl,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Current PIN/Password'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: newCtrl,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: mode == VaultAuthMode.pin ? 'New 4–8 Digit PIN' : 'New Password',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                try {
                  await ref.read(vaultControllerProvider.notifier).changeSecret(
                        currentSecret: currentCtrl.text.trim(),
                        newSecret: newCtrl.text.trim(),
                        newAuthMode: mode,
                      );
                  if (ctx.mounted) Navigator.pop(ctx);
                } catch (e) {
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(content: Text(e.toString())),
                    );
                  }
                }
              },
              child: const Text('Update'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> backup(BuildContext context,VaultController notifier)async{
    try{await notifier.syncCloudBackupNow();if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Backup finished. Keep your vault recovery key.')));}catch(e){if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Backup failed. $e')));}
  }
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(vaultControllerProvider);
    final meta = state.metadata;
    final notifier = ref.read(vaultControllerProvider.notifier);

    if (meta == null || state.status!=VaultStatus.unlocked) {
      return Scaffold(
        appBar: AppBar(title: const Text('Vault Security')),
        body: const Center(child: Text('Unlock Vault to manage security settings.')),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Vault Security')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.pin_outlined),
                  title: const Text('Change Vault PIN / Password'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _showChangeSecretDialog(context, ref),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.fingerprint_rounded),
                  title: const Text('Biometric Unlock'),
                  subtitle: const Text('Use Face ID or fingerprint to unwrap master key'),
                  value: meta.biometricEnabled,
                  onChanged: notifier.setBiometricEnabled,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.timer_outlined),
                  title: const Text('Auto-Lock Inactivity Timeout'),
                  trailing: DropdownButton<VaultAutoLockDuration>(
                    value: VaultAutoLockDuration.fromSeconds(meta.autoLockSeconds),
                    underline: const SizedBox.shrink(),
                    items: VaultAutoLockDuration.values
                        .map((d) => DropdownMenuItem(value: d, child: Text(d.label)))
                        .toList(),
                    onChanged: (d) {
                      if (d != null) notifier.updateSettings(autoLockSeconds: d.seconds);
                    },
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.cloud_upload_outlined),
                  title: const Text('Encrypted Cloud Backup'),
                  subtitle: const Text(
                    'Uploads AES-256-GCM ciphertext only; server cannot view media',
                  ),
                  value: meta.cloudBackupEnabled,
                  onChanged: (v) async {
                    await notifier.updateSettings(cloudBackupEnabled: v);
                    if (v && context.mounted)await backup(context,notifier);
                  },
                ),
              if(meta.cloudBackupEnabled)ListTile(title:const Text('Back up now'),leading:const Icon(Icons.sync),onTap:()=>backup(context,notifier)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
