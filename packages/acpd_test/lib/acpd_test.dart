/// Test utilities for acpd — in-memory transport pair and mock roles.
///
/// [MemoryTransportPair] creates two [Transport]s wired back-to-back: messages
/// sent on one side arrive as incoming frames on the other. This is the
/// backbone of unit and integration tests that exercise the JSON-RPC engine
/// and role layer without spawning real processes.
library;

import 'dart:async';
import 'dart:convert';
import 'package:acpd/acpd.dart';

/// A pair of in-memory transports wired back-to-back.
///
/// Messages [send] on [left] arrive on [right].incoming, and vice-versa.
class MemoryTransportPair {
  MemoryTransportPair() {
    left = _MemoryTransport('left', _rightToleft.sink, _leftToRight.stream);
    right = _MemoryTransport('right', _leftToRight.sink, _rightToleft.stream);
  }

  /// The "client" side transport.
  late final Transport left;

  /// The "agent" side transport.
  late final Transport right;

  final _leftToRight = StreamController<TransportFrame>.broadcast();
  final _rightToleft = StreamController<TransportFrame>.broadcast();

  /// Closes both sides.
  Future<void> close() async {
    await left.close();
    await right.close();
  }
}

class _MemoryTransport implements Transport {
  _MemoryTransport(this.name, this._sink, this._source);

  final String name;
  final StreamSink<TransportFrame> _sink;
  final Stream<TransportFrame> _source;
  final _controller = StreamController<TransportFrame>.broadcast();
  StreamSubscription<TransportFrame>? _sub;
  bool _closed = false;

  @override
  Stream<TransportFrame> get incoming {
    _sub ??= _source.listen(
      _controller.add,
      onError: _controller.addError,
      onDone: _controller.close,
    );
    return _controller.stream;
  }

  @override
  void send(TransportFrame frame) {
    if (_closed) {
      throw StateError('Transport "$name" is closed');
    }
    _sink.add(frame);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _sub?.cancel();
    await _controller.close();
  }
}

/// A two-sided in-memory channel carrying newline-delimited JSON.
///
/// Useful for testing codecs that frame messages as lines.
class MemoryLineTransportPair {
  MemoryLineTransportPair() {
    final ab = StreamController<List<int>>.broadcast();
    final ba = StreamController<List<int>>.broadcast();
    a = _LineTransport('a', ab.sink, ba.stream);
    b = _LineTransport('b', ba.sink, ab.stream);
  }

  late final Transport a;
  late final Transport b;

  Future<void> close() async {
    await a.close();
    await b.close();
  }
}

class _LineTransport implements Transport {
  _LineTransport(this.name, this._sink, this._source);

  final String name;
  final StreamSink<List<int>> _sink;
  final Stream<List<int>> _source;
  final _incoming = StreamController<TransportFrame>.broadcast();
  StreamSubscription<List<int>>? _sub;
  final _buffer = StringBuffer();
  bool _closed = false;

  @override
  Stream<TransportFrame> get incoming {
    _sub ??= _source.listen(_onData,
        onError: _incoming.addError, onDone: _incoming.close);
    return _incoming.stream;
  }

  void _onData(List<int> data) {
    _buffer.write(utf8.decode(data));
    var content = _buffer.toString();
    while (true) {
      final idx = content.indexOf('\n');
      if (idx < 0) break;
      final line = content.substring(0, idx);
      content = content.substring(idx + 1);
      if (line.isEmpty) continue;
      try {
        _incoming.add(decodeFrame(line));
      } catch (e) {
        _incoming.addError(e);
      }
    }
    _buffer
      ..clear()
      ..write(content);
  }

  @override
  void send(TransportFrame frame) {
    if (_closed) throw StateError('Transport "$name" is closed');
    _sink.add(utf8.encode(frame.toLine()));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _sub?.cancel();
    await _incoming.close();
  }
}

/// A programmable mock agent for client-side tests.
///
/// Records every request the client sends and replies with a queued response
/// (or a default empty object). Wire a [MockAgent] to the client's
/// [MemoryTransportPair.right] via [MockAgent.connection].
class MockAgent {
  MockAgent() : pair = MemoryTransportPair() {
    connection = Connection(pair.right);
    connection.onAnyNotification((_, __) {});
  }

  final MemoryTransportPair pair;

  /// The agent-side connection. Register request handlers on this.
  late final Connection connection;

  /// The transport a client should connect to.
  Transport get clientTransport => pair.left;

  /// Closes both sides.
  Future<void> close() async {
    await connection.close();
    await pair.close();
  }
}

/// A programmable mock client for agent-side tests.
///
/// The mirror of [MockAgent]: the agent connects to [MockClient.agentTransport]
/// and calls client methods; the test registers handlers on
/// [MockClient.connection].
class MockClient {
  MockClient() : pair = MemoryTransportPair() {
    connection = Connection(pair.left);
  }

  final MemoryTransportPair pair;

  /// The client-side connection. Register handlers on this.
  late final Connection connection;

  /// The transport an agent should connect to.
  Transport get agentTransport => pair.right;

  /// Closes both sides.
  Future<void> close() async {
    await connection.close();
    await pair.close();
  }
}
