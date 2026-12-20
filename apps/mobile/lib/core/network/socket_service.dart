import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../config/app_config.dart';
import '../storage/secure_token_storage.dart';
import 'api_client.dart';
import 'quiet_close_web_socket.dart';

/// Where realtime alerts (new message, incoming/missed call) are shown.
///
/// The default [PlatformAlertSink] posts Android system notifications through
/// `MainActivity` (channel `app.vela/alerts`). Tests and non-Android platforms
/// inject another sink, so no platform channel is touched without a binding.
abstract class AlertSink {
  const AlertSink();
  Future<void> requestPermission();

  /// Shows a system notification for a `notification:new` event (the Android
  /// side skips it while Vela is visible).
  Future<void> show(Map<String, dynamic> alert);

  /// Removes all Vela message/call notifications.
  Future<void> clear();

  /// Removes the notification for one conversation or call.
  Future<void> dismiss(String key);
}

class PlatformAlertSink extends AlertSink {
  const PlatformAlertSink();
  static const channel = MethodChannel('app.vela/alerts');

  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<T?> _invoke<T>(String method, [Object? args]) async {
    if (!_android) return null;
    try {
      return await channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      // Running without the Android host (e.g. widget tests).
    } on PlatformException {
      // Notifications are best effort; never break realtime handling.
    }
    return null;
  }

  @override
  Future<void> requestPermission() => _invoke<void>('request');
  @override
  Future<void> show(Map<String, dynamic> alert) => _invoke<void>('show', alert);
  @override
  Future<void> clear() => _invoke<void>('clear');
  @override
  Future<void> dismiss(String key) => _invoke<void>('dismiss', {'key': key});

  /// Screen to open after the user tapped a notification (consumed once).
  Future<String?> consumeRoute() => _invoke<String>('consumeRoute');
}

/// Discards alerts (used where no notification UI exists).
class SilentAlertSink extends AlertSink {
  const SilentAlertSink();
  @override
  Future<void> requestPermission() async {}
  @override
  Future<void> show(Map<String, dynamic> alert) async {}
  @override
  Future<void> clear() async {}
  @override
  Future<void> dismiss(String key) async {}
}

/// Realtime connection to `/realtime` with a reconnect supervisor.
///
/// * Every (re)connect handshake asks [tokenProvider] for a fresh access token,
///   so an expired token never strands the socket.
/// * When the server rejects the handshake (`unauthorized`) or ends the
///   session from its side (for example a backend restart), automatic
///   reconnection is resumed with exponential backoff.
/// * [onConnected] fires after every successful (re)connect so screens can
///   resync whatever happened while offline.
class SocketService {
  SocketService(
    this._storage, {
    AlertSink alerts = const PlatformAlertSink(),
    Future<String?> Function()? tokenProvider,
  })  : alerts = alerts,
        _tokenProvider = tokenProvider;

  final SecureTokenStorage _storage;
  final AlertSink alerts;
  final Future<String?> Function()? _tokenProvider;
  io.Socket? _socket;
  bool _stopped = true;
  int _attempt = 0;
  Timer? _retryTimer;

  final _newMessageController = StreamController<Map<String, dynamic>>.broadcast();
  final _deliveredController = StreamController<Map<String, dynamic>>.broadcast();
  final _readController = StreamController<Map<String, dynamic>>.broadcast();
  final _readSyncController = StreamController<Map<String, dynamic>>.broadcast();
  final _deletedController = StreamController<Map<String, dynamic>>.broadcast();
  final _typingController = StreamController<Map<String, dynamic>>.broadcast();
  final _presenceController = StreamController<Map<String, dynamic>>.broadcast();
  final _keyChangedController = StreamController<Map<String, dynamic>>.broadcast();
  final _notificationController = StreamController<Map<String, dynamic>>.broadcast();
  final _connectionController = StreamController<bool>.broadcast();
  final _connectedController = StreamController<void>.broadcast();
  final _rawEventController = StreamController<({String event, Map<String, dynamic> data})>.broadcast();

  Stream<Map<String, dynamic>> get onNewMessage => _newMessageController.stream;
  Stream<Map<String, dynamic>> get onDelivered => _deliveredController.stream;
  Stream<Map<String, dynamic>> get onRead => _readController.stream;
  /// This account read a conversation on another device.
  Stream<Map<String, dynamic>> get onReadSync => _readSyncController.stream;
  Stream<Map<String, dynamic>> get onDeleted => _deletedController.stream;
  Stream<Map<String, dynamic>> get onTyping => _typingController.stream;
  Stream<Map<String, dynamic>> get onPresence => _presenceController.stream;
  /// A conversation peer started a new chat identity key.
  Stream<Map<String, dynamic>> get onKeyChanged => _keyChangedController.stream;
  /// A new entry for the notification history (message, missed call).
  Stream<Map<String, dynamic>> get onNotification => _notificationController.stream;
  /// true when connected, false when the connection dropped.
  Stream<bool> get onConnectionChanged => _connectionController.stream;
  /// Fires after every successful connect or reconnect.
  Stream<void> get onConnected => _connectedController.stream;
  Stream<({String event, Map<String, dynamic> data})> get onRawEvent => _rawEventController.stream;

  void Function()? onRevoked;
  bool get isConnected => _socket?.connected ?? false;
  bool get isActive => !_stopped;

  static const callEvents = [
    'call:incoming',
    'call:accepted',
    'call:rejected',
    'call:offer',
    'call:answer',
    'call:ice-candidate',
    'call:ended',
    'call:missed',
    'call:handled-elsewhere',
  ];

  String get _socketUrl {
    final uri = Uri.parse(AppConfig.apiBaseUrl);
    return '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}/realtime';
  }

  Future<String?> _token() async {
    try {
      final fresh = await (_tokenProvider?.call() ?? _storage.getAccessToken());
      return fresh;
    } catch (_) {
      return _storage.getAccessToken();
    }
  }

  Future<void> connect() async {
    final token = await _token();
    if (token == null || token.isEmpty) return;
    _stopped = false;
    final existing = _socket;
    if (existing != null) {
      if (!existing.connected) existing.connect();
      return;
    }

    final socket = io.io(
      _socketUrl,
      io.OptionBuilder()
          .enableForceNew()
          .setTransports(['websocket'])
          .enableReconnection()
          .setReconnectionDelay(1000)
          .setReconnectionDelayMax(10000)
          .disableAutoConnect()
          // Tolerates server-side closes (revoked session) without an uncaught error.
          .setWebSocketConnector(quietCloseWebSocketConnector)
          // Called on every handshake, so reconnects always present a fresh token.
          .setAuthFn((send) {
            _token().then(
              (t) => send({'token': t ?? ''}),
              onError: (Object _) => send({'token': ''}),
            );
          })
          .build(),
    );
    _socket = socket;
    _wire(socket);
    socket.connect();
  }

  void _wire(io.Socket socket) {
    socket.onConnect((_) {
      _attempt = 0;
      _retryTimer?.cancel();
      _connectionController.add(true);
      _connectedController.add(null);
      // Acknowledge everything that arrived while this device was offline.
      socket.emit('message:delivered-all', <String, dynamic>{});
    });
    socket.onDisconnect((reason) {
      _connectionController.add(false);
      // The client library does not reconnect after a server-side disconnect.
      if (reason == 'io server disconnect') _scheduleReconnect();
    });
    socket.onConnectError((_) {
      _connectionController.add(false);
      // A rejected handshake (e.g. expired token) also stops the library's own
      // reconnection; try again with a freshly obtained token.
      if (!socket.active) _scheduleReconnect();
    });

    socket.on('session:revoked', (_) {
      _stopped = true;
      _retryTimer?.cancel();
      onRevoked?.call();
    });
    socket.on('notification:new', (data) {
      if (data is! Map) return;
      final alert = Map<String, dynamic>.from(data);
      alerts.show(alert);
      if (!_notificationController.isClosed) _notificationController.add(alert);
    });
    void forward(String event, StreamController<Map<String, dynamic>> sink) {
      socket.on(event, (data) {
        if (data is Map && !sink.isClosed) sink.add(Map<String, dynamic>.from(data));
      });
    }

    forward('message:new', _newMessageController);
    forward('message:delivered', _deliveredController);
    forward('message:read', _readController);
    forward('conversation:read-sync', _readSyncController);
    forward('message:deleted', _deletedController);
    forward('typing:update', _typingController);
    forward('presence:update', _presenceController);
    forward('peer:key-changed', _keyChangedController);

    for (final callEvent in callEvents) {
      socket.on(callEvent, (data) {
        if (data is Map && !_rawEventController.isClosed) {
          _rawEventController.add((event: callEvent, data: Map<String, dynamic>.from(data)));
        }
      });
    }
  }

  void _scheduleReconnect() {
    if (_stopped || (_retryTimer?.isActive ?? false)) return;
    final seconds = math.min(30, 1 << math.min(_attempt, 5));
    _attempt++;
    _retryTimer = Timer(Duration(seconds: seconds), () {
      final socket = _socket;
      if (_stopped || socket == null || socket.connected) return;
      socket.connect();
    });
  }

  /// Called when the app returns to the foreground: reconnect right away
  /// instead of waiting for the backoff timer.
  void resume() {
    if (_stopped) return;
    final socket = _socket;
    if (socket == null) {
      connect();
    } else if (!socket.connected) {
      _retryTimer?.cancel();
      _attempt = 0;
      socket.connect();
    }
  }

  void disconnect() {
    _stopped = true;
    _retryTimer?.cancel();
    _socket?.dispose();
    _socket = null;
    if (!_connectionController.isClosed) _connectionController.add(false);
  }

  Future<Map<String, dynamic>?> emitWithAck(
    String event,
    Map<String, dynamic> payload, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final socket = _socket;
    if (socket == null || !socket.connected) {
      return null;
    }
    final completer = Completer<Map<String, dynamic>?>();
    socket.emitWithAck(event, payload, ack: (dynamic response) {
      if (completer.isCompleted) return;
      completer.complete(response is Map ? Map<String, dynamic>.from(response) : null);
    });
    return completer.future.timeout(timeout, onTimeout: () => null);
  }

  void emit(String event, Map<String, dynamic> payload) {
    final socket = _socket;
    if (socket != null && socket.connected) socket.emit(event, payload);
  }

  void dispose() {
    disconnect();
    for (final c in [
      _newMessageController,
      _deliveredController,
      _readController,
      _readSyncController,
      _deletedController,
      _typingController,
      _presenceController,
      _keyChangedController,
      _notificationController,
    ]) {
      c.close();
    }
    _connectionController.close();
    _connectedController.close();
    _rawEventController.close();
  }
}

final socketServiceProvider = Provider<SocketService>((ref) {
  final api = ref.watch(apiClientProvider);
  final service = SocketService(
    ref.watch(secureTokenStorageProvider),
    tokenProvider: api.freshAccessToken,
  );
  ref.onDispose(service.dispose);
  return service;
});

/// Live connection state for "Connecting…" banners.
final socketConnectedProvider = StreamProvider<bool>((ref) async* {
  final socket = ref.watch(socketServiceProvider);
  yield socket.isConnected;
  yield* socket.onConnectionChanged;
});
