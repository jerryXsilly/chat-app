import 'dart:convert';
import 'dart:typed_data';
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

  String? _account;
  String? _expected;
  bool ready=false;
  String get _kIdentityPrivateKey=>'vela_e2ee_x25519_priv_v1_$_account';
  String get _kIdentityPublicKey=>'vela_e2ee_x25519_pub_v1_$_account';

  final FlutterSecureStorage _storage;
  final X25519 _x25519 = X25519();
  final AesGcm _aesGcm = AesGcm.with256bits();
  final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  /// Derived conversation keys per peer public key (X25519 + HKDF is the
  /// expensive part of decrypting a long history).
  final Map<String, SecretKey> _keyCache = {};
  SimpleKeyPairData? _pendingReset;

  Future<String?> bindAccount(String id,String? published)async {
    _account=id;_expected=published;ready=false;_keyCache.clear();_pendingReset=null;
    if(published!=null && published.isNotEmpty){
      if(await _storage.read(key:_kIdentityPublicKey)!=published){
        if(await _storage.read(key:'vela_e2ee_x25519_pub_v1')!=published)return null;
        final old=await _storage.read(key:'vela_e2ee_x25519_priv_v1');if(old==null)return null;
        await _storage.write(key:_kIdentityPrivateKey,value:old);await _storage.write(key:_kIdentityPublicKey,value:published);
      }
      if(await _storage.read(key:_kIdentityPrivateKey)==null)return null;
    }
    final key=await ensureIdentityKeyPair();ready=true;_expected=key;return key;
  }
  Future<({String code,String envelope})> createLink()async{
    if(!ready)throw StateError('Link this device first');
    final secret=await _aesGcm.newSecretKey();
    final bytes=base64Decode((await _storage.read(key:_kIdentityPrivateKey))!);
    final box=await _aesGcm.encrypt(bytes,secretKey:secret,aad:utf8.encode('vela-device-$_account'));
    return (code:base64Url.encode(await secret.extractBytes()),envelope:base64Encode(box.concatenation()));
  }
  Future<void> acceptLink(String code,String envelope)async{
    final box=SecretBox.fromConcatenation(base64Decode(envelope),nonceLength:_aesGcm.nonceLength,macLength:16);
    final raw=await _aesGcm.decrypt(box,secretKey:SecretKey(base64Url.decode(code.trim())),aad:utf8.encode('vela-device-$_account'));
    final pair=await _x25519.newKeyPairFromSeed(raw);
    final pub=base64Encode((await pair.extractPublicKey()).bytes);
    if(pub!=_expected)throw StateError('Wrong chat identity');
    await _storage.write(key:_kIdentityPrivateKey,value:base64Encode(raw));
    await _storage.write(key:_kIdentityPublicKey,value:pub);ready=true;_keyCache.clear();
  }

  /// Whether this device holds the private key matching the published one.
  bool get hasChatKeys => ready;

  /// Step 1 of a chat-key reset: create a new identity key pair in memory and
  /// return its public key for the server. Nothing is stored yet, so a failed
  /// server call leaves the current state untouched.
  Future<String> prepareReset() async {
    if (_account == null) throw StateError('Sign in first');
    final pair = await _x25519.newKeyPair();
    final data = await pair.extract();
    _pendingReset = data;
    return base64Encode(data.publicKey.bytes);
  }

  /// Step 2: the server accepted the new public key; store the private key.
  Future<void> commitReset() async {
    final pending = _pendingReset;
    if (pending == null || _account == null) throw StateError('No key reset in progress');
    final pub = base64Encode(pending.publicKey.bytes);
    await _storage.write(key: _kIdentityPrivateKey, value: base64Encode(await pending.extractPrivateKeyBytes()));
    await _storage.write(key: _kIdentityPublicKey, value: pub);
    _expected = pub;
    ready = true;
    _pendingReset = null;
    _keyCache.clear();
  }
  Future<String> ensureIdentityKeyPair() async {
    if(_account==null)throw StateError('Sign in first');
    if(_expected!=null && !ready && await _storage.read(key:_kIdentityPublicKey)!=_expected)throw StateError('Link chat keys in Settings first');
    final existingPriv = await _storage.read(key: _kIdentityPrivateKey);
    final existingPub = await _storage.read(key: _kIdentityPublicKey);
    if (existingPriv != null && existingPub != null) {
      return existingPub;
    }

    if(_expected!=null)throw StateError('Link chat keys in Settings first');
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
    if(!ready)throw StateError('Link chat keys in Settings first');
    final cached = _keyCache[peerPublicKeyB64];
    if (cached != null) return cached;
    final derived = await _deriveUncached(peerPublicKeyB64);
    if (_keyCache.length > 64) _keyCache.clear();
    _keyCache[peerPublicKeyB64] = derived;
    return derived;
  }

  Future<SecretKey> _deriveUncached(String peerPublicKeyB64) async {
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

  static const undecryptable = '[Unable to decrypt message]';

  /// Decrypts a direct message. [alternatePeerKeys] are earlier identity keys
  /// of the peer (for example the sender key recorded on older messages); they
  /// are tried in order when the current key does not authenticate, so history
  /// stays readable after the peer reset their chat keys.
  Future<String> decryptText({
    required String ciphertextB64,
    required String? nonceB64,
    required String? peerPublicKeyB64,
    Iterable<String?> alternatePeerKeys = const [],
  }) async {
    if (ciphertextB64.isEmpty) return '';
    final candidates = <String>{
      if (peerPublicKeyB64 != null && peerPublicKeyB64.isNotEmpty) peerPublicKeyB64,
      for (final k in alternatePeerKeys)
        if (k != null && k.isNotEmpty) k,
    };
    if (nonceB64 == null || candidates.isEmpty) {
      return '[Encrypted message]';
    }
    if (!ready) return '[Link chat keys in Settings to read this message]';

    final List<int> raw;
    final List<int> nonce;
    try {
      raw = base64Decode(ciphertextB64);
      nonce = base64Decode(nonceB64);
    } catch (_) {
      return '[Corrupted message]';
    }
    if (raw.length < 16) return '[Corrupted message]';
    final secretBox = SecretBox(
      raw.sublist(0, raw.length - 16),
      nonce: nonce,
      mac: Mac(raw.sublist(raw.length - 16)),
    );
    for (final key in candidates) {
      try {
        final clear = await _aesGcm.decrypt(secretBox, secretKey: await _deriveConversationKey(key));
        return utf8.decode(clear);
      } catch (_) {
        // Wrong key (or tampered data): try the next candidate.
      }
    }
    return undecryptable;
  }

  Future<({Uint8List encryptedBytes, String wrappedKeyB64, String sha256Hex})>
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
    // Typed buffer: a plain List<int> would use 8 bytes per byte of media.
    final encryptedBlob = (BytesBuilder(copy: false)
          ..add(fileNonce)
          ..add(fileBox.cipherText)
          ..add(fileBox.mac.bytes))
        .takeBytes();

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
    Iterable<String?> alternatePeerKeys = const [],
  }) async {
    final payloadJson =
        jsonDecode(utf8.decode(base64Decode(wrappedKeyB64))) as Map<String, dynamic>;
    final keyCipherCombined = base64Decode(payloadJson['k'] as String);
    final keyNonce = base64Decode(payloadJson['n'] as String);
    if (encryptedBlob.length < _aesGcm.nonceLength + 16) throw StateError('Corrupted media');

    final wrapped = SecretBox(
      keyCipherCombined.sublist(0, keyCipherCombined.length - 16),
      nonce: keyNonce,
      mac: Mac(keyCipherCombined.sublist(keyCipherCombined.length - 16)),
    );
    List<int>? fileKeyBytes;
    for (final key in <String>{peerPublicKeyB64, for (final k in alternatePeerKeys) if (k != null && k.isNotEmpty) k}) {
      try {
        fileKeyBytes = await _aesGcm.decrypt(wrapped, secretKey: await _deriveConversationKey(key));
        break;
      } catch (_) {}
    }
    if (fileKeyBytes == null) throw StateError('Unable to decrypt media');

    final fileKey = SecretKey(fileKeyBytes);
    final nonceLen = _aesGcm.nonceLength;
    final blob = encryptedBlob is Uint8List ? encryptedBlob : Uint8List.fromList(encryptedBlob);
    final fileNonce = Uint8List.sublistView(blob, 0, nonceLen);
    final cipherText = Uint8List.sublistView(blob, nonceLen, blob.length - 16);
    final mac = Mac(Uint8List.sublistView(blob, blob.length - 16));

    try {
      return await _aesGcm.decrypt(
        SecretBox(cipherText, nonce: fileNonce, mac: mac),
        secretKey: fileKey,
      );
    } on SecretBoxAuthenticationError {
      throw StateError('The attachment is damaged or was modified.');
    }
  }
}

final e2eeServiceProvider = Provider<E2eeService>((ref) => E2eeService());
