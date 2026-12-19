import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:vela_mobile/features/vault/data/vault_crypto_service.dart';
import 'package:vela_mobile/features/vault/data/vault_models.dart';

class _InMemoryStore implements KeyValueSecureStore {
  final Map<String, String> _data = {};

  @override
  Future<void> delete(String key) async => _data.remove(key);

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async => _data[key] = value;
}

void main() {
  test('Vault AES-256-GCM encrypts/decrypts media, rejects wrong PIN, and rotates PIN', () async {
    final store = _InMemoryStore();
    final crypto = VaultCryptoService(store: store, kdfIterations: 1000);

    final init = await crypto.initializeVault(
      secret: '482910',
      authMode: VaultAuthMode.pin,
      enableBiometrics: false,
    );

    final plainBytes = Uint8List.fromList([10, 20, 30, 40, 50, 99, 120]);
    final encrypted = await crypto.encryptItemMedia(
      plainBytes: plainBytes,
      vmk: init.vmk,
      itemId: 'item-1',
      albumId: 'alb-1',
    );

    // Ensure ciphertext is distinct from plaintext
    expect(encrypted.encryptedBlob, isNot(equals(plainBytes)));

    // Wrong PIN fails
    expect(
      () => crypto.unlockWithSecret('000000'),
      throwsA(anything),
    );

    // Change PIN preserves ability to decrypt existing item
    await crypto.changeSecret(
      currentSecret: '482910',
      newSecret: '991122',
      newAuthMode: VaultAuthMode.pin,
    );

    final unlockedVmk = await crypto.unlockWithSecret('991122');
    final decrypted = await crypto.decryptItemMedia(
      encryptedBlob: encrypted.encryptedBlob,
      wrappedFileKeyB64: encrypted.wrappedFileKeyB64,
      vmk: unlockedVmk,
      itemId: 'item-1',
      albumId: 'alb-1',
    );
    expect(decrypted, equals(plainBytes));

    // Recovery key unlocks and resets secret
    final recoveredVmk = await crypto.recoverWithRecoveryKey(
      recoveryKey: init.recoveryKey,
      newSecret: 'StrongVaultPass!',
      newAuthMode: VaultAuthMode.password,
    );
    final decryptedAfterRecovery = await crypto.decryptItemMedia(
      encryptedBlob: encrypted.encryptedBlob,
      wrappedFileKeyB64: encrypted.wrappedFileKeyB64,
      vmk: recoveredVmk,
      itemId: 'item-1',
      albumId: 'alb-1',
    );
    expect(decryptedAfterRecovery, equals(plainBytes));
  });
}
