import 'dart:async';

import 'package:acpd/acpd.dart';

/// Private in-package transport pair used by the acpd test suite.
///
/// The published `acpd_test` package provides the consumer-facing equivalent.
/// Keeping this helper private avoids a circular first-release dependency
/// between `acpd` and `acpd_test`.
final class MemoryTransportPair {
  MemoryTransportPair() {
    left = _MemoryTransport('left', _rightToLeft.sink, _leftToRight.stream);
    right = _MemoryTransport('right', _leftToRight.sink, _rightToLeft.stream);
  }

  late final Transport left;
  late final Transport right;

  final _leftToRight = StreamController<TransportFrame>.broadcast();
  final _rightToLeft = StreamController<TransportFrame>.broadcast();

  Future<void> close() async {
    await left.close();
    await right.close();
  }
}

final class _MemoryTransport implements Transport {
  _MemoryTransport(this.name, this._sink, this._source);

  final String name;
  final StreamSink<TransportFrame> _sink;
  final Stream<TransportFrame> _source;
  final _incoming = StreamController<TransportFrame>.broadcast();

  StreamSubscription<TransportFrame>? _subscription;
  bool _closed = false;

  @override
  Stream<TransportFrame> get incoming {
    _subscription ??= _source.listen(
      _incoming.add,
      onError: _incoming.addError,
      onDone: _incoming.close,
    );
    return _incoming.stream;
  }

  @override
  void send(TransportFrame frame) {
    if (_closed) throw StateError('Transport "$name" is closed.');
    _sink.add(frame);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _subscription?.cancel();
    await _incoming.close();
  }
}

/// Private mock peer used by agent-facing tests.
final class MockAgent {
  MockAgent() : pair = MemoryTransportPair() {
    connection = Connection(pair.right);
    connection.onAnyNotification((_, __) {});
  }

  final MemoryTransportPair pair;
  late final Connection connection;

  Transport get clientTransport => pair.left;

  Future<void> close() async {
    await connection.close();
    await pair.close();
  }
}

/// Private mock peer used by client-facing tests.
final class MockClient {
  MockClient() : pair = MemoryTransportPair() {
    connection = Connection(pair.left);
  }

  final MemoryTransportPair pair;
  late final Connection connection;

  Transport get agentTransport => pair.right;

  Future<void> close() async {
    await connection.close();
    await pair.close();
  }
}
