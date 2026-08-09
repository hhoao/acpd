import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:acpd/acpd.dart';

import 'protocol.dart';
import 'server_options.dart';

final class ServerConnectionRegistry {
  ServerConnectionRegistry({
    required AcpAgentFactory agentFactory,
    required this.maximumQueuedBytes,
  }) : _agentFactory = agentFactory;

  final AcpAgentFactory _agentFactory;
  final int maximumQueuedBytes;
  final Map<String, ServerConnection> _connections =
      <String, ServerConnection>{};

  ServerConnection create(String id) {
    if (_connections.containsKey(id)) {
      throw StateError('ACP connection id already exists.');
    }
    final connection = ServerConnection._create(
      id: id,
      agentFactory: _agentFactory,
      maximumQueuedBytes: maximumQueuedBytes,
      onClosed: () => _connections.remove(id),
    );
    _connections[id] = connection;
    return connection;
  }

  ServerConnection? operator [](String id) => _connections[id];

  Future<void> remove(String id) async {
    final connection = _connections.remove(id);
    await connection?.close();
  }

  Future<void> close() async {
    final connections = _connections.values.toList();
    _connections.clear();
    await Future.wait(connections.map((connection) => connection.close()));
  }
}

final class ServerConnection {
  ServerConnection._({
    required this.id,
    required _ServerAgentTransport transport,
    required AgentConnection agent,
    required int maximumQueuedBytes,
    required void Function() onClosed,
  })  : _transport = transport,
        _agent = agent,
        _maximumQueuedBytes = maximumQueuedBytes,
        _onClosed = onClosed;

  static ServerConnection _create({
    required String id,
    required AcpAgentFactory agentFactory,
    required int maximumQueuedBytes,
    required void Function() onClosed,
  }) {
    late ServerConnection result;
    final transport = _ServerAgentTransport(
      (frame) => result._routeOutbound(frame),
    );
    final agent = agentFactory().connect(transport);
    result = ServerConnection._(
      id: id,
      transport: transport,
      agent: agent,
      maximumQueuedBytes: maximumQueuedBytes,
      onClosed: onClosed,
    );
    unawaited(agent.closed.then((_) => result._finish(closeAgent: false)));
    return result;
  }

  final String id;
  final _ServerAgentTransport _transport;
  final AgentConnection _agent;
  final int _maximumQueuedBytes;
  final void Function() _onClosed;
  final Map<String, _OutboundScope> _scopes = <String, _OutboundScope>{};
  _OutboundScope? _allScope;
  final Map<Object?, Queue<String?>> _pendingRoutes =
      <Object?, Queue<String?>>{};

  Completer<TransportFrame>? _initializeResponse;
  RequestId? _initializeId;
  bool _initialized = false;
  bool _closed = false;
  Future<void>? _closeFuture;

  bool get isClosed => _closed;

  bool get isInitialized => _initialized;

  Future<TransportFrame> initialize(
    TransportFrame frame,
    RequestId initializeId,
  ) {
    if (_closed) throw StateError('ACP connection is closed.');
    if (_initializeResponse != null || _initialized) {
      throw StateError('ACP connection is already initialized.');
    }
    final completer = Completer<TransportFrame>();
    _initializeResponse = completer;
    _initializeId = initializeId;
    push(frame);
    return completer.future;
  }

  void markInitialized() {
    if (_closed) throw StateError('ACP connection is closed.');
    _initialized = true;
    _initializeId = null;
    _initializeResponse = null;
  }

  void push(TransportFrame frame, {String? sessionId}) {
    if (_closed) throw StateError('ACP connection is closed.');
    final routed =
        sessionId == null ? frame : applySessionHeader(frame, sessionId);
    _recordInboundRoutes(routed, sessionId);
    _transport.add(routed);
  }

  Stream<TransportFrame>? subscribe(String? sessionId) {
    if (_closed || !_initialized) return null;
    return _scope(sessionId).subscribe();
  }

  Stream<TransportFrame>? subscribeAll() {
    if (_closed) return null;
    final scope = _allScope ??= _OutboundScope(_maximumQueuedBytes);
    return scope.subscribe();
  }

  Future<void> close() => _closeFuture ??= _finish(closeAgent: true);

  Future<void> _finish({required bool closeAgent}) async {
    if (_closed) return;
    _closed = true;
    _onClosed();
    final pendingInitialize = _initializeResponse;
    _initializeResponse = null;
    if (pendingInitialize != null && !pendingInitialize.isCompleted) {
      pendingInitialize.completeError(
        StateError('ACP agent closed during initialize.'),
      );
    }
    for (final scope in _scopes.values) {
      await scope.close();
    }
    _scopes.clear();
    await _allScope?.close();
    _allScope = null;
    _pendingRoutes.clear();
    if (closeAgent) {
      await _agent.close();
    } else {
      await _transport.close();
    }
  }

  void _recordInboundRoutes(TransportFrame frame, String? headerSessionId) {
    for (final message in frame.messages) {
      if (message case RpcRequest(:final id)) {
        final route = sessionIdForMessage(message) ?? headerSessionId;
        _pendingRoutes.putIfAbsent(id, Queue<String?>.new).add(route);
      }
    }
  }

  void _routeOutbound(TransportFrame frame) {
    if (_closed) throw StateError('ACP connection is closed.');
    final initializeId = _initializeId;
    final initializeResponse = _initializeResponse;
    if (initializeId != null &&
        initializeResponse != null &&
        frameContainsResponse(frame, initializeId)) {
      _consumeResponseRoutes(frame);
      if (!initializeResponse.isCompleted) initializeResponse.complete(frame);
      return;
    }

    final allScope = _allScope;
    if (allScope != null && allScope.hasSubscriber) {
      if (!allScope.push(frame)) {
        unawaited(close());
        throw StateError(
          'ACP outbound queue exceeded $_maximumQueuedBytes bytes.',
        );
      }
      _consumeResponseRoutes(frame);
      return;
    }

    final routes = <String?>[];
    for (final message in frame.messages) {
      switch (message) {
        case RpcResponse(:final id):
          routes.add(_takePendingRoute(id));
        case RpcRequest() || RpcNotification():
          routes.add(sessionIdForMessage(message));
      }
    }
    final distinct = routes.toSet();
    final route = distinct.length == 1 ? distinct.single : null;
    final scope = _scope(route);
    if (!scope.push(frame)) {
      unawaited(close());
      throw StateError(
        'ACP outbound queue exceeded $_maximumQueuedBytes bytes.',
      );
    }
  }

  void _consumeResponseRoutes(TransportFrame frame) {
    for (final response in frame.messages.whereType<RpcResponse>()) {
      _takePendingRoute(response.id);
    }
  }

  String? _takePendingRoute(Object? id) {
    final routes = _pendingRoutes[id];
    if (routes == null || routes.isEmpty) return null;
    final route = routes.removeFirst();
    if (routes.isEmpty) _pendingRoutes.remove(id);
    return route;
  }

  _OutboundScope _scope(String? sessionId) => _scopes.putIfAbsent(
        sessionId ?? '',
        () => _OutboundScope(_maximumQueuedBytes),
      );
}

final class _ServerAgentTransport implements Transport {
  _ServerAgentTransport(this._onOutbound);

  final void Function(TransportFrame frame) _onOutbound;
  final StreamController<TransportFrame> _incoming =
      StreamController<TransportFrame>();
  bool _closed = false;

  @override
  Stream<TransportFrame> get incoming => _incoming.stream;

  void add(TransportFrame frame) {
    if (_closed) throw StateError('ACP server transport is closed.');
    _incoming.add(frame);
  }

  @override
  void send(TransportFrame frame) {
    if (_closed) throw StateError('ACP server transport is closed.');
    _onOutbound(frame);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _incoming.close();
  }
}

final class _OutboundScope {
  _OutboundScope(this.maximumQueuedBytes);

  final int maximumQueuedBytes;
  final Queue<(TransportFrame, int)> _queue = Queue<(TransportFrame, int)>();
  StreamController<TransportFrame>? _subscriber;
  int _queuedBytes = 0;
  bool _closed = false;

  bool get hasSubscriber => _subscriber != null;

  Stream<TransportFrame>? subscribe() {
    if (_closed || _subscriber != null) return null;
    late StreamController<TransportFrame> controller;
    controller = StreamController<TransportFrame>(
      onCancel: () {
        if (identical(_subscriber, controller)) _subscriber = null;
      },
    );
    _subscriber = controller;
    while (_queue.isNotEmpty) {
      final queued = _queue.removeFirst();
      _queuedBytes -= queued.$2;
      controller.add(queued.$1);
    }
    return controller.stream;
  }

  bool push(TransportFrame frame) {
    if (_closed) return false;
    final subscriber = _subscriber;
    if (subscriber != null) {
      subscriber.add(frame);
      return true;
    }
    final bytes = utf8.encode(frame.toWire()).length;
    if (_queuedBytes + bytes > maximumQueuedBytes) return false;
    _queue.add((frame, bytes));
    _queuedBytes += bytes;
    return true;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _queue.clear();
    _queuedBytes = 0;
    final subscriber = _subscriber;
    _subscriber = null;
    await subscriber?.close();
  }
}
