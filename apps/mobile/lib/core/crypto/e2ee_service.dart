import 'dart:convert';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class EncryptedPayload {
  const EncryptedPayload({
    required this.ciphertextB64,
    required this.nonceB64,
    required this.ephemeralPubKeyB64,
  });

  final String ciphertextB64;
  final String nonceB64;
  final String ephemeralPubKeyB64;
}

class E2eeService {
  E2eeService([FlutterSecureStorage? storage])
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
              iOptions: IOSOptions(
                accessibility: KeychainAccessibility.unlocked_this_device,
              ),
            );

  static const _kIdentityPrivateKey = 'vela_e2ee_x25519_priv_v1';
  static const _kIdentityPublicKey = 'vela_e2ee_x25519_pub_v1';

  final FlutterSecureStorage _storage;
  final X25519 _x25519 = X25519();
  final AesGcm _aesGcm = AesGcm.with256bits();
  final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  Future<String> ensureIdentityKeyPair() async {
    final existingPriv = await _storage.read(key: _kIdentityPrivateKey);
    final existingPub = await _storage.read(key: _kIdentityPublicKey);
    if (existingPriv != null && existingPub != null) {
      return existingPub;
    }

    final keyPair = await _x25519.newKeyPair();
    final privBytes = await keyPair.extractPrivateKeyBytes();
    final pubKey = await keyPair.extractPublicKey();
    final pubB64 = base64Encode(pubKey.bytes);

    await Future.wait([
      _storage.write(key: _kIdentityPrivateKey, value: base64Encode(privBytes)),
      _storage.write(key: _kIdentityPublicKey, value: pubB64),
    ]);
    return pubB64;
  }

  Future<SecretKey> _deriveConversationKey(String peerPublicKeyB64) async {
    final privB64 = await _storage.read(key: _kIdentityPrivateKey);
    if (privB64 == null) {
      await ensureIdentityKeyPair();
    }
    final localPrivB64 = await _storage.read(key: _kIdentityPrivateKey);
    final localPubB64 = await _storage.read(key: _kIdentityPublicKey);

    final localKeyPair = SimpleKeyPairData(
      base64Decode(localPrivB64!),
      publicKey: SimplePublicKey(base64Decode(localPubB64!), type: KeyPairType.x25519),
      type: KeyPairType.x25519,
    );
    final peerPublic = SimplePublicKey(
      base64Decode(peerPublicKeyB64),
      type: KeyPairType.x25519,
    );

    final sharedSecret = await _x25519.sharedSecretKey(
      keyPair: localKeyPair,
      remotePublicKey: peerPublic,
    );

    return _hkdf.deriveKey(
      secretKey: sharedSecret,
      nonce: utf8.encode('vela-e2ee-salt-v1'),
      info: utf8.encode('vela-direct-message-v1'),
    );
  }

  Future<EncryptedPayload> encryptText({
    required String plaintext,
    required String? peerPublicKeyB64,
  }) async {
    final myPub = await ensureIdentityKeyPair();
    if (peerPublicKeyB64 == null || peerPublicKeyB64.isEmpty) {
      throw StateError('Recipient has not published an encryption key yet.');
    }

    final aesKey = await _deriveConversationKey(peerPublicKeyB64);
    final nonce = _aesGcm.newNonce();
    final box = await _aesGcm.encrypt(
      utf8.encode(plaintext),
      secretKey: aesKey,
      nonce: nonce,
    );

    final combined = <int>[...box.cipherText, ...box.mac.bytes];
    return EncryptedPayload(
      ciphertextB64: base64Encode(combined),
      nonceB64: base64Encode(nonce),
      ephemeralPubKeyB64: myPub,
    );
  }

  Future<String> decryptText({
    required String ciphertextB64,
    required String? nonceB64,
    required String? peerPublicKeyB64,
  }) async {
    if (ciphertextB64.isEmpty) return '';
    if (nonceB64 == null || peerPublicKeyB64 == null || peerPublicKeyB64.isEmpty) {
      return '[Encrypted message]';
    }

    try {
      final raw = base64Decode(ciphertextB64);
      if (raw.length < 16) return '[Corrupted message]';
      final cipherBytes = raw.sublist(0, raw.length - 16);
      final macBytes = raw.sublist(raw.length - 16);

      final aesKey = await _deriveConversationKey(peerPublicKeyB64);
      final secretBox = SecretBox(
        cipherBytes,
        nonce: base64Decode(nonceB64),
        mac: Mac(macBytes),
      );
      final clear = await _aesGcm.decrypt(secretBox, secretKey: aesKey);
      return utf8.decode(clear);
    } catch (_) {
      return '[Unable to decrypt message]';
    }
  }

  Future<({List<int> encryptedBytes, String wrappedKeyB64, String sha256Hex})>
      encryptMediaBytes({
    required List<int> plainBytes,
    required String? peerPublicKeyB64,
  }) async {
    if (peerPublicKeyB64 == null || peerPublicKeyB64.isEmpty) {
      throw StateError('Recipient has not published an encryption key yet.');
    }
    final fileKey = await _aesGcm.newSecretKey();
    final fileKeyBytes = await fileKey.extractBytes();
    final fileNonce = _aesGcm.newNonce();
    final fileBox = await _aesGcm.encrypt(
      plainBytes,
      secretKey: fileKey,
      nonce: fileNonce,
    );
    final encryptedBlob = <int>[
      ...fileNonce,
      ...fileBox.cipherText,
      ...fileBox.mac.bytes,
    ];

    final digest = await Sha256().hash(encryptedBlob);
    final shaHex = digest.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

    final convKey = await _deriveConversationKey(peerPublicKeyB64);
    final keyNonce = _aesGcm.newNonce();
    final wrappedBox = await _aesGcm.encrypt(
      fileKeyBytes,
      secretKey: convKey,
      nonce: keyNonce,
    );
    final wrappedPayload = jsonEncode({
      'k': base64Encode([...wrappedBox.cipherText, ...wrappedBox.mac.bytes]),
      'n': base64Encode(keyNonce),
    });

    return (
      encryptedBytes: encryptedBlob,
      wrappedKeyB64: base64Encode(utf8.encode(wrappedPayload)),
      sha256Hex: shaHex,
    );
  }

  Future<List<int>> decryptMediaBytes({
    required List<int> encryptedBlob,
    required String wrappedKeyB64,
    required String peerPublicKeyB64,
  }) async {
    final payloadJson =
        jsonDecode(utf8.decode(base64Decode(wrappedKeyB64))) as Map<String, dynamic>;
    final keyCipherCombined = base64Decode(payloadJson['k'] as String);
    final keyNonce = base64Decode(payloadJson['n'] as String);

    final convKey = await _deriveConversationKey(peerPublicKeyB64);
    final fileKeyBytes = await _aesGcm.decrypt(
      SecretBox(
        keyCipherCombined.sublist(0, keyCipherCombined.length - 16),
        nonce: keyNonce,
        mac: Mac(keyCipherCombined.sublist(keyCipherCombined.length - 16)),
      ),
      secretKey: convKey,
    );

    final fileKey = SecretKey(fileKeyBytes);
    final nonceLen = _aesGcm.nonceLength;
    final fileNonce = encryptedBlob.sublist(0, nonceLen);
    final cipherText = encryptedBlob.sublist(nonceLen, encryptedBlob.length - 16);
    final mac = Mac(encryptedBlob.sublist(encryptedBlob.length - 16));

    return _aesGcm.decrypt(
      SecretBox(cipherText, nonce: fileNonce, mac: mac),
      secretKey: fileKey,
    );
  }
}

final e2eeServiceProvider = Provider<E2eeService>((ref) => E2eeService());
