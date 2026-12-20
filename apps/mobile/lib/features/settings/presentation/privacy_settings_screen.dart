import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../auth/data/auth_models.dart';
import '../../auth/data/auth_repository.dart';

class PrivacySettingsScreen extends ConsumerStatefulWidget {
  const PrivacySettingsScreen({super.key});

  @override
  ConsumerState<PrivacySettingsScreen> createState() => _PrivacySettingsScreenState();
}

class _PrivacySettingsScreenState extends ConsumerState<PrivacySettingsScreen> {
  PrivacySettingsModel? _settings;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await ref.read(authRepositoryProvider).getPrivacySettings();
    if (mounted) {
      setState(() {
        _settings = s;
        _loading = false;
      });
    }
  }

  Future<void> _patch(Map<String, dynamic> patch) async {
    final updated = await ref.read(authRepositoryProvider).updatePrivacySettings(patch);
    if (mounted) setState(() => _settings = updated);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy')),
      body: _loading || _settings == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Column(
                    children: [
                      SwitchListTile(
                        title: const Text('Read Receipts'),
                        subtitle: const Text('Let contacts see when you read messages'),
                        value: _settings!.readReceiptsEnabled,
                        onChanged: (v) => _patch({'readReceiptsEnabled': v}),
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        title: const Text('Show Online Status'),
                        value: _settings!.onlineVisibility != 'NOBODY',
                        onChanged: (v) => _patch({
                          'onlineVisibility': v ? 'EVERYONE' : 'NOBODY',
                        }),
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        title: const Text('Show Last Seen'),
                        value: _settings!.lastSeenVisibility != 'NOBODY',
                        onChanged: (v) => _patch({
                          'lastSeenVisibility': v ? 'EVERYONE' : 'NOBODY',
                        }),
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        title: const Text('Message Notifications'),
                        value: _settings!.notifyMessages,
                        onChanged: (v) => _patch({'notifyMessages': v}),
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        title: const Text('Incoming Call Notifications'),
                        value: _settings!.notifyCalls,
                        onChanged: (v) => _patch({'notifyCalls': v}),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
