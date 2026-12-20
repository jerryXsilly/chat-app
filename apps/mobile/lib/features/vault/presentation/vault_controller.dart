import 'dart:async';
import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../data/vault_crypto_service.dart';
import '../data/vault_models.dart';
import '../data/vault_storage_service.dart';

enum VaultStatus { loading, uninitialized, locked, unlocked }

class VaultState {
  const VaultState({
    this.status = VaultStatus.loading,
    this.metadata,
    this.albums = const [],
    this.items = const [],
    this.selectedAlbumId,
    this.failedAttempts = 0,
    this.lockoutUntil,
    this.error,
  });

  final VaultStatus status;
  final VaultMetadata? metadata;
  final List<VaultAlbumModel> albums;
  final List<VaultItemModel> items;
  final String? selectedAlbumId;
  final int failedAttempts;
  final DateTime? lockoutUntil;
  final String? error;

  VaultState copyWith({
    VaultStatus? status,
    VaultMetadata? metadata,
    List<VaultAlbumModel>? albums,
    List<VaultItemModel>? items,
    String? selectedAlbumId,
    bool clearSelectedAlbum = false,
    int? failedAttempts,
    DateTime? lockoutUntil,
    bool clearLockout = false,
    String? error,
  }) {
    return VaultState(
      status: status ?? this.status,
      metadata: metadata ?? this.metadata,
      albums: albums ?? this.albums,
      items: items ?? this.items,
      selectedAlbumId:
          clearSelectedAlbum ? null : (selectedAlbumId ?? this.selectedAlbumId),
      failedAttempts: failedAttempts ?? this.failedAttempts,
      lockoutUntil: clearLockout ? null : (lockoutUntil ?? this.lockoutUntil),
      error: error,
    );
  }
}

class VaultController extends Notifier<VaultState> with WidgetsBindingObserver {
  SecretKey? _activeVmk;
  Timer? _inactivityTimer;
  int _generation=0;
  ({File file,VaultMediaType type,String? album,bool camera})? _pending;
  Future<void> pick(Future<File?> Function() choose,VaultMediaType type,{bool camera=false})async{
    final generation=_generation;
    final album=state.selectedAlbumId;
    try {
      final file=await choose();
      if(file==null || generation!=_generation)return;
      _pending=(file:file,type:type,album:album,camera:camera);
      if(_activeVmk==null){state=state.copyWith(error:'Unlock to finish importing your selection.');return;}
      await _finishImport();
    }catch(e){if(generation==_generation)state=state.copyWith(error:'Unable to import media. $e');}
  }
  Future<void> _finishImport()async{
    final p=_pending;if(p==null)return;
    _pending=null;selectAlbum(p.album);
    try{await importFile(file:p.file,mediaType:p.type,moveFromDevice:p.camera);}catch(e){state=state.copyWith(error:'Unable to save this item. $e');}
  }
  final _uuid = const Uuid();

  SecretKey? get activeVmk => _activeVmk;

  @override
  VaultState build() {
    final storage=ref.watch(vaultStorageServiceProvider);
    WidgetsBinding.instance.addObserver(this);
    ref.onDispose(() {
      _generation++;_pending=null;
      WidgetsBinding.instance.removeObserver(this);
      _inactivityTimer?.cancel();
      _activeVmk = null;
      storage.wipeTempPlaybackFiles();
    });
    Future.microtask(_checkInitialization);
    return const VaultState(status: VaultStatus.loading);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState appState) {
    if (appState == AppLifecycleState.paused ||
        appState == AppLifecycleState.inactive ||
        appState == AppLifecycleState.hidden) {
      lockVault();
    }
  }

  Future<void> _checkInitialization() async {
    final generation=_generation;
    final crypto = ref.read(vaultCryptoServiceProvider);
    final initialized = await crypto.isInitialized();
    if(generation!=_generation)return;
    if (!initialized) {
      state = const VaultState(status: VaultStatus.uninitialized);
      return;
    }
    final meta = await crypto.loadMetadata();
    if(generation==_generation)state = VaultState(status: VaultStatus.locked, metadata: meta);
  }

  void recordUserActivity() {
    if (state.status != VaultStatus.unlocked) return;
    _resetInactivityTimer();
  }

  void _resetInactivityTimer() {
    _inactivityTimer?.cancel();
    final seconds = state.metadata?.autoLockSeconds ?? 30;
    if(seconds<=0)return;
    _inactivityTimer = Timer(Duration(seconds: seconds), lockVault);
  }

  Future<String> setupVault({
    required String secret,
    required VaultAuthMode authMode,
    required bool enableBiometrics,
  }) async {
    final crypto = ref.read(vaultCryptoServiceProvider);
    final res = await crypto.initializeVault(
      secret: secret,
      authMode: authMode,
      enableBiometrics: enableBiometrics,
    );
    _activeVmk = res.vmk;
    final meta = await crypto.loadMetadata();
    await ref.read(vaultStorageServiceProvider).saveIndex(
          const VaultIndex(albums: [], items: []),
          res.vmk,
        );
    state=VaultState(status:VaultStatus.uninitialized,metadata:meta);
    return res.recoveryKey;
  }

  void finishSetup(){
    if(_activeVmk==null){state=VaultState(status:VaultStatus.locked,metadata:state.metadata);return;}
    state=VaultState(status:VaultStatus.unlocked,metadata:state.metadata);_resetInactivityTimer();
  }
  Future<void> restore(String code,String pin)async{
    final key=await ref.read(vaultStorageServiceProvider).restoreBackup(code,pin);await _openWithVmk(key);
  }
  Future<bool> unlockWithSecret(String secret) async {
    if (state.lockoutUntil != null && DateTime.now().isBefore(state.lockoutUntil!)) {
      final remaining = state.lockoutUntil!.difference(DateTime.now()).inSeconds;
      state = state.copyWith(error: 'Too many attempts. Try again in ${remaining}s.');
      return false;
    }

    try {
      final crypto = ref.read(vaultCryptoServiceProvider);
      final vmk = await crypto.unlockWithSecret(secret);
      await _openWithVmk(vmk);
      return true;
    } catch (_) {
      final nextAttempts = state.failedAttempts + 1;
      DateTime? lockout;
      if (nextAttempts >= 5) {
        lockout = DateTime.now().add(Duration(seconds: 15 * (nextAttempts - 4)));
      }
      state = state.copyWith(
        failedAttempts: nextAttempts,
        lockoutUntil: lockout,
        error: 'Incorrect ${state.metadata?.authMode == VaultAuthMode.password ? 'password' : 'PIN'}',
      );
      return false;
    }
  }

  Future<bool> unlockWithBiometrics() async {
    try {
      final vmk = await ref.read(vaultCryptoServiceProvider).unlockWithBiometrics();
      if (vmk == null) return false;
      await _openWithVmk(vmk);
      return true;
    } catch (e) {
      state = state.copyWith(error: 'Biometric authentication failed');
      return false;
    }
  }

  Future<bool> recoverVault({
    required String recoveryKey,
    required String newSecret,
    required VaultAuthMode newAuthMode,
  }) async {
    try {
      final vmk = await ref.read(vaultCryptoServiceProvider).recoverWithRecoveryKey(
            recoveryKey: recoveryKey,
            newSecret: newSecret,
            newAuthMode: newAuthMode,
          );
      await _openWithVmk(vmk);
      return true;
    } catch (_) {
      state = state.copyWith(error: 'Invalid recovery key');
      return false;
    }
  }

  Future<void> _openWithVmk(SecretKey vmk) async {
    _activeVmk = vmk;
    final crypto = ref.read(vaultCryptoServiceProvider);
    final meta = await crypto.loadMetadata();
    final index = await ref.read(vaultStorageServiceProvider).loadIndex(vmk);
    state = VaultState(
      status: VaultStatus.unlocked,
      metadata: meta,
      albums: index.albums,
      items: index.items,
      failedAttempts: 0,
    );
    _resetInactivityTimer();
    await _finishImport();
  }

  void lockVault() {
    _inactivityTimer?.cancel();
    _activeVmk = null;
    ref.read(vaultStorageServiceProvider).wipeTempPlaybackFiles();
    if (state.status == VaultStatus.unlocked) {
      state = VaultState(
        status: VaultStatus.locked,
        metadata: state.metadata,
      );
    }
  }

  void selectAlbum(String? albumId) {
    recordUserActivity();
    if (albumId == null) {
      state = state.copyWith(clearSelectedAlbum: true);
    } else {
      state = state.copyWith(selectedAlbumId: albumId);
    }
  }

  Future<void> _persistIndex() async {
    final vmk = _activeVmk;
    if (vmk == null) return;
    await ref.read(vaultStorageServiceProvider).saveIndex(
          VaultIndex(albums: state.albums, items: state.items),
          vmk,
        );
  }

  Future<void> createAlbum(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty || _activeVmk == null) return;
    recordUserActivity();
    final album = VaultAlbumModel(
      id: _uuid.v4(),
      name: trimmed,
      createdAt: DateTime.now(),
    );
    state = state.copyWith(albums: [...state.albums, album]);
    await _persistIndex();
  }

  Future<void> renameAlbum(String albumId, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty || _activeVmk == null) return;
    recordUserActivity();
    state = state.copyWith(
      albums: state.albums
          .map((a) => a.id == albumId ? a.copyWith(name: trimmed) : a)
          .toList(),
    );
    await _persistIndex();
  }

  Future<void> deleteAlbum(String albumId) async {
    if (_activeVmk == null) return;
    recordUserActivity();
    state = state.copyWith(
      albums: state.albums.where((a) => a.id != albumId).toList(),
      items: state.items
          .map((i)=>i.albumId==albumId?i.copyWith(moveToRoot:true):i).toList(),
      clearSelectedAlbum: state.selectedAlbumId == albumId,
    );
    await _persistIndex();
  }

  Future<void> importFile({
    required File file,
    required VaultMediaType mediaType,
    bool moveFromDevice = false,
  }) async {
    final vmk = _activeVmk;
    if (vmk == null) return;
    recordUserActivity();
    final storage = ref.read(vaultStorageServiceProvider);
    var item = await storage.importMedia(
      sourceFile: file,
      mediaType: mediaType,
      vmk: vmk,
      albumId: state.selectedAlbumId,
      deleteSourceAfterImport: false,
    );
    if(_activeVmk!=vmk)throw StateError('Unlock the vault and retry.');
    state=state.copyWith(items:[item,...state.items]);await _persistIndex();
    if(moveFromDevice&&await file.exists()){try{await file.delete();}catch(_){}}
    if (state.metadata?.cloudBackupEnabled == true) {
      try {
        await syncCloudBackupNow();
      } catch (_) {
        state=state.copyWith(error:'Saved locally. Retry backup from Vault Security.');
      }
    }

  }

  Future<void> deleteItem(VaultItemModel item) async {
    if (_activeVmk == null) return;
    recordUserActivity();
    await ref.read(vaultStorageServiceProvider).deleteLocalBlob(item);
    state = state.copyWith(
      items: state.items.where((i) => i.id != item.id).toList(),
    );
    await _persistIndex();
  }

  Future<void> exportItemToGallery(VaultItemModel item) async {
    final vmk = _activeVmk;
    if (vmk == null) throw StateError('Vault is locked');
    recordUserActivity();
    await ref.read(vaultStorageServiceProvider).exportToDeviceGallery(item, vmk);
  }

  Future<void> changeSecret({
    required String currentSecret,
    required String newSecret,
    required VaultAuthMode newAuthMode,
  }) async {
    await ref.read(vaultCryptoServiceProvider).changeSecret(
          currentSecret: currentSecret,
          newSecret: newSecret,
          newAuthMode: newAuthMode,
        );
    final meta = await ref.read(vaultCryptoServiceProvider).loadMetadata();
    state = state.copyWith(metadata: meta);
  }

  Future<void> setBiometricEnabled(bool enabled) async {
    final vmk = _activeVmk;
    if (vmk == null) return;
    await ref.read(vaultCryptoServiceProvider).setBiometricEnabled(vmk, enabled);
    final meta = await ref.read(vaultCryptoServiceProvider).loadMetadata();
    state = state.copyWith(metadata: meta);
  }

  Future<void> updateSettings({
    int? autoLockSeconds,
    bool? cloudBackupEnabled,
  }) async {
    await ref.read(vaultCryptoServiceProvider).updateSettings(
          autoLockSeconds: autoLockSeconds,
          cloudBackupEnabled: cloudBackupEnabled,
        );
    final meta = await ref.read(vaultCryptoServiceProvider).loadMetadata();
    state = state.copyWith(metadata: meta);
    _resetInactivityTimer();
  }

  Future<void> syncCloudBackupNow() async {
    final vmk = _activeVmk;
    if (vmk == null) return;
    final storage = ref.read(vaultStorageServiceProvider);
    final remote=await storage.backupCatalog(state.albums,vmk);
    final updatedItems = <VaultItemModel>[];
    for (final item in state.items) {
      if(_activeVmk!=vmk)return;
      if (!remote.contains(item.id)) {
        updatedItems.add(await storage.backupItemToCloud(item, vmk));
      } else {
        updatedItems.add(item.copyWith(cloudItemId:item.id));
      }
    }
    if(_activeVmk!=vmk)return;
    final byId={for(final item in updatedItems)item.id:item};
    state = state.copyWith(items:state.items.map((i)=>i.copyWith(cloudItemId:byId[i.id]?.cloudItemId)).toList());
    await _persistIndex();
  }
}

final vaultControllerProvider = NotifierProvider<VaultController, VaultState>(
  VaultController.new,
);
