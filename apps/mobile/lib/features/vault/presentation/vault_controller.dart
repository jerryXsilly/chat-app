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
  final _uuid = const Uuid();

  SecretKey? get activeVmk => _activeVmk;

  @override
  VaultState build() {
    WidgetsBinding.instance.addObserver(this);
    ref.onDispose(() {
      WidgetsBinding.instance.removeObserver(this);
      _inactivityTimer?.cancel();
      _activeVmk = null;
      ref.read(vaultStorageServiceProvider).wipeTempPlaybackFiles();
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
    final crypto = ref.read(vaultCryptoServiceProvider);
    final initialized = await crypto.isInitialized();
    if (!initialized) {
      state = const VaultState(status: VaultStatus.uninitialized);
      return;
    }
    final meta = await crypto.loadMetadata();
    state = VaultState(status: VaultStatus.locked, metadata: meta);
  }

  void recordUserActivity() {
    if (state.status != VaultStatus.unlocked) return;
    _resetInactivityTimer();
  }

  void _resetInactivityTimer() {
    _inactivityTimer?.cancel();
    final seconds = state.metadata?.autoLockSeconds ?? 30;
    if (seconds <= 0) return;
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
    state = VaultState(
      status: VaultStatus.unlocked,
      metadata: meta,
      albums: const [],
      items: const [],
    );
    _resetInactivityTimer();
    return res.recoveryKey;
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
          .map((i) => i.albumId == albumId
              ? VaultItemModel(
                  id: i.id,
                  albumId: null,
                  mediaType: i.mediaType,
                  localBlobFileName: i.localBlobFileName,
                  wrappedFileKeyB64: i.wrappedFileKeyB64,
                  fileSizeBytes: i.fileSizeBytes,
                  createdAt: i.createdAt,
                  cloudItemId: i.cloudItemId,
                )
              : i)
          .toList(),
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
      deleteSourceAfterImport: moveFromDevice,
    );
    if (state.metadata?.cloudBackupEnabled == true) {
      try {
        item = await storage.backupItemToCloud(item, vmk);
      } catch (_) {
        // Local encrypted copy remains safe even if offline
      }
    }
    state = state.copyWith(items: [item, ...state.items]);
    await _persistIndex();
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
    final updatedItems = <VaultItemModel>[];
    for (final item in state.items) {
      if (item.cloudItemId == null) {
        updatedItems.add(await storage.backupItemToCloud(item, vmk));
      } else {
        updatedItems.add(item);
      }
    }
    state = state.copyWith(items: updatedItems);
    await _persistIndex();
  }
}

final vaultControllerProvider = NotifierProvider<VaultController, VaultState>(
  VaultController.new,
);
