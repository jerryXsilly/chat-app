import 'dart:io' as io;
import 'dart:typed_data';
import 'package:web_socket/io_web_socket.dart' show IOWebSocket;
import 'package:web_socket/web_socket.dart' as ws;

/// WebSocket connector for socket_io_client (same handshake as its default
/// `dart:io` connector) whose sockets tolerate being closed twice.
///
/// socket_io_client closes its WebSocket without handling the returned future.
/// When the server has already dropped the connection — for example right after
/// a session is revoked — that future fails with [ws.WebSocketConnectionClosed]
/// and would surface as an uncaught asynchronous error.
Future<ws.WebSocket> quietCloseWebSocketConnector(
  Uri uri, {
  Iterable<String>? protocols,
  Map<String, String>? headers,
}) async {
  // Closed through the wrapper by socket_io_client's transport.
  // ignore: close_sinks
  final io.WebSocket socket;
  try {
    socket = await io.WebSocket.connect(uri.toString(), protocols: protocols, headers: headers);
  } on io.WebSocketException catch (e) {
    throw ws.WebSocketException(e.message);
  }
  return QuietCloseWebSocket(IOWebSocket.fromWebSocket(socket));
}

/// Delegates everything to [inner]; closing an already closed socket is a no-op.
class QuietCloseWebSocket implements ws.WebSocket {
  QuietCloseWebSocket(this.inner);

  final ws.WebSocket inner;

  @override
  void sendText(String s) => inner.sendText(s);

  @override
  void sendBytes(Uint8List b) => inner.sendBytes(b);

  @override
  Future<void> close([int? code, String? reason]) async {
    try {
      await inner.close(code, reason);
    } on ws.WebSocketConnectionClosed {
      // The other side closed first; nothing left to release.
    }
  }

  @override
  Stream<ws.WebSocketEvent> get events => inner.events;

  @override
  String get protocol => inner.protocol;
}
