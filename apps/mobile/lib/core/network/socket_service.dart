import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../config/app_config.dart';
import '../storage/secure_token_storage.dart';

class SocketService {
  SocketService(this._storage);

  final SecureTokenStorage _storage;
  io.Socket? _socket;

  final _newMessageController = StreamController<Map<String, dynamic>>.broadcast();
  final _deliveredController = StreamController<Map<String, dynamic>>.broadcast();
  final _readController = StreamController<Map<String, dynamic>>.broadcast();
  final _deletedController = StreamController<Map<String, dynamic>>.broadcast();
  final _typingController = StreamController<Map<String, dynamic>>.broadcast();
  final _presenceController = StreamController<Map<String, dynamic>>.broadcast();
  final _rawEventController = StreamController<({String event, Map<String, dynamic> data})>.broadcast();

  Stream<Map<String, dynamic>> get onNewMessage => _newMessageController.stream;
  Stream<Map<String, dynamic>> get onDelivered => _deliveredController.stream;
  Stream<Map<String, dynamic>> get onRead => _readController.stream;
  Stream<Map<String, dynamic>> get onDeleted => _deletedController.stream;
  Stream<Map<String, dynamic>> get onTyping => _typingController.stream;
  Stream<Map<String, dynamic>> get onPresence => _presenceController.stream;
  Stream<({String event, Map<String, dynamic> data})> get onRawEvent =>
      _rawEventController.stream;

  bool get isConnected => _socket?.connected ?? false;

  String get _socketUrl {
    final uri = Uri.parse(AppConfig.apiBaseUrl);
    return '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}/realtime';
  }

  Future<void> connect() async {
    final token = await _storage.getAccessToken();
    if (token == null || token.isEmpty) return;

    if (_socket != null && _socket!.connected) return;

    _socket?.dispose();
    _socket = io.io(
      _socketUrl,
      io.OptionBuilder()
          .setTransports(['websocket'])
          .setAuth({'token': token})
          .enableReconnection()
          .build(),
    );

    _socket!.on('message:new', (data) {
      if (data is Map) {
        _newMessageController.add(Map<String, dynamic>.from(data));
      }
    });
    _socket!.on('message:delivered', (data) {
      if (data is Map) {
        _deliveredController.add(Map<String, dynamic>.from(data));
      }
    });
    _socket!.on('message:read', (data) {
      if (data is Map) {
        _readController.add(Map<String, dynamic>.from(data));
      }
    });
    _socket!.on('message:deleted', (data) {
      if (data is Map) {
        _deletedController.add(Map<String, dynamic>.from(data));
      }
    });
    _socket!.on('typing:update', (data) {
      if (data is Map) {
        _typingController.add(Map<String, dynamic>.from(data));
      }
    });
    _socket!.on('presence:update', (data) {
      if (data is Map) {
        _presenceController.add(Map<String, dynamic>.from(data));
      }
    });

    for (final callEvent in [
      'call:incoming',
      'call:accepted',
      'call:rejected',
      'call:offer',
      'call:answer',
      'call:ice-candidate',
      'call:ended',
      'call:missed',
    ]) {
      _socket!.on(callEvent, (data) {
        if (data is Map) {
          _rawEventController.add((
            event: callEvent,
            data: Map<String, dynamic>.from(data),
          ));
        }
      });
    }
  }

  void disconnect() {
    _socket?.disconnect();
    _socket?.dispose();
    _socket = null;
  }

  Future<Map<String, dynamic>?> emitWithAck(
    String event,
    Map<String, dynamic> payload,
  ) async {
    final socket = _socket;
    if (socket == null || !socket.connected) {
      return null;
    }
    final completer = Completer<Map<String, dynamic>?>();
    socket.emitWithAck(event, payload, ack: (dynamic response) {
      if (response is Map) {
        completer.complete(Map<String, dynamic>.from(response));
      } else {
        completer.complete(null);
      }
    });
    return completer.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => null,
    );
  }

  void emit(String event, Map<String, dynamic> payload) {
    _socket?.emit(event, payload);
  }

  void dispose() {
    disconnect();
    _newMessageController.close();
    _deliveredController.close();
    _readController.close();
    _deletedController.close();
    _typingController.close();
    _presenceController.close();
    _rawEventController.close();
  }
}

final socketServiceProvider = Provider<SocketService>((ref) {
  final service = SocketService(ref.watch(secureTokenStorageProvider));
  ref.onDispose(service.dispose);
  return service;
});
