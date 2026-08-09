import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:acpd/acpd.dart';
import 'package:acpd_http/acpd_http.dart';
import 'package:test/test.dart';

void main() {
  test('HTTP POST + scoped SSE completes a real session lifecycle', () async {
    final server = AcpHttpServer(_agent);
    await server.listen(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    final transport = await AcpHttpClient.withEndpoint(
      server.endpoint.toString(),
    ).connect();
    final connection = Connection(transport);
    addTearDown(connection.close);

    final initialized = await connection.sendRequest<Map<String, Object?>>(
      'initialize',
      params: const <String, Object?>{'protocolVersion': 1},
      mapResult: _map,
    );
    expect(initialized['protocolVersion'], 1);

    final session = await connection.sendRequest<Map<String, Object?>>(
      'session/new',
      params: const <String, Object?>{'cwd': '.', 'mcpServers': <Object?>[]},
      mapResult: _map,
    );
    expect(session['sessionId'], 'session-1');

    final prompt = await connection.sendRequest<Map<String, Object?>>(
      'session/prompt',
      params: const <String, Object?>{
        'sessionId': 'session-1',
        'prompt': <Object?>[],
      },
      mapResult: _map,
    );
    expect(prompt['stopReason'], 'end_turn');
  });

  test('WebSocket completes initialize and request response', () async {
    final server = AcpHttpServer(_agent);
    await server.listen(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final endpoint = server.endpoint.replace(scheme: 'ws');

    final transport = await AcpHttpClient.withEndpoint(
      endpoint.toString(),
    ).connect();
    final connection = Connection(transport);
    addTearDown(connection.close);

    expect(
      await connection.sendRequest<Map<String, Object?>>(
        'initialize',
        params: const <String, Object?>{'protocolVersion': 1},
        mapResult: _map,
      ),
      containsPair('protocolVersion', 1),
    );
    expect(
      await connection.sendRequest<String>(
        'echo',
        params: const <String, Object?>{'value': 'hello'},
        mapResult: (value) => value! as String,
      ),
      'hello',
    );
  });

  test('HTTP transport preserves a grouped batch response over SSE', () async {
    final server = AcpHttpServer(_agent);
    await server.listen(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final transport = await AcpHttpClient.withEndpoint(
      server.endpoint.toString(),
    ).connect();
    addTearDown(transport.close);
    final incoming = StreamIterator<TransportFrame>(transport.incoming);
    addTearDown(incoming.cancel);

    transport.send(
      const TransportFrame.single(
        RpcRequest(id: 1, method: 'initialize', params: <String, Object?>{}),
      ),
    );
    expect(await incoming.moveNext(), isTrue);
    expect(incoming.current, isA<SingleTransportFrame>());

    transport.send(
      TransportFrame.batch(
        TransportBatch.fromMessages(const <RpcMessage>[
          RpcRequest(
            id: 2,
            method: 'echo',
            params: <String, Object?>{'value': 'a'},
          ),
          RpcRequest(
            id: 3,
            method: 'echo',
            params: <String, Object?>{'value': 'b'},
          ),
        ]),
      ),
    );
    expect(await incoming.moveNext(), isTrue);
    final batch = incoming.current as BatchTransportFrame;
    final responses = batch.messages.whereType<RpcResponse>().toList();
    expect(responses.map((response) => response.id), <Object?>[2, 3]);
    expect(responses.map((response) => response.result), <Object?>['a', 'b']);
  });

  test('WebSocket preserves one batch per text frame', () async {
    final server = AcpHttpServer(_agent);
    await server.listen(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final transport = await AcpHttpClient.withEndpoint(
      server.endpoint.replace(scheme: 'ws').toString(),
    ).connect();
    addTearDown(transport.close);
    final incoming = StreamIterator<TransportFrame>(transport.incoming);
    addTearDown(incoming.cancel);

    transport.send(
      const TransportFrame.single(
        RpcRequest(id: 1, method: 'initialize', params: <String, Object?>{}),
      ),
    );
    expect(await incoming.moveNext(), isTrue);

    transport.send(
      TransportFrame.batch(
        TransportBatch.fromMessages(const <RpcMessage>[
          RpcRequest(
            id: 2,
            method: 'echo',
            params: <String, Object?>{'value': 'a'},
          ),
          RpcRequest(
            id: 3,
            method: 'echo',
            params: <String, Object?>{'value': 'b'},
          ),
        ]),
      ),
    );
    expect(await incoming.moveNext(), isTrue);
    final batch = incoming.current as BatchTransportFrame;
    expect(batch.batch.entries, hasLength(2));
    expect(
      batch.messages
          .whereType<RpcResponse>()
          .map((response) => response.result),
      <Object?>['a', 'b'],
    );
  });

  test('HTTP response-only POST completes an SSE-delivered client callback',
      () async {
    final server = AcpHttpServer(_agent);
    await server.listen(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final connection = Connection(
      await AcpHttpClient.withEndpoint(server.endpoint.toString()).connect(),
    );
    addTearDown(connection.close);
    connection.onRequest(
      'fs/read_text_file',
      (params) => const <String, Object?>{'content': 'from client'},
    );

    await connection.sendRequest<Map<String, Object?>>(
      'initialize',
      params: const <String, Object?>{},
      mapResult: _map,
    );
    await connection.sendRequest<Map<String, Object?>>(
      'session/new',
      params: const <String, Object?>{'cwd': '.', 'mcpServers': <Object?>[]},
      mapResult: _map,
    );
    final result = await connection.sendRequest<Map<String, Object?>>(
      'callback',
      params: const <String, Object?>{'sessionId': 'session-1'},
      mapResult: _map,
    );

    expect(result['content'], 'from client');
  });

  test('authorization and CORS are enforced before ACP dispatch', () async {
    final server = AcpHttpServer(
      _agent,
      options: ServerOptions(
        cors: CorsOptions.allowOrigins(const <String>['https://allowed.test']),
      ),
      authorize: (request) =>
          request.headers.value(HttpHeaders.authorizationHeader) ==
          'Bearer allowed',
    );
    await server.listen(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final client = HttpClient();
    addTearDown(() => client.close(force: true));

    final deniedOrigin = await client.postUrl(server.endpoint);
    deniedOrigin.headers
      ..contentType = ContentType.json
      ..set('Origin', 'https://denied.test')
      ..set(HttpHeaders.authorizationHeader, 'Bearer allowed');
    deniedOrigin.write(_initializeWire());
    final deniedOriginResponse = await deniedOrigin.close();
    expect(deniedOriginResponse.statusCode, HttpStatus.forbidden);
    await deniedOriginResponse.drain<void>();

    final deniedAuth = await client.postUrl(server.endpoint);
    deniedAuth.headers
      ..contentType = ContentType.json
      ..set('Origin', 'https://allowed.test');
    deniedAuth.write(_initializeWire());
    final deniedAuthResponse = await deniedAuth.close();
    expect(deniedAuthResponse.statusCode, HttpStatus.unauthorized);
    expect(
      deniedAuthResponse.headers.value('Access-Control-Allow-Origin'),
      'https://allowed.test',
    );
    await deniedAuthResponse.drain<void>();
  });

  test('HTTP server accepts an initial batch when initialize is first call',
      () async {
    final server = AcpHttpServer(_agent);
    await server.listen(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final request = await client.postUrl(server.endpoint);
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode(<Object?>[
      <String, Object?>{
        'jsonrpc': '2.0',
        'id': 99,
        'result': <String, Object?>{},
      },
      const RpcRequest(
        id: 1,
        method: 'initialize',
        params: <String, Object?>{},
      ).toJson(),
      const RpcRequest(
        id: 2,
        method: 'echo',
        params: <String, Object?>{'value': 'ready'},
      ).toJson(),
    ]));

    final response = await request.close();
    final body = await utf8.decoder.bind(response).join();
    expect(response.statusCode, HttpStatus.ok);
    expect(response.headers.value('Acp-Connection-Id'), isNotEmpty);
    final frame = decodeFrame(body) as BatchTransportFrame;
    final replies = frame.messages.whereType<RpcResponse>().toList();
    expect(replies.map((reply) => reply.id), <Object?>[1, 2]);
    expect(replies.last.result, 'ready');
  });

  test('HTTP client accepts an initial batch when initialize is first call',
      () async {
    final server = AcpHttpServer(_agent);
    await server.listen(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final transport = await AcpHttpClient.withEndpoint(
      server.endpoint.toString(),
    ).connect();
    addTearDown(transport.close);
    final incoming = StreamIterator<TransportFrame>(transport.incoming);
    addTearDown(incoming.cancel);

    transport.send(
      TransportFrame.batch(
        TransportBatch.fromMessages(const <RpcMessage>[
          RpcRequest(
            id: 1,
            method: 'initialize',
            params: <String, Object?>{},
          ),
          RpcRequest(
            id: 2,
            method: 'echo',
            params: <String, Object?>{'value': 'ready'},
          ),
        ]),
      ),
    );

    expect(await incoming.moveNext(), isTrue);
    final batch = incoming.current as BatchTransportFrame;
    final replies = batch.messages.whereType<RpcResponse>().toList();
    expect(replies.map((reply) => reply.id), <Object?>[1, 2]);
    expect(replies.last.result, 'ready');
  });
}

AgentRole _agent() => AgentRole()
  ..handle(
    'initialize',
    (_, __) => const <String, Object?>{'protocolVersion': 1},
  )
  ..handle(
    'session/new',
    (_, __) => const <String, Object?>{'sessionId': 'session-1'},
  )
  ..handle(
    'session/prompt',
    (_, __) => const <String, Object?>{'stopReason': 'end_turn'},
  )
  ..handle('callback', (params, context) async {
    final response = await context.readTextFile(
      const ReadTextFileRequest(
        sessionId: 'session-1',
        path: '/virtual/file.txt',
      ),
    );
    return <String, Object?>{'content': response.content};
  })
  ..handle('echo', (params, _) => params['value']);

Map<String, Object?> _map(Object? value) =>
    Map<String, Object?>.from(value! as Map);

String _initializeWire() => jsonEncode(
      const RpcRequest(
        id: 1,
        method: 'initialize',
        params: <String, Object?>{},
      ).toJson(),
    );
