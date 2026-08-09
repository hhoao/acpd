import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:acpd/acpd.dart';

import 'protocol.dart';
import 'sse_decoder.dart';

const _maximumFiniteResponseBytes = defaultMaximumBodyBytes;

/// ACP client transport over HTTP POST requests and scoped SSE streams.
///
/// The first outgoing message must be `initialize`. A successful initialize
/// response establishes the connection ID and a connection-level SSE stream.
/// Session-scoped streams are opened before session traffic is sent.
final class HttpSseClientTransport implements Transport {
  HttpSseClientTransport({
    required this.endpoint,
    Map<String, String> headers = const {},
    this.requestTimeout = const Duration(seconds: 30),
    HttpClient? httpClient,
  })  : headers = Map<String, String>.unmodifiable(headers),
        _ownsClient = httpClient == null,
        _client = httpClient ?? HttpClient() {
    if (endpoint.scheme != 'http' && endpoint.scheme != 'https') {
      throw ArgumentError.value(endpoint, 'endpoint');
    }
    if (requestTimeout <= Duration.zero) {
      throw ArgumentError.value(requestTimeout, 'requestTimeout');
    }
    if (_ownsClient) _client.connectionTimeout = requestTimeout;
  }

  /// Exact ACP HTTP endpoint.
  final Uri endpoint;

  /// Headers applied to every request before transport-owned headers.
  final Map<String, String> headers;

  /// Timeout for connection setup and finite HTTP responses.
  final Duration requestTimeout;

  final HttpClient _client;
  final bool _ownsClient;
  final StreamController<TransportFrame> _incoming =
      StreamController<TransportFrame>();
  final Queue<TransportFrame> _ordered = Queue<TransportFrame>();
  final Queue<TransportFrame> _responses = Queue<TransportFrame>();
  final Map<Object?, Queue<String>> _pendingMethods =
      <Object?, Queue<String>>{};
  final Map<String, Future<void>> _openingSse = <String, Future<void>>{};
  final Map<String, StreamSubscription<String>> _sseSubscriptions =
      <String, StreamSubscription<String>>{};

  String? _connectionId;
  bool _drainingOrdered = false;
  bool _drainingResponses = false;
  bool _closed = false;
  Future<void>? _closeFuture;
  Future<void> _incomingPipeline = Future<void>.value();

  @override
  Stream<TransportFrame> get incoming => _incoming.stream;

  @override
  void send(TransportFrame frame) {
    if (_closed) throw StateError('HTTP ACP transport is closed.');
    if (_connectionId != null && isResponseOnlyFrame(frame)) {
      _responses.add(frame);
      _scheduleResponseDrain();
      return;
    }
    _ordered.add(frame);
    _scheduleOrderedDrain();
  }

  void _scheduleOrderedDrain() {
    if (_drainingOrdered || _closed) return;
    _drainingOrdered = true;
    unawaited(_drainOrdered());
  }

  Future<void> _drainOrdered() async {
    try {
      while (_ordered.isNotEmpty && !_closed) {
        final frame = _ordered.removeFirst();
        if (_connectionId == null) {
          final initializeId = initializeRequestId(frame);
          if (initializeId == null) {
            throw StateError(
              'The first ACP HTTP call must be an initialize request with '
              'an id.',
            );
          }
          await _initialize(frame, initializeId);
        } else {
          await _sendEstablished(frame);
        }
      }
    } on Object catch (error, stackTrace) {
      _fail(error, stackTrace);
    } finally {
      _drainingOrdered = false;
      if (_ordered.isNotEmpty && !_closed) _scheduleOrderedDrain();
    }
  }

  void _scheduleResponseDrain() {
    if (_drainingResponses || _closed) return;
    _drainingResponses = true;
    unawaited(_drainResponses());
  }

  Future<void> _drainResponses() async {
    try {
      while (_responses.isNotEmpty && !_closed) {
        await _sendEstablished(_responses.removeFirst());
      }
    } on Object catch (error, stackTrace) {
      _fail(error, stackTrace);
    } finally {
      _drainingResponses = false;
      if (_responses.isNotEmpty && !_closed) _scheduleResponseDrain();
    }
  }

  Future<void> _initialize(
    TransportFrame requestFrame,
    RequestId requestId,
  ) async {
    final response = await _post(
      requestFrame,
      initialize: true,
    );
    final body = await _readFiniteBody(response);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException(
        'ACP initialize failed with HTTP ${response.statusCode}: $body',
        uri: endpoint,
      );
    }
    final frame = decodeFrame(body);
    if (!frameContainsResponse(frame, requestId)) {
      throw const FormatException(
        'ACP initialize must return the matching JSON-RPC response.',
      );
    }
    if (!responseSucceeded(frame, requestId)) {
      _incoming.add(frame);
      await close();
      return;
    }
    final connectionId = response.headers.value(connectionIdHeader);
    if (connectionId == null || connectionId.trim().isEmpty) {
      throw const FormatException(
        'ACP initialize response is missing Acp-Connection-Id.',
      );
    }
    _connectionId = connectionId;
    await _openSse(null);
    _incoming.add(frame);
    _scheduleResponseDrain();
  }

  Future<void> _sendEstablished(TransportFrame frame) async {
    final plan = _planFrame(frame);
    for (final sessionId in plan.sessionIds) {
      await _openSse(sessionId);
    }
    for (final request in plan.requests) {
      _pendingMethods
          .putIfAbsent(request.id, Queue<String>.new)
          .add(request.method);
    }
    try {
      final response = await _post(frame, sessionId: plan.headerSessionId);
      await response.drain<void>().timeout(requestTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'ACP POST failed with HTTP ${response.statusCode}.',
          uri: endpoint,
        );
      }
    } on Object {
      for (final request in plan.requests) {
        _removePendingMethod(request.id, request.method);
      }
      rethrow;
    }
  }

  Future<HttpClientResponse> _post(
    TransportFrame frame, {
    bool initialize = false,
    String? sessionId,
  }) async {
    final request = await _client.postUrl(endpoint).timeout(requestTimeout);
    _applyHeaders(request);
    request.headers
      ..contentType = ContentType.json
      ..set(HttpHeaders.acceptHeader, ContentType.json.mimeType);
    if (!initialize) {
      request.headers.set(connectionIdHeader, _connectionId!);
      if (sessionId != null) request.headers.set(sessionIdHeader, sessionId);
    }
    request.write(frame.toWire());
    return request.close().timeout(requestTimeout);
  }

  Future<void> _openSse(String? sessionId) {
    final key = sessionId ?? '';
    final existing = _openingSse[key];
    if (existing != null) return existing;
    final future = _startSse(key, sessionId);
    _openingSse[key] = future;
    return future;
  }

  Future<void> _startSse(String key, String? sessionId) async {
    final request = await _client.getUrl(endpoint).timeout(requestTimeout);
    _applyHeaders(request);
    request.headers
      ..set(HttpHeaders.acceptHeader, 'text/event-stream')
      ..set(connectionIdHeader, _connectionId!);
    if (sessionId != null) request.headers.set(sessionIdHeader, sessionId);
    final response = await request.close().timeout(requestTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.drain<void>();
      throw HttpException(
        'ACP SSE connection failed with HTTP ${response.statusCode}.',
        uri: endpoint,
      );
    }
    final contentType = response.headers.contentType;
    if (contentType?.mimeType != 'text/event-stream') {
      await response.drain<void>();
      throw FormatException(
        'ACP SSE response must use text/event-stream, got '
        '${contentType?.mimeType ?? 'no content type'}.',
      );
    }
    final decoder = SseDecoder();
    _sseSubscriptions[key] = response.transform(utf8.decoder).listen(
      (chunk) => _onSseChunk(decoder, chunk),
      onError: _fail,
      onDone: () {
        for (final data in decoder.close()) {
          _enqueueIncoming(data);
        }
        if (!_closed) {
          _fail(
            StateError(
              sessionId == null
                  ? 'ACP connection SSE stream ended.'
                  : 'ACP session SSE stream ended for $sessionId.',
            ),
          );
        }
      },
      cancelOnError: true,
    );
  }

  void _onSseChunk(SseDecoder decoder, String chunk) {
    for (final data in decoder.add(chunk)) {
      _enqueueIncoming(data);
    }
  }

  void _enqueueIncoming(String data) {
    _incomingPipeline = _incomingPipeline.then((_) async {
      if (_closed) return;
      final frame = decodeSseFrame(data);
      for (final message in frame.messages) {
        if (message is RpcResponse) {
          final method = _takePendingMethod(message.id);
          if (!message.isError && opensSession(method)) {
            final result = message.result;
            final sessionId = result is Map ? result['sessionId'] : null;
            if (sessionId is! String || sessionId.isEmpty) {
              throw const FormatException(
                'ACP session-opening response is missing sessionId.',
              );
            }
            await _openSse(sessionId);
          }
        }
      }
      _incoming.add(frame);
    }).catchError((Object error, StackTrace stackTrace) {
      _fail(error, stackTrace);
    });
  }

  void _applyHeaders(HttpClientRequest request) {
    for (final entry in headers.entries) {
      request.headers.set(entry.key, entry.value);
    }
  }

  String? _takePendingMethod(Object? id) {
    final methods = _pendingMethods[id];
    if (methods == null || methods.isEmpty) return null;
    final method = methods.removeFirst();
    if (methods.isEmpty) _pendingMethods.remove(id);
    return method;
  }

  void _removePendingMethod(Object? id, String method) {
    final methods = _pendingMethods[id];
    if (methods == null) return;
    methods.remove(method);
    if (methods.isEmpty) _pendingMethods.remove(id);
  }

  void _fail(Object error, [StackTrace? stackTrace]) {
    if (_closed) return;
    _incoming.addError(error, stackTrace ?? StackTrace.current);
    unawaited(close());
  }

  @override
  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    if (_closed) return;
    _closed = true;
    final connectionId = _connectionId;
    _connectionId = null;
    if (connectionId != null) {
      try {
        final request =
            await _client.deleteUrl(endpoint).timeout(requestTimeout);
        _applyHeaders(request);
        request.headers.set(connectionIdHeader, connectionId);
        final response = await request.close().timeout(requestTimeout);
        await response.drain<void>().timeout(requestTimeout);
      } on Object {
        // Teardown is best-effort; the connection is already closing locally.
      }
    }
    for (final subscription in _sseSubscriptions.values) {
      await subscription.cancel();
    }
    _sseSubscriptions.clear();
    _openingSse.clear();
    _ordered.clear();
    _responses.clear();
    _pendingMethods.clear();
    if (_ownsClient) _client.close(force: true);
    if (!_incoming.isClosed) await _incoming.close();
  }
}

final class _FramePlan {
  const _FramePlan({
    required this.requests,
    required this.sessionIds,
  });

  final List<RpcRequest> requests;
  final Set<String> sessionIds;

  String? get headerSessionId =>
      sessionIds.length == 1 ? sessionIds.single : null;
}

_FramePlan _planFrame(TransportFrame frame) {
  final requests = <RpcRequest>[];
  final sessionIds = <String>{};
  for (final message in frame.messages) {
    final method = methodForMessage(message);
    final sessionId = sessionIdForMessage(message);
    if (method != null &&
        methodRequiresSession(method) &&
        (sessionId == null || sessionId.isEmpty)) {
      throw FormatException(
        'ACP method "$method" requires params.sessionId.',
      );
    }
    if (sessionId != null && sessionId.isNotEmpty) {
      sessionIds.add(sessionId);
    }
    if (message is RpcRequest) requests.add(message);
  }
  return _FramePlan(requests: requests, sessionIds: sessionIds);
}

Future<String> _readFiniteBody(HttpClientResponse response) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response) {
    if (bytes.length + chunk.length > _maximumFiniteResponseBytes) {
      throw const FormatException('ACP HTTP response exceeds 16 MiB.');
    }
    bytes.add(chunk);
  }
  return utf8.decode(bytes.takeBytes());
}
