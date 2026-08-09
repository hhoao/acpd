import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:acpd/acpd.dart';

import 'protocol.dart';
import 'server_connection.dart';
import 'server_options.dart';

/// Authorizes one incoming HTTP or WebSocket upgrade request.
///
/// Return `true` to continue or `false` to return HTTP 401. The callback may
/// inspect bearer tokens, mTLS-derived headers, or another application-owned
/// identity source; acpd never reads a keychain or persists credentials.
typedef AcpHttpAuthorize = FutureOr<bool> Function(HttpRequest request);

/// Serves ACP over HTTP POST + SSE and WebSocket on one endpoint.
final class AcpHttpServer {
  AcpHttpServer(
    AcpAgentFactory agentFactory, {
    this.options = const ServerOptions(),
    this.authorize,
  }) : _registry = ServerConnectionRegistry(
          agentFactory: agentFactory,
          maximumQueuedBytes: options.maximumQueuedBytes,
        ) {
    options.validate();
  }

  /// Server behavior and resource limits.
  final ServerOptions options;

  /// Optional application-owned request authorization callback.
  final AcpHttpAuthorize? authorize;

  final ServerConnectionRegistry _registry;
  HttpServer? _server;
  StreamSubscription<HttpRequest>? _subscription;
  bool _closed = false;

  /// The bound HTTP server after [listen] or [serve].
  HttpServer get server {
    final value = _server;
    if (value == null) throw StateError('ACP HTTP server is not listening.');
    return value;
  }

  /// The current HTTP endpoint.
  Uri get endpoint => Uri(
        scheme: 'http',
        host: server.address.address,
        port: server.port,
        path: options.path,
      );

  /// Binds a new [HttpServer] and starts serving requests.
  Future<void> listen(
    Object address,
    int port, {
    int backlog = 0,
    bool v6Only = false,
  }) async {
    final bound = await HttpServer.bind(
      address,
      port,
      backlog: backlog,
      v6Only: v6Only,
    );
    serve(bound);
  }

  /// Serves an existing HTTP or HTTPS server created by the application.
  ///
  /// This supports `HttpServer.bindSecure` without coupling acpd to certificate
  /// loading or secret storage.
  void serve(HttpServer server) {
    if (_closed) throw StateError('ACP HTTP server is closed.');
    if (_server != null) {
      throw StateError('ACP HTTP server is already serving.');
    }
    _server = server;
    _subscription = server.listen(
      (request) => unawaited(_handle(request)),
      onError: (_) {},
      cancelOnError: false,
    );
  }

  /// Stops accepting requests and closes every active ACP connection.
  Future<void> close({bool force = false}) async {
    if (_closed) return;
    _closed = true;
    await _subscription?.cancel();
    await _registry.close();
    await _server?.close(force: force);
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      if (options.healthEndpoint &&
          request.uri.path == '/health' &&
          request.method == 'GET') {
        await _text(request.response, HttpStatus.ok, 'ok');
        return;
      }
      if (request.uri.path != options.path) {
        await _text(request.response, HttpStatus.notFound, 'Not found');
        return;
      }
      if (!await _prepareRequest(request)) return;
      if (request.method == 'OPTIONS') {
        request.response.statusCode = HttpStatus.noContent;
        await request.response.close();
        return;
      }
      switch (request.method) {
        case 'POST':
          await _handlePost(request);
        case 'GET':
          if (WebSocketTransformer.isUpgradeRequest(request)) {
            await _handleWebSocket(request);
          } else {
            await _handleSse(request);
          }
        case 'DELETE':
          await _handleDelete(request);
        default:
          request.response.headers
              .set(HttpHeaders.allowHeader, 'GET, POST, DELETE, OPTIONS');
          await _text(
            request.response,
            HttpStatus.methodNotAllowed,
            'Method not allowed',
          );
      }
    } on _BodyTooLarge {
      await _text(
        request.response,
        HttpStatus.requestEntityTooLarge,
        'ACP request body exceeds ${options.maximumBodyBytes} bytes.',
      );
    } on FormatException catch (error) {
      await _text(request.response, HttpStatus.badRequest, error.message);
    } on TimeoutException {
      await _text(request.response, HttpStatus.gatewayTimeout,
          'ACP request timed out.');
    } on StateError catch (error) {
      await _text(request.response, HttpStatus.conflict, error.message);
    } on Object {
      await _text(
        request.response,
        HttpStatus.internalServerError,
        'Internal server error',
      );
    }
  }

  Future<bool> _prepareRequest(HttpRequest request) async {
    final origin = request.headers.value('Origin');
    if (!options.cors.allows(origin)) {
      await _text(request.response, HttpStatus.forbidden, 'Origin not allowed');
      return false;
    }
    final responseOrigin = options.cors.responseOrigin(origin);
    if (responseOrigin != null) {
      request.response.headers
        ..set('Access-Control-Allow-Origin', responseOrigin)
        ..set(
          'Access-Control-Expose-Headers',
          '$connectionIdHeader, $sessionIdHeader',
        );
      if (responseOrigin != '*') {
        request.response.headers.set(HttpHeaders.varyHeader, 'Origin');
      }
    }
    if (request.method == 'OPTIONS') {
      request.response.headers
        ..set('Access-Control-Allow-Methods', 'GET, POST, DELETE, OPTIONS')
        ..set(
          'Access-Control-Allow-Headers',
          'Content-Type, Accept, Authorization, '
              '$connectionIdHeader, $sessionIdHeader',
        );
      return true;
    }
    final authorization = authorize;
    if (authorization != null && !await authorization(request)) {
      request.response.headers.set(
        HttpHeaders.wwwAuthenticateHeader,
        'Bearer',
      );
      await _text(request.response, HttpStatus.unauthorized, 'Unauthorized');
      return false;
    }
    return true;
  }

  Future<void> _handlePost(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != jsonMimeType) {
      await _text(
        request.response,
        HttpStatus.unsupportedMediaType,
        'ACP POST requires application/json.',
      );
      return;
    }
    final body = await _readBody(request);
    final frame = decodeFrame(body);
    final connectionId = request.headers.value(connectionIdHeader);
    if (connectionId == null || connectionId.isEmpty) {
      await _initializeHttp(request, frame);
      return;
    }
    final connection = _registry[connectionId];
    if (connection == null ||
        connection.isClosed ||
        !connection.isInitialized) {
      await _text(
          request.response, HttpStatus.notFound, 'ACP connection not found.');
      return;
    }
    final sessionId = request.headers.value(sessionIdHeader);
    final routed =
        sessionId == null ? frame : applySessionHeader(frame, sessionId);
    _validateSessionMethods(routed);
    connection.push(routed);
    request.response.statusCode = HttpStatus.accepted;
    await request.response.close();
  }

  Future<void> _initializeHttp(
    HttpRequest request,
    TransportFrame frame,
  ) async {
    final initializeId = initializeRequestId(frame);
    if (initializeId == null) {
      await _text(
        request.response,
        HttpStatus.badRequest,
        'The first ACP call must be an initialize request with an id.',
      );
      return;
    }
    final connectionId = _newConnectionId();
    final connection = _registry.create(connectionId);
    TransportFrame response;
    try {
      response = await connection
          .initialize(frame, initializeId)
          .timeout(options.initializeTimeout);
    } on Object {
      await _registry.remove(connectionId);
      rethrow;
    }
    final success = responseSucceeded(response, initializeId);
    if (success) {
      connection.markInitialized();
      request.response.headers.set(connectionIdHeader, connectionId);
    }
    await _frameResponse(request.response, response);
    if (!success) await _registry.remove(connectionId);
  }

  Future<void> _handleSse(HttpRequest request) async {
    final accept = request.headers.value(HttpHeaders.acceptHeader) ?? '';
    if (!accept
        .split(',')
        .any((value) => value.trim().startsWith(eventStreamMimeType))) {
      await _text(
        request.response,
        HttpStatus.notAcceptable,
        'ACP GET requires Accept: text/event-stream.',
      );
      return;
    }
    final connectionId = request.headers.value(connectionIdHeader);
    final connection = connectionId == null ? null : _registry[connectionId];
    if (connection == null ||
        !connection.isInitialized ||
        connection.isClosed) {
      await _text(
          request.response, HttpStatus.notFound, 'ACP connection not found.');
      return;
    }
    final sessionId = request.headers.value(sessionIdHeader);
    final stream = connection.subscribe(sessionId);
    if (stream == null) {
      await _text(
        request.response,
        HttpStatus.conflict,
        'ACP stream already has a subscriber.',
      );
      return;
    }
    final response = request.response;
    response
      ..statusCode = HttpStatus.ok
      ..bufferOutput = false;
    response.headers
      ..contentType = ContentType('text', 'event-stream', charset: 'utf-8')
      ..set(HttpHeaders.cacheControlHeader, 'no-cache')
      ..set(connectionIdHeader, connection.id);
    if (sessionId != null) response.headers.set(sessionIdHeader, sessionId);
    response.write(': connected\n\n');
    await response.flush();
    try {
      await for (final frame in stream) {
        _writeSseEvent(response, frame.toWire());
        await response.flush();
      }
    } on Object {
      // The client disconnected or the socket stopped accepting writes.
    } finally {
      await response.close();
    }
  }

  Future<void> _handleDelete(HttpRequest request) async {
    final connectionId = request.headers.value(connectionIdHeader);
    if (connectionId == null || connectionId.isEmpty) {
      await _text(
        request.response,
        HttpStatus.badRequest,
        'Acp-Connection-Id is required.',
      );
      return;
    }
    if (_registry[connectionId] == null) {
      await _text(
          request.response, HttpStatus.notFound, 'ACP connection not found.');
      return;
    }
    await _registry.remove(connectionId);
    request.response.statusCode = HttpStatus.noContent;
    await request.response.close();
  }

  Future<void> _handleWebSocket(HttpRequest request) async {
    final socket = await WebSocketTransformer.upgrade(request);
    final connectionId = _newConnectionId();
    final connection = _registry.create(connectionId);
    final outbound = connection.subscribeAll();
    if (outbound == null) {
      await socket.close(WebSocketStatus.internalServerError);
      await _registry.remove(connectionId);
      return;
    }
    final outboundDone = _forwardWebSocket(outbound, socket);
    var pipeline = Future<void>.value();
    final inputDone = Completer<void>();
    socket.listen(
      (data) {
        pipeline = pipeline.then(
          (_) => _handleWebSocketData(connection, socket, data),
        );
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!inputDone.isCompleted) inputDone.complete();
      },
      onDone: () {
        if (!inputDone.isCompleted) inputDone.complete();
      },
      cancelOnError: true,
    );
    await inputDone.future;
    try {
      await pipeline;
    } on Object {
      // The socket is closing; connection cleanup below is authoritative.
    }
    await _registry.remove(connectionId);
    await outboundDone;
    if (socket.readyState != WebSocket.closed) {
      await socket.close(WebSocketStatus.normalClosure);
    }
  }

  Future<void> _handleWebSocketData(
    ServerConnection connection,
    WebSocket socket,
    Object? data,
  ) async {
    if (data is! String) {
      await socket.close(
        WebSocketStatus.unsupportedData,
        'ACP WebSocket messages must use text frames.',
      );
      return;
    }
    final frame = decodeFrame(data);
    if (!connection.isInitialized) {
      final initializeId = initializeRequestId(frame);
      if (initializeId == null) {
        if (frame case MalformedTransportFrame(:final responseOnlyShape)
            when responseOnlyShape) {
          return;
        }
        socket.add(
          TransportFrame.single(
            RpcResponse(
              id: frame is MalformedTransportFrame ? frame.recoverableId : null,
              error: frame is MalformedTransportFrame
                  ? frame.error
                  : RpcError.fromCode(ErrorCode.invalidRequest),
            ),
          ).toWire(),
        );
        return;
      }
      final response = await connection
          .initialize(frame, initializeId)
          .timeout(options.initializeTimeout);
      socket.add(response.toWire());
      if (responseSucceeded(response, initializeId)) {
        connection.markInitialized();
      } else {
        await socket.close(
            WebSocketStatus.policyViolation, 'Initialize failed.');
      }
      return;
    }
    _validateSessionMethods(frame);
    connection.push(frame);
  }

  Future<void> _forwardWebSocket(
    Stream<TransportFrame> outbound,
    WebSocket socket,
  ) async {
    try {
      await for (final frame in outbound) {
        if (socket.readyState != WebSocket.open) return;
        socket.add(frame.toWire());
      }
    } on Object {
      // Connection teardown owns the final socket close.
    }
  }

  Future<String> _readBody(HttpRequest request) async {
    final length = request.contentLength;
    if (length > options.maximumBodyBytes) throw const _BodyTooLarge();
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in request) {
      if (bytes.length + chunk.length > options.maximumBodyBytes) {
        throw const _BodyTooLarge();
      }
      bytes.add(chunk);
    }
    return utf8.decode(bytes.takeBytes());
  }
}

void _validateSessionMethods(TransportFrame frame) {
  for (final message in frame.messages) {
    final method = methodForMessage(message);
    if (method != null &&
        methodRequiresSession(method) &&
        (sessionIdForMessage(message)?.isEmpty ?? true)) {
      throw FormatException(
        'ACP method "$method" requires Acp-Session-Id or params.sessionId.',
      );
    }
  }
}

Future<void> _frameResponse(
  HttpResponse response,
  TransportFrame frame,
) async {
  final wire = frame.toWire();
  response
    ..statusCode = HttpStatus.ok
    ..headers.contentType = ContentType.json
    ..contentLength = utf8.encode(wire).length
    ..write(wire);
  await response.close();
}

Future<void> _text(HttpResponse response, int status, String body) async {
  try {
    response
      ..statusCode = status
      ..headers.contentType = ContentType.text
      ..write(body);
  } on StateError {
    // The response was already upgraded, closed, or committed by a streaming
    // handler. Closing is the only legal remaining action.
  }
  try {
    await response.close();
  } on StateError {
    // Already closed.
  }
}

void _writeSseEvent(HttpResponse response, String data) {
  for (final line in const LineSplitter().convert(data)) {
    response.write('data: $line\n');
  }
  response.write('\n');
}

String _newConnectionId() {
  final bytes = Uint8List(18);
  final random = Random.secure();
  for (var index = 0; index < bytes.length; index++) {
    bytes[index] = random.nextInt(256);
  }
  return base64Url.encode(bytes).replaceAll('=', '');
}

final class _BodyTooLarge implements Exception {
  const _BodyTooLarge();
}
