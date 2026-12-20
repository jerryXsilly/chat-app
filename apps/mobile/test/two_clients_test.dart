// End-to-end check with two real Dart clients against the local backend
// (`apps/backend/scripts/local.cjs`, temporary data directory).
//
// Run: flutter test test/two_clients_test.dart   (needs Node and a built backend)
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vela_mobile/core/config/app_config.dart';
import 'package:vela_mobile/core/crypto/e2ee_service.dart';
import 'package:vela_mobile/core/network/api_client.dart';
import 'package:vela_mobile/core/network/socket_service.dart';
import 'package:vela_mobile/core/storage/secure_token_storage.dart';
import 'package:vela_mobile/features/auth/data/auth_repository.dart';
import 'package:vela_mobile/features/auth/presentation/account_code.dart';
import 'package:vela_mobile/features/chat/data/chat_models.dart';
import 'package:vela_mobile/features/chat/data/chat_repository.dart';
import 'package:vela_mobile/features/media/data/media_repository.dart';
import 'package:vela_mobile/features/vault/data/vault_crypto_service.dart';
import 'package:vela_mobile/features/vault/data/vault_models.dart';
import 'package:vela_mobile/features/vault/data/vault_storage_service.dart';

const password = 'a-test-password';

/// Records alerts instead of posting Android notifications. Tests have no
/// Android host; the app itself keeps using [PlatformAlertSink].
class RecordingAlertSink extends AlertSink {
  final shown = <Map<String, dynamic>>[];
  final _events = StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get events => _events.stream;

  @override
  Future<void> requestPermission() async {}
  @override
  Future<void> show(Map<String, dynamic> alert) async {
    shown.add(alert);
    _events.add(alert);
  }

  @override
  Future<void> clear() async {}
  @override
  Future<void> dismiss(String key) async {}
}

/// In-memory session storage (one per simulated device).
class MemoryTokens extends SecureTokenStorage {
  String? access, refresh, session;
  @override
  Future<String?> getAccessToken() async => access;
  @override
  Future<String?> getRefreshToken() async => refresh;
  @override
  Future<String?> getSessionId() async => session;
  @override
  Future<void> saveSession({required String accessToken, required String refreshToken, required String sessionId}) async {
    access = accessToken;
    refresh = refreshToken;
    session = sessionId;
  }

  @override
  Future<void> updateTokens({required String accessToken, required String refreshToken}) async {
    access = accessToken;
    refresh = refreshToken;
  }

  @override
  Future<void> saveProfileJson(String json) async {}
  @override
  Future<String?> getProfileJson() async => null;
  @override
  Future<void> clear() async => access = refresh = session = null;
}

/// Per-device key store (the plugin's test mock is one global map, but each
/// simulated phone needs its own chat key).
class MemorySecureStorage extends FlutterSecureStorage {
  MemorySecureStorage();
  final Map<String, String> data = {};

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      data[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      data.remove(key);
    } else {
      data[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      data.remove(key);
}

class Device {
  Device() {
    socket = SocketService(tokens, alerts: alerts, tokenProvider: api.freshAccessToken);
  }

  final keys = E2eeService(MemorySecureStorage());
  final tokens = MemoryTokens();
  final alerts = RecordingAlertSink();
  late final api = ApiClient(tokens);
  late final auth = AuthRepository(api, tokens);
  late final chat = ChatRepository(api);
  late final SocketService socket;
  late String id, pub;

  Future<void> register(String name) async {
    final user = await auth.signup(username: name, displayName: name, password: password, recoveryCode: newAccountCode());
    id = user.id;
    pub = (await keys.bindAccount(id, null))!;
    await auth.updateProfile(publicIdentityKey: pub);
    await connect();
  }

  Future<void> connect() async {
    await socket.connect();
    await waitUntil(() => socket.isConnected, 'socket connected');
  }

  void dispose() {
    socket.dispose();
    api.dio.close(force: true);
  }
}

Future<void> waitUntil(bool Function() check, String what, {Duration timeout = const Duration(seconds: 10)}) async {
  final end = DateTime.now().add(timeout);
  while (!check()) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

Future<T> next<T>(Stream<T> stream, bool Function(T) test, {int seconds = 8}) =>
    stream.firstWhere(test).timeout(Duration(seconds: seconds));

class Backend {
  Backend(this.port, this.dir);
  final int port;
  final Directory dir;
  Process? _proc;

  Future<void> start() async {
    final proc = await Process.start(
      Platform.isWindows ? 'node.exe' : 'node',
      ['scripts/local.cjs'],
      workingDirectory: '../backend',
      environment: {'PORT': '$port', 'HOST': '127.0.0.1', 'VELA_DATA': dir.path, 'VELA_TEST_SERVER': '1'},
    );
    _proc = proc;
    proc.stderr.transform(utf8.decoder).listen(stderr.write);
    final ready = Completer<void>();
    // Keep draining stdout so the server never blocks on a full pipe.
    proc.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
      if (line.contains('Vela files:') && !ready.isCompleted) ready.complete();
    });
    await ready.future.timeout(const Duration(seconds: 45));
  }

  Future<void> stop() async {
    final proc = _proc;
    if (proc == null) return;
    _proc = null;
    proc.stdin.writeln('stop');
    await proc.exitCode.timeout(const Duration(seconds: 15), onTimeout: () {
      proc.kill();
      return -1;
    });
  }
}

Future<String> sendText(Device from, String conversationId, String peerKey, String text, String clientMsgId) async {
  final enc = await from.keys.encryptText(plaintext: text, peerPublicKeyB64: peerKey);
  final ack = await from.socket.emitWithAck('message:send', {
    'conversationId': conversationId,
    'clientMsgId': clientMsgId,
    'type': 'TEXT',
    'ciphertext': enc.ciphertextB64,
    'nonce': enc.nonceB64,
    'ephemeralPubKey': enc.ephemeralPubKeyB64,
  });
  expect(ack?['ok'], true, reason: 'message:send ack $ack');
  return (ack!['message'] as Map)['id'] as String;
}

void main() {
  test('Two clients: messaging, receipts, media, files, keys, sessions, recovery and reconnect', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('vela-dart-');
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();
    final backend = Backend(port, dir);
    addTearDown(() async {
      await backend.stop();
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    await backend.start();
    await AppConfig.setServer('http://127.0.0.1:$port');

    final alice = Device(), bob = Device();
    addTearDown(alice.dispose);
    addTearDown(bob.dispose);
    await alice.register('alice');
    await bob.register('bob');

    // Conversation detail carries the peer's current key (M5).
    final conv = await alice.chat.openDirectConversation(bob.id);
    expect(conv.peer?.publicIdentityKey, bob.pub);
    final detail = await bob.chat.fetchConversation(conv.id);
    expect(detail.peer?.publicIdentityKey, alice.pub);
    expect(detail.blocked, isFalse);

    // 1. Encrypted text, live delivery and a notification alert for the recipient.
    final incoming = next(bob.socket.onNewMessage, (m) => m['conversationId'] == conv.id);
    final alert = next(bob.alerts.events, (a) => a['type'] == 'NEW_MESSAGE');
    final firstId = await sendText(alice, conv.id, bob.pub, 'hello bob', 'hello-world-0001');
    final raw = await incoming;
    expect(await bob.keys.decryptText(ciphertextB64: raw['ciphertext'], nonceB64: raw['nonce'], peerPublicKeyB64: alice.pub), 'hello bob');
    final shown = await alert;
    expect(shown['conversationId'], conv.id);
    expect(shown['title'], 'Message from alice');
    expect(shown.toString(), isNot(contains('hello bob')), reason: 'notifications never carry plaintext');

    // 2. Delivery and read receipts reach the sender.
    final delivered = next(alice.socket.onDelivered, (e) => e['messageId'] == firstId);
    bob.socket.emit('message:delivered', {'messageId': firstId});
    await delivered;
    final read = next(alice.socket.onRead, (e) => (e['messageIds'] as List).contains(firstId));
    await bob.chat.markConversationRead(conv.id);
    await read;

    // 3. Typing indicator.
    final typing = next(bob.socket.onTyping, (e) => e['conversationId'] == conv.id && e['isTyping'] == true);
    alice.socket.emit('typing:start', {'conversationId': conv.id});
    await typing;

    // 4. Encrypted photo.
    final media = File('${dir.path}/photo.jpg');
    final bytes = List<int>.generate(8192, (i) => i % 251);
    await media.writeAsBytes(bytes);
    final photoId = await MediaRepository(alice.api, alice.keys)
        .uploadEncryptedMedia(conversationId: conv.id, file: media, mimeType: 'image/jpeg', peerPublicKey: bob.pub);
    final caption = await alice.keys.encryptText(plaintext: '', peerPublicKeyB64: bob.pub);
    await alice.chat.sendMessageRest(
        conversationId: conv.id, clientMsgId: 'image-test-01', type: 'IMAGE', ciphertext: caption.ciphertextB64, nonce: caption.nonceB64, attachmentIds: [photoId]);
    final history = await bob.chat.fetchMessages(conv.id);
    expect(history.items.first.attachments.single.id, photoId);
    final photo = await MediaRepository(bob.api, bob.keys, tempDirectory: dir).downloadAndDecryptMedia(mediaId: photoId, peerPublicKey: alice.pub);
    expect(await photo.localFile.readAsBytes(), bytes);

    // 5. Encrypted file: name and type only exist inside the encrypted message.
    final doc = File('${dir.path}/upload.bin');
    final docBytes = Uint8List.fromList(List<int>.generate(20000, (i) => (i * 7) % 256));
    await doc.writeAsBytes(docBytes);
    final fileId = await MediaRepository(alice.api, alice.keys)
        .uploadEncryptedMedia(conversationId: conv.id, file: doc, mimeType: fileTransportMime, peerPublicKey: bob.pub);
    final info = const FileMessageInfo(name: 'Quarterly report.pdf', mimeType: 'application/pdf', sizeBytes: 20000).encode();
    final infoEnc = await alice.keys.encryptText(plaintext: info, peerPublicKeyB64: bob.pub);
    await alice.chat.sendMessageRest(
        conversationId: conv.id, clientMsgId: 'file-test-0001', type: 'FILE', ciphertext: infoEnc.ciphertextB64, nonce: infoEnc.nonceB64, ephemeralPubKey: infoEnc.ephemeralPubKeyB64, attachmentIds: [fileId]);
    final fileMsg = (await bob.chat.fetchMessages(conv.id)).items.first;
    expect(fileMsg.type, 'FILE');
    final fileText = await bob.keys.decryptText(ciphertextB64: fileMsg.ciphertext, nonceB64: fileMsg.nonce, peerPublicKeyB64: alice.pub);
    final parsed = FileMessageInfo.tryParse(fileText)!;
    expect(parsed.name, 'Quarterly report.pdf');
    final saved = await MediaRepository(bob.api, bob.keys, tempDirectory: dir)
        .downloadAndDecryptMedia(mediaId: fileId, peerPublicKey: alice.pub, fileName: parsed.name);
    expect(saved.localFile.path, contains('vela_shared'));
    expect(await saved.localFile.readAsBytes(), docBytes);

    // 6. An attachment without an end-to-end key is refused by the client (M15).
    final plain = utf8.encode('not encrypted');
    final presign = await alice.api.dio.post<Map<String, dynamic>>('/media/presign-upload',
        data: {'conversationId': conv.id, 'mimeType': 'image/jpeg', 'sizeBytes': plain.length});
    await Dio().put<void>(AppConfig.transferUrl(presign.data!['uploadUrl'] as String),
        data: Stream.value(plain), options: Options(headers: {'Content-Type': 'image/jpeg', 'Content-Length': plain.length}));
    final plainId = presign.data!['mediaId'] as String;
    await alice.api.dio.post<void>('/media/$plainId/complete', data: <String, dynamic>{});
    await alice.chat.sendMessageRest(
        conversationId: conv.id, clientMsgId: 'plain-media-01', type: 'IMAGE', ciphertext: caption.ciphertextB64, nonce: caption.nonceB64, attachmentIds: [plainId]);
    await expectLater(
      MediaRepository(bob.api, bob.keys, tempDirectory: dir).downloadAndDecryptMedia(mediaId: plainId, peerPublicKey: alice.pub),
      throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('not end-to-end encrypted'))),
    );

    // 7. Device link: a second phone receives the chat key.
    final link = await bob.keys.createLink();
    await bob.api.dio.post('/users/me/chat-link', data: {'envelope': link.envelope});
    final secondPhone = E2eeService(MemorySecureStorage());
    expect(await secondPhone.bindAccount(bob.id, bob.pub), isNull, reason: 'a new phone has no chat key yet');
    final stored = (await bob.api.dio.get('/users/me/chat-link')).data['chatEnvelope'];
    await expectLater(secondPhone.acceptLink(newAccountCode(), stored as String), throwsA(anything), reason: 'wrong code');
    await secondPhone.acceptLink(link.code, stored);
    expect(await secondPhone.decryptText(ciphertextB64: raw['ciphertext'], nonceB64: raw['nonce'], peerPublicKeyB64: alice.pub), 'hello bob');

    // Chat key reset (lost phone): bob is told, alice's old messages stay
    // readable for bob through the sender key stored on each message.
    final keyChanged = next(bob.socket.onKeyChanged, (e) => e['userId'] == alice.id);
    final newAlicePub = await alice.keys.prepareReset();
    await alice.auth.resetIdentityKey(password: password, publicIdentityKey: newAlicePub);
    await alice.keys.commitReset();
    await keyChanged;
    expect((await bob.chat.fetchConversation(conv.id)).peer?.publicIdentityKey, newAlicePub);
    expect(
      await bob.keys.decryptText(ciphertextB64: raw['ciphertext'], nonceB64: raw['nonce'], peerPublicKeyB64: newAlicePub),
      E2eeService.undecryptable,
      reason: 'the new key alone cannot open old messages',
    );
    expect(
      await bob.keys.decryptText(
        ciphertextB64: raw['ciphertext'],
        nonceB64: raw['nonce'],
        peerPublicKeyB64: newAlicePub,
        alternatePeerKeys: [raw['ephemeralPubKey'] as String?],
      ),
      'hello bob',
    );
    final reply = await bob.keys.encryptText(plaintext: 'welcome back', peerPublicKeyB64: newAlicePub);
    expect(await alice.keys.decryptText(ciphertextB64: reply.ciphertextB64, nonceB64: reply.nonceB64, peerPublicKeyB64: bob.pub), 'welcome back');

    // 8. Session revocation reaches the other device immediately.
    final bob2 = Device();
    addTearDown(bob2.dispose);
    await bob2.auth.login(identifier: 'bob', password: password);
    final revoked = Completer<void>();
    bob2.socket.onRevoked = () {
      if (!revoked.isCompleted) revoked.complete();
    };
    await bob2.connect();
    final sessions = await bob.auth.listSessions();
    final second = sessions.firstWhere((s) => !s.isCurrent);
    await bob.auth.revokeSession(second.id);
    await revoked.future.timeout(const Duration(seconds: 8));
    await expectLater(bob2.auth.fetchMe(), throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 401)));

    // "Sign out all other devices" ends every other session but keeps this one.
    final bob3 = Device();
    addTearDown(bob3.dispose);
    await bob3.auth.login(identifier: 'bob', password: password);
    expect(await bob.auth.revokeOtherSessions(), 1);
    await expectLater(bob3.auth.fetchMe(), throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 401)));
    expect((await bob.auth.listSessions()).map((s) => s.isCurrent), [true]);

    // 9. Password reset with a one-time recovery code, then account deletion.
    final carol = Device();
    addTearDown(carol.dispose);
    final code = newAccountCode();
    await carol.auth.signup(username: 'carol', displayName: 'Carol', password: password, recoveryCode: code);
    final replacement = newAccountCode();
    await carol.auth.confirmRecovery(
        username: 'carol', recoveryCode: code, newRecoveryCode: replacement, newPassword: 'a-new-password-0');
    await expectLater(carol.auth.confirmRecovery(username: 'carol', recoveryCode: code, newPassword: 'another-password'),
        throwsA(isA<ApiException>()), reason: 'recovery codes are single use');
    await expectLater(carol.auth.login(identifier: 'carol', password: password), throwsA(isA<ApiException>()),
        reason: 'the old password stops working');
    // The replacement code registered during the reset works exactly once too.
    await carol.auth.confirmRecovery(username: 'carol', recoveryCode: replacement, newPassword: 'a-new-password-1');
    await expectLater(
        carol.auth.confirmRecovery(username: 'carol', recoveryCode: replacement, newPassword: 'another-password'),
        throwsA(isA<ApiException>()));
    await carol.auth.login(identifier: 'carol', password: 'a-new-password-1');
    await expectLater(carol.auth.deleteAccount('wrong-password'), throwsA(isA<ApiException>()));
    await carol.auth.deleteAccount('a-new-password-1');
    await expectLater(carol.auth.login(identifier: 'carol', password: 'a-new-password-1'), throwsA(isA<ApiException>()));

    // 10. Vault backup and restore on a new device.
    final crypto = VaultCryptoService(accountId: bob.id, kdfIterations: 1000);
    final storage = VaultStorageService(crypto, bob.api, supportDirectory: dir);
    final vault = await crypto.initializeVault(secret: '4321', authMode: VaultAuthMode.pin, enableBiometrics: false);
    final item = await storage.importMedia(sourceFile: media, mediaType: VaultMediaType.image, vmk: vault.vmk, albumId: 'album');
    expect(await storage.decryptItemBytes(item.copyWith(moveToRoot: true), vault.vmk), bytes);
    await storage.backupCatalog([], vault.vmk);
    await storage.backupItemToCloud(item, vault.vmk);
    FlutterSecureStorage.setMockInitialValues({});
    final fresh = VaultCryptoService(accountId: bob.id, kdfIterations: 1000);
    final restored = VaultStorageService(fresh, bob.api, supportDirectory: Directory('${dir.path}/restored'));
    await expectLater(restored.restoreBackup('incorrect', '9876'), throwsA(anything));
    expect(await fresh.isInitialized(), false);
    await restored.restoreBackup(vault.recoveryKey, '9876');
    final vmk = await fresh.unlockWithSecret('9876');
    final restoredItem = (await restored.loadIndex(vmk)).items.single;
    expect(restoredItem.albumId, isNull);
    expect(await restored.decryptItemBytes(restoredItem, vmk), bytes);

    // 11. Backend restart: both sockets reconnect on their own and messages
    // flow again; data written before the restart is still there.
    final aliceDown = next(alice.socket.onConnectionChanged, (c) => c == false, seconds: 20);
    await backend.stop();
    await aliceDown;
    final aliceBack = next(alice.socket.onConnected, (_) => true, seconds: 60);
    final bobBack = next(bob.socket.onConnected, (_) => true, seconds: 60);
    await backend.start();
    await Future.wait([aliceBack, bobBack]);
    final afterRestart = next(bob.socket.onNewMessage, (m) => m['clientMsgId'] == 'after-restart-01', seconds: 10);
    final restartEnc = await alice.keys.encryptText(plaintext: 'still here', peerPublicKeyB64: bob.pub);
    final restartAck = await alice.socket.emitWithAck('message:send', {
      'conversationId': conv.id,
      'clientMsgId': 'after-restart-01',
      'type': 'TEXT',
      'ciphertext': restartEnc.ciphertextB64,
      'nonce': restartEnc.nonceB64,
      'ephemeralPubKey': restartEnc.ephemeralPubKeyB64,
    });
    expect(restartAck?['ok'], true);
    final restartRaw = await afterRestart;
    expect(
      await bob.keys.decryptText(ciphertextB64: restartRaw['ciphertext'], nonceB64: restartRaw['nonce'], peerPublicKeyB64: newAlicePub),
      'still here',
    );
    final persisted = await bob.chat.fetchMessages(conv.id);
    expect(persisted.items.any((m) => m.id == firstId), isTrue);
  }, timeout: const Timeout(Duration(minutes: 4)));
}
