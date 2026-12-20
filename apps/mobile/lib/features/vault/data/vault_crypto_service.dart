import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'vault_models.dart';
import '../../auth/presentation/auth_controller.dart';

abstract class KeyValueSecureStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterKeyValueSecureStore implements KeyValueSecureStore {
  FlutterKeyValueSecureStore([FlutterSecureStorage? storage])
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
              iOptions: IOSOptions(
                accessibility: KeychainAccessibility.unlocked_this_device,
              ),
            );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class VaultMetadata {
  const VaultMetadata({
    required this.authMode,
    required this.saltB64,
    required this.iterations,
    required this.wrappedVmkSecretB64,
    required this.wrappedVmkRecoveryB64,
    required this.biometricEnabled,
    required this.autoLockSeconds,
    required this.cloudBackupEnabled,
  });

  final VaultAuthMode authMode;
  final String saltB64;
  final int iterations;
  final String wrappedVmkSecretB64;
  final String wrappedVmkRecoveryB64;
  final bool biometricEnabled;
  final int autoLockSeconds;
  final bool cloudBackupEnabled;

  VaultMetadata copyWith({
    VaultAuthMode? authMode,
    String? saltB64,
    int? iterations,
    String? wrappedVmkSecretB64,
    String? wrappedVmkRecoveryB64,
    bool? biometricEnabled,
    int? autoLockSeconds,
    bool? cloudBackupEnabled,
  }) {
    return VaultMetadata(
      authMode: authMode ?? this.authMode,
      saltB64: saltB64 ?? this.saltB64,
      iterations: iterations ?? this.iterations,
      wrappedVmkSecretB64: wrappedVmkSecretB64 ?? this.wrappedVmkSecretB64,
      wrappedVmkRecoveryB64: wrappedVmkRecoveryB64 ?? this.wrappedVmkRecoveryB64,
      biometricEnabled: biometricEnabled ?? this.biometricEnabled,
      autoLockSeconds: autoLockSeconds ?? this.autoLockSeconds,
      cloudBackupEnabled: cloudBackupEnabled ?? this.cloudBackupEnabled,
    );
  }

  Map<String, dynamic> toJson() => {
        'authMode': authMode.name,
        'saltB64': saltB64,
        'iterations': iterations,
        'wrappedVmkSecretB64': wrappedVmkSecretB64,
        'wrappedVmkRecoveryB64': wrappedVmkRecoveryB64,
        'biometricEnabled': biometricEnabled,
        'autoLockSeconds': autoLockSeconds,
        'cloudBackupEnabled': cloudBackupEnabled,
      };

  factory VaultMetadata.fromJson(Map<String, dynamic> json) => VaultMetadata(
        authMode: json['authMode'] == 'password'
            ? VaultAuthMode.password
            : VaultAuthMode.pin,
        saltB64: json['saltB64'] as String,
        iterations: json['iterations'] as int,
        wrappedVmkSecretB64: json['wrappedVmkSecretB64'] as String,
        wrappedVmkRecoveryB64: json['wrappedVmkRecoveryB64'] as String,
        biometricEnabled: (json['biometricEnabled'] as bool?) ?? false,
        autoLockSeconds: (json['autoLockSeconds'] as int?) ?? 30,
        cloudBackupEnabled: (json['cloudBackupEnabled'] as bool?) ?? false,
      );
}

class VaultCryptoService {
  VaultCryptoService({
    KeyValueSecureStore? store,
    LocalAuthentication? localAuth,
    this.kdfIterations = 210000, this.accountId='standalone',
  })  : _store = store ?? FlutterKeyValueSecureStore(),
        _localAuth = localAuth ?? LocalAuthentication();

  final String accountId;
  String get _kVaultMetadata=>'vela_vault_metadata_v1_$accountId';
  String get _kBiometricVmk=>'vela_vault_biometric_vmk_v1_$accountId';

  final KeyValueSecureStore _store;
  final LocalAuthentication _localAuth;
  final int kdfIterations;
  final AesGcm _aesGcm = AesGcm.with256bits();
  final Random _csprng = Random.secure();

  Future<bool> isInitialized() async {
    final raw = await _store.read(_kVaultMetadata);
    return raw != null && raw.isNotEmpty;
  }

  Future<VaultMetadata?> loadMetadata() async {
    final raw = await _store.read(_kVaultMetadata);
    if (raw == null || raw.isEmpty) return null;
    return VaultMetadata.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<void> _saveMetadata(VaultMetadata meta) async {
    await _store.write(_kVaultMetadata, jsonEncode(meta.toJson()));
  }

  Uint8List _randomBytes(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = _csprng.nextInt(256);
    }
    return out;
  }

  Future<SecretKey> _deriveKekFromSecret({
    required String secret,
    required List<int> salt,
    required int iterations,
  }) async {
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    );
    return pbkdf2.deriveKey(
      secretKey: SecretKey(utf8.encode(secret)),
      nonce: salt,
    );
  }

  Future<SecretKey> _deriveKeyFromRecovery(String recoveryKey) async {
    final normalized = recoveryKey.replaceAll('-', '').trim().toUpperCase();
    final digest = await Sha256().hash(utf8.encode('vela-vault-recovery:$normalized'));
    return SecretKey(digest.bytes);
  }

  Future<String> _wrapWithKey(
    List<int> plaintextBytes,
    SecretKey wrappingKey, {
    List<int> aad = const [],
  }) async {
    final nonce = _aesGcm.newNonce();
    final box = await _aesGcm.encrypt(
      plaintextBytes,
      secretKey: wrappingKey,
      nonce: nonce,
      aad: aad,
    );
    final packed = <int>[...nonce, ...box.cipherText, ...box.mac.bytes];
    return base64Encode(packed);
  }

  Future<List<int>> _unwrapWithKey(
    String packedB64,
    SecretKey wrappingKey, {
    List<int> aad = const [],
  }) async {
    final raw = base64Decode(packedB64);
    final nonceLen = _aesGcm.nonceLength;
    if (raw.length <= nonceLen + 16) {
      throw StateError('Invalid encrypted key blob');
    }
    final nonce = raw.sublist(0, nonceLen);
    final cipherText = raw.sublist(nonceLen, raw.length - 16);
    final mac = Mac(raw.sublist(raw.length - 16));
    return _aesGcm.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: mac),
      secretKey: wrappingKey,
      aad: aad,
    );
  }

  String _formatRecoveryKey(Uint8List bytes) {
    const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final chars = <String>[];
    for (final b in bytes) {
      chars.add(alphabet[b % alphabet.length]);
    }
    final groups = <String>[];
    for (var i = 0; i < chars.length; i += 4) {
      groups.add(chars.sublist(i, i + 4).join());
    }
    return groups.join('-');
  }

  /// Initializes Vault: generates random 256-bit VMK, wraps with KEK (PIN/Password)
  /// and independent Recovery Key, optionally stores biometric-protected VMK.
  /// Returns `(vmk, recoveryKeyDisplayOnce)`.
  Future<({SecretKey vmk, String recoveryKey})> initializeVault({
    required String secret,
    required VaultAuthMode authMode,
    required bool enableBiometrics,
  }) async {
    validateSecret(secret,authMode);
    final vmkBytes = _randomBytes(32);
    final vmk = SecretKey(vmkBytes);
    final salt = _randomBytes(16);

    final kek = await _deriveKekFromSecret(
      secret: secret,
      salt: salt,
      iterations: kdfIterations,
    );
    final wrappedSecret = await _wrapWithKey(
      vmkBytes,
      kek,
      aad: utf8.encode('vmk:secret'),
    );

    final recoveryKey = _formatRecoveryKey(_randomBytes(52));
    final recoveryWrappingKey = await _deriveKeyFromRecovery(recoveryKey);
    final wrappedRecovery = await _wrapWithKey(
      vmkBytes,
      recoveryWrappingKey,
      aad: utf8.encode('vmk:recovery'),
    );

    if (enableBiometrics) {
      await _store.write(_kBiometricVmk, base64Encode(vmkBytes));
    } else {
      await _store.delete(_kBiometricVmk);
    }

    await _saveMetadata(
      VaultMetadata(
        authMode: authMode,
        saltB64: base64Encode(salt),
        iterations: kdfIterations,
        wrappedVmkSecretB64: wrappedSecret,
        wrappedVmkRecoveryB64: wrappedRecovery,
        biometricEnabled: enableBiometrics,
        autoLockSeconds: 30,
        cloudBackupEnabled: false,
      ),
    );

    return (vmk: vmk, recoveryKey: recoveryKey);
  }

  Future<SecretKey> unlockWithSecret(String secret) async {
    final meta = await loadMetadata();
    if (meta == null) throw StateError('Vault is not initialized');

    final kek = await _deriveKekFromSecret(
      secret: secret,
      salt: base64Decode(meta.saltB64),
      iterations: meta.iterations,
    );
    final vmkBytes = await _unwrapWithKey(
      meta.wrappedVmkSecretB64,
      kek,
      aad: utf8.encode('vmk:secret'),
    );
    return SecretKey(vmkBytes);
  }

  Future<bool> canUseBiometrics() async {
    try {
      final supported = await _localAuth.isDeviceSupported();
      final canCheck = await _localAuth.canCheckBiometrics;
      return supported && canCheck;
    } catch (_) {
      return false;
    }
  }

  Future<SecretKey?> unlockWithBiometrics() async {
    final meta = await loadMetadata();
    if (meta == null || !meta.biometricEnabled) return null;

    final authenticated = await _localAuth.authenticate(
      localizedReason: 'Authenticate to unlock your Vela Secure Vault',
      options: const AuthenticationOptions(
        biometricOnly: true,
        stickyAuth: true,
      ),
    );
    if (!authenticated) return null;

    final rawVmk = await _store.read(_kBiometricVmk);
    if (rawVmk == null || rawVmk.isEmpty) return null;
    return SecretKey(base64Decode(rawVmk));
  }

  void validateSecret(String s,VaultAuthMode mode){
    if(mode==VaultAuthMode.pin?!RegExp(r'^\d{4,8}$').hasMatch(s):s.length<8)throw StateError('Use a 4–8 digit PIN or at least 8 password characters.');
  }
  Future<SecretKey> unwrapRecovery(String recoveryKey,String wrapped)async=>SecretKey(await _unwrapWithKey(wrapped,await _deriveKeyFromRecovery(recoveryKey),aad:utf8.encode('vmk:recovery')));
  Future<void> installRestored(SecretKey key,String wrapped,String pin)async{
    validateSecret(pin,VaultAuthMode.pin);
    if(await isInitialized())throw StateError('A vault already exists');
    final salt=_randomBytes(16);
    final kek=await _deriveKekFromSecret(secret:pin,salt:salt,iterations:kdfIterations);
    final secret=await _wrapWithKey(await key.extractBytes(),kek,aad:utf8.encode('vmk:secret'));
    await _saveMetadata(VaultMetadata(authMode:VaultAuthMode.pin,saltB64:base64Encode(salt),iterations:kdfIterations,wrappedVmkSecretB64:secret,wrappedVmkRecoveryB64:wrapped,biometricEnabled:false,autoLockSeconds:30,cloudBackupEnabled:false));
  }
  Future<SecretKey> recoverWithRecoveryKey({
    required String recoveryKey,
    required String newSecret,
    required VaultAuthMode newAuthMode,
  }) async {
    final meta = await loadMetadata();
    if (meta == null) throw StateError('Vault is not initialized');

    final recoveryWrappingKey = await _deriveKeyFromRecovery(recoveryKey);
    final vmkBytes = await _unwrapWithKey(
      meta.wrappedVmkRecoveryB64,
      recoveryWrappingKey,
      aad: utf8.encode('vmk:recovery'),
    );

    final salt = _randomBytes(16);
    validateSecret(newSecret,newAuthMode);
    final newKek = await _deriveKekFromSecret(
      secret: newSecret,
      salt: salt,
      iterations: kdfIterations,
    );
    final newWrappedSecret = await _wrapWithKey(
      vmkBytes,
      newKek,
      aad: utf8.encode('vmk:secret'),
    );

    await _saveMetadata(
      meta.copyWith(
        authMode: newAuthMode,
        saltB64: base64Encode(salt),
        iterations: kdfIterations,
        wrappedVmkSecretB64: newWrappedSecret,
      ),
    );

    return SecretKey(vmkBytes);
  }

  Future<void> changeSecret({
    required String currentSecret,
    required String newSecret,
    required VaultAuthMode newAuthMode,
  }) async {
    final vmk = await unlockWithSecret(currentSecret);
    final vmkBytes = await vmk.extractBytes();
    final meta = (await loadMetadata())!;
    final salt = _randomBytes(16);
    validateSecret(newSecret,newAuthMode);
    final newKek = await _deriveKekFromSecret(
      secret: newSecret,
      salt: salt,
      iterations: kdfIterations,
    );
    final newWrapped = await _wrapWithKey(
      vmkBytes,
      newKek,
      aad: utf8.encode('vmk:secret'),
    );

    await _saveMetadata(
      meta.copyWith(
        authMode: newAuthMode,
        saltB64: base64Encode(salt),
        iterations: kdfIterations,
        wrappedVmkSecretB64: newWrapped,
      ),
    );
  }

  Future<void> setBiometricEnabled(SecretKey vmk, bool enabled) async {
    final meta = await loadMetadata();
    if (meta == null) return;
    if (enabled) {
      final bytes = await vmk.extractBytes();
      await _store.write(_kBiometricVmk, base64Encode(bytes));
    } else {
      await _store.delete(_kBiometricVmk);
    }
    await _saveMetadata(meta.copyWith(biometricEnabled: enabled));
  }

  Future<void> updateSettings({
    int? autoLockSeconds,
    bool? cloudBackupEnabled,
  }) async {
    final meta = await loadMetadata();
    if (meta == null) return;
    await _saveMetadata(
      meta.copyWith(
        autoLockSeconds: autoLockSeconds ?? meta.autoLockSeconds,
        cloudBackupEnabled: cloudBackupEnabled ?? meta.cloudBackupEnabled,
      ),
    );
  }

  /// Encrypts arbitrary Vault item media bytes with a unique 256-bit File Key + AES-256-GCM.
  Future<({Uint8List encryptedBlob, String wrappedFileKeyB64})> encryptItemMedia({
    required Uint8List plainBytes,
    required SecretKey vmk,
    required String itemId,
    required String albumId,
  }) async {
    final fileKeyBytes = _randomBytes(32);
    final fileKey = SecretKey(fileKeyBytes);
    final nonce = _aesGcm.newNonce();
    final aad = utf8.encode('$itemId:$albumId:v1');

    final box = await _aesGcm.encrypt(
      plainBytes,
      secretKey: fileKey,
      nonce: nonce,
      aad: aad,
    );

    final encryptedBlob = Uint8List.fromList([
      ...nonce,
      ...box.cipherText,
      ...box.mac.bytes,
    ]);

    final wrappedFileKey = await _wrapWithKey(
      fileKeyBytes,
      vmk,
      aad: utf8.encode('fk:$itemId'),
    );

    return (encryptedBlob: encryptedBlob, wrappedFileKeyB64: wrappedFileKey);
  }

  Future<Uint8List> decryptItemMedia({
    required Uint8List encryptedBlob,
    required String wrappedFileKeyB64,
    required SecretKey vmk,
    required String itemId,
    required String albumId,
  }) async {
    final fileKeyBytes = await _unwrapWithKey(
      wrappedFileKeyB64,
      vmk,
      aad: utf8.encode('fk:$itemId'),
    );
    final fileKey = SecretKey(fileKeyBytes);
    final nonceLen = _aesGcm.nonceLength;
    if (encryptedBlob.length <= nonceLen + 16) {
      throw StateError('Corrupted encrypted vault blob');
    }

    final nonce = encryptedBlob.sublist(0, nonceLen);
    final cipherText = encryptedBlob.sublist(nonceLen, encryptedBlob.length - 16);
    final mac = Mac(encryptedBlob.sublist(encryptedBlob.length - 16));
    final aad = utf8.encode('$itemId:$albumId:v1');

    final plain = await _aesGcm.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: mac),
      secretKey: fileKey,
      aad: aad,
    );
    return Uint8List.fromList(plain);
  }

  Future<String> encryptUtf8WithVmk(String plaintext, SecretKey vmk) async {
    return _wrapWithKey(utf8.encode(plaintext), vmk, aad: utf8.encode('vault:index'));
  }

  Future<String> decryptUtf8WithVmk(String packedB64, SecretKey vmk) async {
    final bytes = await _unwrapWithKey(packedB64, vmk, aad: utf8.encode('vault:index'));
    return utf8.decode(bytes);
  }
}

final vaultCryptoServiceProvider = Provider<VaultCryptoService>((ref) {
  final id=ref.watch(authControllerProvider.select((s)=>s.valueOrNull?.id));
  return VaultCryptoService(accountId:id??'signed-out');
});
