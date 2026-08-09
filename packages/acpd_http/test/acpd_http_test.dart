import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:acpd/acpd.dart';
import 'package:acpd_http/acpd_http.dart';
import 'package:test/test.dart';

void main() {
  group('AcpHttpClient HTTP + SSE', () {
    test('uses one endpoint and opens scoped streams before traffic', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final connectionSse = Completer<HttpResponse>();
      final sessionSse = Completer<HttpResponse>();
      final sessionStreamWasReady = Completer<bool>();
      final deleted = Completer<void>();
      final requests = <String>[];

      server.listen((request) async {
        expect(request.uri.path, '/root/acp');
        expect(request.headers.value('x-token'), 'secret');
        if (request.method == 'GET') {
          expect(request.headers.value('acp-connection-id'), 'connection-1');
          request.response.bufferOutput = false;
          request.response.headers.contentType = ContentType(
            'text',
            'event-stream',
          );
          request.response.write(': connected\n\n');
          await request.response.flush();
          final sessionId = request.headers.value('acp-session-id');
          if (sessionId == null) {
            connectionSse.complete(request.response);
          } else {
            expect(sessionId, 'session-1');
            sessionSse.complete(request.response);
          }
          await deleted.future;
          return;
        }
        if (request.method == 'DELETE') {
          expect(request.headers.value('acp-connection-id'), 'connection-1');
          request.response.statusCode = HttpStatus.noContent;
          await request.response.close();
          deleted.complete();
          if (connectionSse.isCompleted) {
            await (await connectionSse.future).close();
          }
          if (sessionSse.isCompleted) await (await sessionSse.future).close();
          return;
        }

        final message = decodeMessage(await utf8.decoder.bind(request).join());
        expect(message, isA<RpcRequest>());
        final rpc = message as RpcRequest;
        requests.add(rpc.method);
        if (rpc.method == 'initialize') {
          expect(request.headers.value('acp-connection-id'), isNull);
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.set('Acp-Connection-Id', 'connection-1')
            ..write(
              jsonEncode(
                RpcResponse(
                  id: rpc.id,
                  result: const <String, Object?>{'protocolVersion': 1},
                ).toJson(),
              ),
            );
          await request.response.close();
          return;
        }

        expect(request.headers.value('acp-connection-id'), 'connection-1');
        request.response.statusCode = HttpStatus.accepted;
        await request.response.close();
        if (rpc.method == 'session/new') {
          final sse = await connectionSse.future;
          _event(
            sse,
            RpcResponse(
              id: rpc.id,
              result: const <String, Object?>{'sessionId': 'session-1'},
            ),
          );
          await sse.flush();
          return;
        }
        if (rpc.method == 'session/prompt') {
          sessionStreamWasReady.complete(sessionSse.isCompleted);
          expect(request.headers.value('acp-session-id'), 'session-1');
          final sse = await sessionSse.future;
          _event(
            sse,
            const RpcNotification(
              method: 'session/update',
              params: <String, Object?>{
                'sessionId': 'session-1',
                'update': <String, Object?>{
                  'sessionUpdate': 'agent_message_chunk',
                  'content': <String, Object?>{
                    'type': 'text',
                    'text': 'hello',
                  },
                },
              },
            ),
          );
          _event(
            sse,
            RpcResponse(
              id: rpc.id,
              result: const <String, Object?>{'stopReason': 'end_turn'},
            ),
          );
          await sse.flush();
        }
      });

      final transport = await AcpHttpClient(
        '${_origin(server)}/root',
        headers: const <String, String>{'x-token': 'secret'},
      ).connect();
      final connection = Connection(transport);
      addTearDown(connection.close);

      final initialized = await connection.sendRequest<Object?>(
        'initialize',
        params: const <String, Object?>{'protocolVersion': 1},
        mapResult: (result) => result,
      );
      expect(initialized, const <String, Object?>{'protocolVersion': 1});

      final opened = await connection.sendRequest<Map<Object?, Object?>>(
        'session/new',
        params: const <String, Object?>{'cwd': '.', 'mcpServers': <Object?>[]},
        mapResult: (result) => result! as Map<Object?, Object?>,
      );
      expect(opened['sessionId'], 'session-1');

      final update = connection.onNotification('session/update', (_) {});
      final prompt = await connection.sendRequest<Map<Object?, Object?>>(
        'session/prompt',
        params: const <String, Object?>{
          'sessionId': 'session-1',
          'prompt': <Object?>[],
        },
        mapResult: (result) => result! as Map<Object?, Object?>,
      );
      update.dispose();
      expect(prompt['stopReason'], 'end_turn');
      expect(await sessionStreamWasReady.future, isTrue);
      expect(requests, <String>['initialize', 'session/new', 'session/prompt']);

      await connection.close();
      await deleted.future.timeout(const Duration(seconds: 2));
    });

    test('rejects a successful initialize without a connection ID', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final rpc = decodeMessage(await utf8.decoder.bind(request).join());
        request.response
          ..statusCode = HttpStatus.ok
          ..write(
            jsonEncode(
              RpcResponse(
                id: (rpc as RpcRequest).id,
                result: const <String, Object?>{'protocolVersion': 1},
              ).toJson(),
            ),
          );
        await request.response.close();
      });

      final transport = await AcpHttpClient(_origin(server)).connect();
      addTearDown(transport.close);
      final failure = expectLater(
        transport.incoming,
        emitsError(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('Acp-Connection-Id'),
          ),
        ),
      );
      transport.send(
        const TransportFrame.single(
          RpcRequest(id: 1, method: 'initialize', params: <String, Object?>{}),
        ),
      );
      await failure;
    });

    test('requires initialize as the first message', () async {
      final transport = await AcpHttpClient('http://127.0.0.1:1').connect();
      addTearDown(transport.close);
      final failure = expectLater(
        transport.incoming,
        emitsError(isA<StateError>()),
      );
      transport.send(
        const TransportFrame.single(
          RpcNotification(method: 'session/cancel'),
        ),
      );
      await failure;
    });
  });

  test('WebSocketClientTransport round-trips text messages', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen(socket.add);
    });

    final transport = await AcpHttpClient(
      'ws://${server.address.address}:${server.port}',
    ).connect();
    addTearDown(transport.close);
    final received = transport.incoming.first;
    const sent = RpcNotification(
      method: 'session/cancel',
      params: <String, Object?>{'sessionId': 'session-1'},
    );
    transport.send(const TransportFrame.single(sent));

    final frame = await received as SingleTransportFrame;
    final message = frame.message;
    expect(message, isA<RpcNotification>());
    expect((message as RpcNotification).method, sent.method);
    expect(message.params, sent.params);
  });

  test('WebSocketClientTransport rejects binary messages and closes', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.add(const <int>[1, 2, 3]);
    });

    final transport = await AcpHttpClient(
      'ws://${server.address.address}:${server.port}',
    ).connect();
    addTearDown(transport.close);

    await expectLater(
      transport.incoming,
      emitsError(isA<FormatException>()),
    );
    await Future<void>.delayed(Duration.zero);
    expect(
      () => transport.send(
        const TransportFrame.single(
          RpcNotification(method: 'session/cancel'),
        ),
      ),
      throwsStateError,
    );
  });

  test('AcpHttpClient rejects unsupported endpoint schemes', () {
    expect(
      () => AcpHttpClient('stdio://agent').connect(),
      throwsArgumentError,
    );
  });
}

void _event(HttpResponse response, RpcMessage message) {
  response.write('data: ${jsonEncode(message.toJson())}\n\n');
}

String _origin(HttpServer server) =>
    'http://${server.address.address}:${server.port}';
