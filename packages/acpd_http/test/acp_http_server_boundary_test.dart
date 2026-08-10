import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:acpd/acpd.dart';
import 'package:acpd_http/acpd_http.dart';
import 'package:test/test.dart';

void main() {
  test('CORS preflight does not require application authorization', () async {
    var authorizationCalls = 0;
    final server = AcpHttpServer(
      _basicAgent,
      options: ServerOptions(
        cors: CorsOptions.allowOrigins(const <String>[
          'https://console.test',
        ]),
      ),
      authorize: (_) {
        authorizationCalls += 1;
        return false;
      },
    );
    await server.listen(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final client = HttpClient();
    addTearDown(() => client.close(force: true));

    final request = await client.openUrl('OPTIONS', server.endpoint);
    request.headers
      ..set('Origin', 'https://console.test')
      ..set('Access-Control-Request-Method', 'POST')
      ..set('Access-Control-Request-Headers', 'Authorization, Content-Type');
    final response = await request.close();

    expect(response.statusCode, HttpStatus.noContent);
    expect(authorizationCalls, 0);
    expect(
      response.headers.value('Access-Control-Allow-Origin'),
      'https://console.test',
    );
    expect(
      response.headers.value('Access-Control-Allow-Headers'),
      contains('Authorization'),
    );
    await response.drain<void>();
  });

  test('POST body limit rejects oversized chunked input before parsing',
      () async {
    final server = AcpHttpServer(
      _basicAgent,
      options: const ServerOptions(maximumBodyBytes: 32),
    );
    await server.listen(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final socket = await Socket.connect(
      server.server.address,
      server.server.port,
    );
    addTearDown(socket.destroy);
    socket.write(
      'POST ${server.endpoint.path} HTTP/1.1\r\n'
      'Host: ${server.server.address.address}:${server.server.port}\r\n'
      'Content-Type: application/json\r\n'
      'Transfer-Encoding: chunked\r\n'
      'Connection: close\r\n'
      '\r\n'
      '21\r\n'
      '${'x' * 33}\r\n'
      '0\r\n'
      '\r\n',
    );
    await socket.flush();
    final response = await utf8.decoder.bind(socket).join();

    expect(response, startsWith('HTTP/1.1 413'));
    expect(response, contains('32 bytes'));
  });

  test('conflicting session header is rejected without agent dispatch',
      () async {
    var promptCalls = 0;
    final server = AcpHttpServer(
      () => _basicAgent()
        ..handle('session/prompt', (params, _) {
          promptCalls += 1;
          return const <String, Object?>{'stopReason': 'end_turn'};
        }),
    );
    await server.listen(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final connectionId = await _initialize(client, server.endpoint);

    final request = await client.postUrl(server.endpoint);
    request.headers
      ..contentType = ContentType.json
      ..set('Acp-Connection-Id', connectionId)
      ..set('Acp-Session-Id', 'session-b');
    request.write(
      const TransportFrame.single(
        RpcRequest(
          id: 2,
          method: 'session/prompt',
          params: <String, Object?>{
            'sessionId': 'session-a',
            'prompt': <Object?>[],
          },
        ),
      ).toWire(),
    );
    final response = await request.close();
    final body = await utf8.decoder.bind(response).join();

    expect(response.statusCode, HttpStatus.badRequest);
    expect(body, contains('does not match'));
    expect(promptCalls, 0);
  });

  test('only one SSE subscriber may own the same scope', () async {
    final server = AcpHttpServer(_basicAgent);
    await server.listen(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final connectionId = await _initialize(client, server.endpoint);

    final firstRequest = await client.getUrl(server.endpoint);
    firstRequest.headers
      ..set(HttpHeaders.acceptHeader, 'text/event-stream')
      ..set('Acp-Connection-Id', connectionId);
    final firstResponse = await firstRequest.close();
    expect(firstResponse.statusCode, HttpStatus.ok);
    final firstSubscription = firstResponse.listen((_) {});
    addTearDown(firstSubscription.cancel);

    final secondRequest = await client.getUrl(server.endpoint);
    secondRequest.headers
      ..set(HttpHeaders.acceptHeader, 'text/event-stream')
      ..set('Acp-Connection-Id', connectionId);
    final secondResponse = await secondRequest.close();
    final body = await utf8.decoder.bind(secondResponse).join();

    expect(secondResponse.statusCode, HttpStatus.conflict);
    expect(body, contains('already has a subscriber'));
  });

  test('HTTP timeout cancellation reaches the agent and connection survives',
      () async {
    final cancelled = Completer<void>();
    final server = AcpHttpServer(
      () => _basicAgent()
        ..handleCancellable('slow', (_, __, cancellation) async {
          await cancellation.whenCancelled;
          if (!cancelled.isCompleted) cancelled.complete();
          throw RpcError.fromCode(ErrorCode.requestCancelled);
        }),
    );
    await server.listen(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final connection = Connection(
      await AcpHttpClient.withEndpoint(server.endpoint.toString()).connect(),
    );
    addTearDown(connection.close);

    await connection.sendRequest<Object?>(
      'initialize',
      params: const <String, Object?>{},
      mapResult: (value) => value,
    );
    await expectLater(
      connection.sendRequest<Object?>(
        'slow',
        mapResult: (value) => value,
        timeout: const Duration(milliseconds: 50),
      ),
      throwsA(isA<TimeoutException>()),
    );
    await cancelled.future.timeout(const Duration(seconds: 2));
    expect(
      await connection.sendRequest<Object?>(
        'echo',
        params: const <String, Object?>{'value': 'alive'},
        mapResult: (value) => value,
      ),
      'alive',
    );
  });

  test('multi-session batch keeps one grouped response on connection scope',
      () async {
    final server = AcpHttpServer(
      () => _basicAgent()
        ..handle(
            'session/prompt',
            (params, _) => <String, Object?>{
                  'sessionId': params['sessionId'],
                  'stopReason': 'end_turn',
                }),
    );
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

    transport.send(
      TransportFrame.batch(
        TransportBatch.fromMessages(const <RpcMessage>[
          RpcRequest(
            id: 2,
            method: 'session/prompt',
            params: <String, Object?>{
              'sessionId': 'session-a',
              'prompt': <Object?>[],
            },
          ),
          RpcRequest(
            id: 3,
            method: 'session/prompt',
            params: <String, Object?>{
              'sessionId': 'session-b',
              'prompt': <Object?>[],
            },
          ),
        ]),
      ),
    );
    expect(await incoming.moveNext(), isTrue);
    final batch = incoming.current as BatchTransportFrame;
    final responses = batch.messages.whereType<RpcResponse>().toList();
    expect(responses.map((response) => response.id), <Object?>[2, 3]);
    expect(
      responses.map((response) => (response.result! as Map)['sessionId']),
      <Object?>['session-a', 'session-b'],
    );
  });

  test('server closes WebSocket binary messages with unsupported-data code',
      () async {
    final server = AcpHttpServer(_basicAgent);
    await server.listen(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final socket = await WebSocket.connect(
      server.endpoint.replace(scheme: 'ws').toString(),
    );
    addTearDown(socket.close);

    final closed = socket.drain<void>();
    socket.add(Uint8List.fromList(const <int>[1, 2, 3]));
    await closed.timeout(const Duration(seconds: 2));

    expect(socket.closeCode, WebSocketStatus.unsupportedData);
  });
}

AgentRole _basicAgent() => AgentRole()
  ..handle(
    'initialize',
    (_, __) => const <String, Object?>{'protocolVersion': 1},
  )
  ..handle('echo', (params, _) => params['value']);

Future<String> _initialize(HttpClient client, Uri endpoint) async {
  final request = await client.postUrl(endpoint);
  request.headers.contentType = ContentType.json;
  request.write(
    const TransportFrame.single(
      RpcRequest(id: 1, method: 'initialize', params: <String, Object?>{}),
    ).toWire(),
  );
  final response = await request.close();
  await response.drain<void>();
  expect(response.statusCode, HttpStatus.ok);
  final connectionId = response.headers.value('Acp-Connection-Id');
  expect(connectionId, isNotEmpty);
  return connectionId!;
}
