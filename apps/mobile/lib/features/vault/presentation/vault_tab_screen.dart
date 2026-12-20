import 'dart:io';
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../../core/theme/vela_theme.dart';
import '../data/vault_crypto_service.dart';
import '../data/vault_models.dart';
import '../data/vault_storage_service.dart';
import 'vault_controller.dart';
import 'vault_media_viewer_screen.dart';
import 'vault_settings_screen.dart';

class VaultTabScreen extends ConsumerWidget {
  const VaultTabScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vaultState = ref.watch(vaultControllerProvider);

    return switch (vaultState.status) {
      VaultStatus.loading => const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        ),
      VaultStatus.uninitialized => const _VaultSetupView(),
      VaultStatus.locked => const _VaultLockView(),
      VaultStatus.unlocked => const _VaultDashboardView(),
    };
  }
}

class _VaultSetupView extends ConsumerStatefulWidget {
  const _VaultSetupView();

  @override
  ConsumerState<_VaultSetupView> createState() => _VaultSetupViewState();
}

class _VaultSetupViewState extends ConsumerState<_VaultSetupView> {
  final _secretController = TextEditingController();
  final _confirmController = TextEditingController();
  VaultAuthMode _mode = VaultAuthMode.pin;
  bool _enableBiometrics = false;
  bool _canBiometrics = false;
  bool _saving = false;
  String? _recoveryKey;
  String? _error;

  @override
  void initState() {
    super.initState();
    ref.read(vaultCryptoServiceProvider).canUseBiometrics().then((ok) {
      if (mounted) setState(() => _canBiometrics = ok);
    });
  }

  @override
  void dispose() {
    _secretController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _restore()async{
 String code='',pin='';
 final confirm=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Restore encrypted vault'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[const Text('Use your vault recovery key and choose a new PIN for this device.'),TextField(onChanged:(v)=>code=v,autocorrect:false,decoration:const InputDecoration(labelText:'Vault recovery key')),TextField(onChanged:(v)=>pin=v,obscureText:true,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'New 4–8 digit PIN'))])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Restore'))]));
 if(confirm!=true||!mounted)return;setState(()=>_saving=true);
 try{await ref.read(vaultControllerProvider.notifier).restore(code.trim(),pin);}catch(e){if(mounted)setState(()=>_error=e is StateError?e.message:'Restore failed. Check your vault recovery key, the new PIN and your connection.');}finally{if(mounted)setState(()=>_saving=false);}
  }
  Future<void> _initialize() async {
    final s1 = _secretController.text.trim();
    final s2 = _confirmController.text.trim();
    if (_mode == VaultAuthMode.pin && !RegExp(r'^\d{4,8}$').hasMatch(s1)) {
      setState(() => _error = 'Enter a 4–8 digit PIN');
      return;
    }
    if (_mode == VaultAuthMode.password && s1.length < 8) {
      setState(() => _error = 'Password must be at least 8 characters');
      return;
    }
    if (s1 != s2) {
      setState(() => _error = 'Entries do not match');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final recovery = await ref.read(vaultControllerProvider.notifier).setupVault(
            secret: s1,
            authMode: _mode,
            enableBiometrics: _canBiometrics && _enableBiometrics,
          );
      if (mounted) {
        setState(() => _recoveryKey = recovery);
      }
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_recoveryKey != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Save Recovery Key')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.key_rounded, size: 48, color: VelaColors.vaultShield),
              const SizedBox(height: 16),
              Text(
                'Write down your Vault Recovery Key',
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              const Text(
                'This key is the ONLY way to recover your encrypted Vault media if you forget your PIN or password. Vela servers never see this key.',
              ),
              const SizedBox(height: 20),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: SelectableText(
                    _recoveryKey!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.2,
                    ),
                  ),
                ),
              ),
              const SizedBox(height:24),
              FilledButton(
                onPressed: ()=>ref.read(vaultControllerProvider.notifier).finishSetup(),
                child: const Text('I Saved My Recovery Key'),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Secure Vault')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: VelaColors.vaultShield.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: VelaColors.vaultShield.withValues(alpha: 0.35),
                ),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.shield_rounded, color: VelaColors.vaultShield, size: 34),
                  SizedBox(height: 12),
                  Text(
                    'AES-256-GCM Protected Media Vault',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  SizedBox(height: 6),
                  Text(
                    'Photos & videos stored here are encrypted with hardware-backed keys and completely isolated from your normal gallery.',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            SegmentedButton<VaultAuthMode>(
              segments: const [
                ButtonSegment(value: VaultAuthMode.pin, label: Text('Private PIN')),
                ButtonSegment(value: VaultAuthMode.password, label: Text('Password')),
              ],
              selected: {_mode},
              onSelectionChanged: (s) => setState(() {
                _mode = s.first;
                _secretController.clear();
                _confirmController.clear();
              }),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: _secretController,
              obscureText: true,
              keyboardType:
                  _mode == VaultAuthMode.pin ? TextInputType.number : TextInputType.text,
              decoration: InputDecoration(
                labelText: _mode == VaultAuthMode.pin
                    ? 'Create 4–8 Digit Vault PIN'
                    : 'Create Vault Password (8+ chars)',
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _confirmController,
              obscureText: true,
              keyboardType:
                  _mode == VaultAuthMode.pin ? TextInputType.number : TextInputType.text,
              decoration: const InputDecoration(labelText: 'Confirm Secret'),
            ),
            if (_canBiometrics) ...[
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Enable Face ID / Fingerprint'),
                value: _enableBiometrics,
                onChanged: (v) => setState(() => _enableBiometrics = v),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            ],
            const SizedBox(height: 22),
            FilledButton(
              onPressed: _saving ? null : _initialize,
              child: const Text('Create Encrypted Vault'),
            ),
            TextButton(onPressed:_saving?null:_restore,child:const Text('Restore an encrypted backup')),
          ],
        ),
      ),
    );
  }
}

class _VaultLockView extends ConsumerStatefulWidget {
  const _VaultLockView();

  @override
  ConsumerState<_VaultLockView> createState() => _VaultLockViewState();
}

class _VaultLockViewState extends ConsumerState<_VaultLockView> {
  final _secretController = TextEditingController();
  bool _submitting = false;

  @override
  void initState() {
    super.initState();

  }

  @override
  void dispose() {
    _secretController.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    setState(() => _submitting = true);
    await ref.read(vaultControllerProvider.notifier).unlockWithSecret(
          _secretController.text.trim(),
        );
    _secretController.clear();
    if (mounted) setState(() => _submitting = false);
  }

  Future<void> _showRecoveryDialog() async {
    final recoveryCtrl = TextEditingController();
    final newPinCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Recover Vault'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: recoveryCtrl,
              decoration: const InputDecoration(labelText: 'Recovery Key'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: newPinCtrl,
              obscureText: true,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'New 4–8 Digit PIN'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final ok = await ref.read(vaultControllerProvider.notifier).recoverVault(
                    recoveryKey: recoveryCtrl.text.trim(),
                    newSecret: newPinCtrl.text.trim(),
                    newAuthMode: VaultAuthMode.pin,
                  );
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Unlock & Reset'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vaultState = ref.watch(vaultControllerProvider);
    final isPassword = vaultState.metadata?.authMode == VaultAuthMode.password;

    return Scaffold(
      appBar: AppBar(title: const Text('Secure Vault')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(Icons.lock_rounded, size: 52, color: VelaColors.vaultShield),
            const SizedBox(height: 16),
            const Text(
              'Vault Locked',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 22),
            TextField(
              controller: _secretController,
              obscureText: true,
              keyboardType: isPassword ? TextInputType.text : TextInputType.number,
              onSubmitted: (_) => _unlock(),
              decoration: InputDecoration(
                labelText: isPassword ? 'Enter Vault Password' : 'Enter Vault PIN',
                prefixIcon: const Icon(Icons.key_outlined),
              ),
            ),
            if (vaultState.error != null) ...[
              const SizedBox(height: 10),
              Text(
                vaultState.error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _submitting ? null : _unlock,
              child: const Text('Unlock Vault'),
            ),
            if (vaultState.metadata?.biometricEnabled == true) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () =>
                    ref.read(vaultControllerProvider.notifier).unlockWithBiometrics(),
                icon: const Icon(Icons.fingerprint_rounded),
                label: const Text('Unlock with Biometrics'),
              ),
            ],
            TextButton(
              onPressed: _showRecoveryDialog,
              child: const Text('Forgot PIN? Use Recovery Key'),
            ),
          ],
        ),
      ),
    );
  }
}

class _VaultDashboardView extends ConsumerWidget {
  const _VaultDashboardView();

  Future<void> _showCreateAlbumDialog(BuildContext context, WidgetRef ref) async {
    final ctrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Private Album'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Album Name'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              await ref.read(vaultControllerProvider.notifier).createAlbum(ctrl.text);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
  }

  Future<void> _showImportSheet(BuildContext context, WidgetRef ref) async {
    final picker = ImagePicker();final controller=ref.read(vaultControllerProvider.notifier);
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Capture Photo into Vault'),
              onTap: () async {
                Navigator.pop(ctx);
                await controller.pick(()async{final x=await picker.pickImage(source:ImageSource.camera);return x==null?null:File(x.path);},VaultMediaType.image,camera:true);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Import Photo from Gallery'),
              onTap: () async {
                Navigator.pop(ctx);
                await controller.pick(()async{final x=await picker.pickImage(source:ImageSource.gallery);return x==null?null:File(x.path);},VaultMediaType.image);
              },
            ),
            ListTile(
              leading: const Icon(Icons.video_library_outlined),
              title: const Text('Import Video from Gallery'),
              onTap: () async {
                Navigator.pop(ctx);
                await controller.pick(()async{final x=await picker.pickVideo(source:ImageSource.gallery);return x==null?null:File(x.path);},VaultMediaType.video);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vaultState = ref.watch(vaultControllerProvider);
    final notifier = ref.read(vaultControllerProvider.notifier);
    final visibleItems = vaultState.selectedAlbumId == null
        ? vaultState.items
        : vaultState.items
            .where((i) => i.albumId == vaultState.selectedAlbumId)
            .toList();

    return Listener(
      onPointerDown: (_) => notifier.recordUserActivity(),
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Secure Vault'),
          actions: [
            IconButton(
              tooltip: 'New Album',
              icon: const Icon(Icons.create_new_folder_outlined),
              onPressed: () => _showCreateAlbumDialog(context, ref),
            ),
            IconButton(
              tooltip: 'Vault Settings',
              icon: const Icon(Icons.tune_rounded),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const VaultSettingsScreen()),
              ),
            ),
            IconButton(
              tooltip: 'Lock Vault',
              icon: const Icon(Icons.lock_outline_rounded),
              onPressed: notifier.lockVault,
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _showImportSheet(context, ref),
          icon: const Icon(Icons.add_rounded),
          label: const Text('Import Media'),
        ),
        body: Column(
          children: [
            if(vaultState.error!=null)Padding(padding:const EdgeInsets.all(8),child:Text(vaultState.error!)),
            SizedBox(
              height: 54,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: const Text('All Media'),
                      selected: vaultState.selectedAlbumId == null,
                      onSelected: (_) => notifier.selectAlbum(null),
                    ),
                  ),
                  for (final album in vaultState.albums)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: GestureDetector(
                        onLongPress: () => _albumOptions(context, ref, album),
                        child: ChoiceChip(
                          label: Text(album.name),
                          selected: vaultState.selectedAlbumId == album.id,
                          onSelected: (_) => notifier.selectAlbum(album.id),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: visibleItems.isEmpty
                  ? const Center(
                      child: Text('No protected items yet. Tap Import Media to encrypt files.'),
                    )
                  : GridView.builder(
                      padding: const EdgeInsets.all(12),
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                      ),
                      itemCount: visibleItems.length,
                      itemBuilder: (context, index) {
                        final item = visibleItems[index];
                        return _VaultGridTile(item: item);
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _albumOptions(
    BuildContext context,
    WidgetRef ref,
    VaultAlbumModel album,
  ) async {
    final renameCtrl = TextEditingController(text: album.name);
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Rename Album'),
              onTap: () async {
                Navigator.pop(ctx);
                await showDialog<void>(
                  context: context,
                  builder: (dCtx) => AlertDialog(
                    title: const Text('Rename Album'),
                    content: TextField(controller: renameCtrl),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dCtx),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        onPressed: () async {
                          await ref
                              .read(vaultControllerProvider.notifier)
                              .renameAlbum(album.id, renameCtrl.text);
                          if (dCtx.mounted) Navigator.pop(dCtx);
                        },
                        child: const Text('Save'),
                      ),
                    ],
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: VelaColors.danger),
              title: const Text(
                'Delete Album',
                style: TextStyle(color: VelaColors.danger),
              ),
              onTap: () async {
                Navigator.pop(ctx);
                await ref.read(vaultControllerProvider.notifier).deleteAlbum(album.id);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _VaultGridTile extends ConsumerWidget {
  const _VaultGridTile({required this.item});

  final VaultItemModel item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vmk = ref.read(vaultControllerProvider.notifier).activeVmk;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => VaultMediaViewerScreen(item: item),
          ),
        );
      },
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Container(
          color: VelaColors.vaultSurfaceDark,
          child: item.mediaType == VaultMediaType.video || vmk == null
              ? const Center(
                  child: Icon(Icons.play_circle_filled_rounded, color: Colors.white, size: 34),
                )
              : FutureBuilder<Uint8List>(
                  future: ref.read(vaultStorageServiceProvider).decryptItemBytes(item, vmk),
                  builder: (context, snap) {
                    if (!snap.hasData) {
                      return const Center(
                        child: Icon(Icons.lock_outline_rounded, color: Colors.white38),
                      );
                    }
                    return Image.memory(snap.data!, fit: BoxFit.cover);
                  },
                ),
        ),
      ),
    );
  }
}
