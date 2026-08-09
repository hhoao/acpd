import 'dart:async';
import 'dart:io';

import 'package:acpd/acpd.dart';

/// ACP client transport over a WebSocket text connection.
final class WebSocketClientTransport implements Transport {
  WebSocketClientTransport._(this._socket) {
    _subscription = _socket.listen(
      _onData,
      onError: _fail,
      onDone: _onDone,
      cancelOnError: true,
    );
  }

  final WebSocket _socket;
  final StreamController<TransportFrame> _incoming =
      StreamController<TransportFrame>();
  late final StreamSubscription<dynamic> _subscription;
  bool _closed = false;

  /// Opens a WebSocket connection to [endpoint].
  static Future<WebSocketClientTransport> connect(
    Uri endpoint, {
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (endpoint.scheme != 'ws' && endpoint.scheme != 'wss') {
      throw ArgumentError.value(endpoint, 'endpoint');
    }
    final socket = await WebSocket.connect(
      endpoint.toString(),
      headers: headers,
    ).timeout(timeout);
    return WebSocketClientTransport._(socket);
  }

  @override
  Stream<TransportFrame> get incoming => _incoming.stream;

  @override
  void send(TransportFrame frame) {
    if (_closed) throw StateError('WebSocket ACP transport is closed.');
    _socket.add(frame.toWire());
  }

  void _onData(Object? data) {
    if (_closed) return;
    if (data is! String) {
      _fail(
        const FormatException('ACP WebSocket messages must use text frames.'),
      );
      return;
    }
    try {
      _incoming.add(decodeFrame(data));
    } on Object catch (error, stackTrace) {
      _fail(error, stackTrace);
    }
  }

  void _onDone() {
    if (_closed) return;
    _fail(
      StateError(
        'ACP WebSocket closed by the peer (${_socket.closeCode ?? 'no code'}: '
        '${_socket.closeReason ?? 'no reason'}).',
      ),
    );
  }

  void _fail(Object error, [StackTrace? stackTrace]) {
    if (_closed) return;
    _incoming.addError(error, stackTrace ?? StackTrace.current);
    unawaited(close());
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _subscription.cancel();
    await _socket.close(WebSocketStatus.normalClosure);
    await _incoming.close();
  }
}
