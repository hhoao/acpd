import 'dart:async';
import 'dart:convert';
import 'package:test/test.dart';
import 'package:acpd/acpd.dart';
import 'support/acpd_test_support.dart';

void main() {
  late MemoryTransportPair pair;
  late Connection client;
  late Connection agent;

  setUp(() {
    pair = MemoryTransportPair();
    client = Connection(pair.left);
    agent = Connection(pair.right);
  });

  tearDown(() async {
    await client.close();
    await agent.close();
    await pair.close();
  });

  group('encodeMessage / decodeMessage / toLine', () {
    test('toLine appends newline', () {
      final line = const RpcRequest(id: 1, method: 'x').toLine();
      expect(line.endsWith('\n'), isTrue);
      expect(
          line.trim(), jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': 'x'}));
    });

    test('encodeMessage and decodeMessage are inverses', () {
      final msg = const RpcNotification(method: 'ping', params: {'v': 1});
      final encoded = encodeMessage(msg);
      final decoded = decodeMessage(encoded.trim());
      expect(decoded, isA<RpcNotification>());
      expect((decoded as RpcNotification).method, 'ping');
    });

    test('decodeMessage rejects non-JSON', () {
      expect(() => decodeMessage('not json'), throwsA(anything));
    });

    test('RpcMessage.fromJson rejects non-object', () {
      expect(() => RpcMessage.fromJson('string'), throwsFormatException);
      expect(() => RpcMessage.fromJson([1, 2]), throwsFormatException);
    });

    test('RpcMessage.fromJson rejects ambiguous shape', () {
      expect(
          () => RpcMessage.fromJson({'jsonrpc': '2.0'}), throwsFormatException);
    });
  });

  group('RpcResponse serialization edge cases', () {
    test('result with data', () {
      final json = const RpcResponse(id: 5, result: {'a': 1}).toJson();
      expect(json['id'], 5);
      expect(json['result'], {'a': 1});
      expect(json.containsKey('error'), isFalse);
    });

    test('error with data', () {
      final json = const RpcResponse(
        id: 2,
        error: RpcError(code: -1, message: 'e', data: {'d': 1}),
      ).toJson();
      expect((json['error'] as Map)['data'], {'d': 1});
    });

    test('fromJson parses error', () {
      final r = RpcResponse.fromJson({
        'jsonrpc': '2.0',
        'id': 9,
        'error': {'code': -32603, 'message': 'boom'},
      });
      expect(r.isError, isTrue);
      expect(r.error!.code, -32603);
    });

    test('fromJson parses result', () {
      final r = RpcResponse.fromJson({
        'jsonrpc': '2.0',
        'id': 1,
        'result': {'ok': true},
      });
      expect(r.isError, isFalse);
      expect(r.result, {'ok': true});
    });

    test('RpcError equality and toString', () {
      const e1 = RpcError(code: 1, message: 'x');
      const e2 = RpcError(code: 1, message: 'x');
      expect(e1, e2);
      expect(e1.hashCode, e2.hashCode);
      expect(e1.toString(), contains('RpcError(1)'));
    });
  });

  group('handler replacement', () {
    test('re-registering a request handler replaces the old one', () async {
      agent.onRequest('m', (_) => 'first');
      agent.onRequest('m', (_) => 'second');
      final result = await client.sendRequest('m', mapResult: (r) => r);
      expect(result, 'second');
    });

    test('disposing a handler removes it', () async {
      final reg = agent.onRequest('m', (_) => 'active');
      reg.dispose();
      try {
        await client.sendRequest('m', mapResult: (r) => r);
        fail('should have thrown');
      } on RpcError catch (e) {
        expect(e.code, ErrorCode.methodNotFound.code);
      }
    });
  });

  group('multiple notification handlers', () {
    test('all handlers for a method are invoked in registration order',
        () async {
      final order = <String>[];
      agent.onNotification('evt', (_) => order.add('first'));
      agent.onNotification('evt', (_) => order.add('second'));
      agent.onNotification('evt', (_) => order.add('third'));
      client.notify('evt');
      await Future<void>.delayed(Duration.zero);
      expect(order, ['first', 'second', 'third']);
    });

    test('disposing one handler leaves others active', () async {
      var firstCalls = 0;
      var secondCalls = 0;
      final reg1 = agent.onNotification('evt', (_) => firstCalls++);
      agent.onNotification('evt', (_) => secondCalls++);
      client.notify('evt');
      await Future<void>.delayed(Duration.zero);
      expect(firstCalls, 1);
      expect(secondCalls, 1);
      reg1.dispose();
      client.notify('evt');
      await Future<void>.delayed(Duration.zero);
      expect(firstCalls, 1);
      expect(secondCalls, 2);
    });
  });

  group('cancellation', () {
    test('cancelRequest sends \$/cancel_request notification', () async {
      var cancelReceived = false;
      agent.onNotification(r'$/cancel_request', (params) {
        cancelReceived = true;
        if (params is Map) {
          // Drive the actual cancellation on the agent side.
        }
      });
      client.cancelRequest(42);
      await Future<void>.delayed(Duration.zero);
      expect(cancelReceived, isTrue);
    });

    test('caller cancellation rejects pending request and notifies handler',
        () async {
      final started = Completer<void>();
      final cancelled = Completer<void>();
      agent.onCancellableRequest('long', (_, cancellation) async {
        started.complete();
        await cancellation.whenCancelled;
        cancelled.complete();
        return 'late result';
      });

      final request = client.sendRequest('long', mapResult: (result) => result);
      await started.future;
      client.cancelRequest(1);

      await expectLater(
        request,
        throwsA(
          isA<RpcError>().having(
            (error) => error.code,
            'code',
            ErrorCode.requestCancelled.code,
          ),
        ),
      );
      await cancelled.future;
    });

    test(
      'sendCancellableRequest cancel rejects the request and drops the late '
      'response',
      () async {
        final started = Completer<void>();
        final peerCancelled = Completer<void>();
        agent.onCancellableRequest('long', (_, cancellation) async {
          started.complete();
          await cancellation.whenCancelled;
          return 'late result';
        });
        agent.onNotification(r'$/cancel_request', (params) {
          if (params is Map && params['requestId'] == 1) {
            if (!peerCancelled.isCompleted) peerCancelled.complete();
          }
        });

        final handle = client.sendCancellableRequest(
          'long',
          mapResult: (result) => result,
        );
        expect(handle.id, 1);
        await started.future;
        handle.cancel();

        await expectLater(
          handle.future,
          throwsA(
            isA<RpcError>().having(
              (error) => error.code,
              'code',
              ErrorCode.requestCancelled.code,
            ),
          ),
        );
        await peerCancelled.future;
        // The peer's late response arrives after the pending entry is gone;
        // it must not throw or revive the completed request.
        await Future<void>.delayed(Duration.zero);
        expect(client.isClosed, isFalse);
      },
    );

    test('cancellation does not affect a same-id reverse request', () async {
      final inboundStarted = Completer<void>();
      final reverseStarted = Completer<void>();
      final releaseReverse = Completer<void>();

      agent.onCancellableRequest('fromClient', (_, cancellation) async {
        inboundStarted.complete();
        await cancellation.whenCancelled;
        return 'late result';
      });
      client.onRequest('fromAgent', (_) async {
        reverseStarted.complete();
        await releaseReverse.future;
        return 'reverse result';
      });

      final clientRequest = client.sendRequest(
        'fromClient',
        mapResult: (result) => result,
      );
      await inboundStarted.future;
      final agentRequest = agent.sendRequest(
        'fromAgent',
        mapResult: (result) => result,
      );
      await reverseStarted.future;

      client.cancelRequest(1);
      await expectLater(
        clientRequest,
        throwsA(
          isA<RpcError>().having(
            (error) => error.code,
            'code',
            ErrorCode.requestCancelled.code,
          ),
        ),
      );

      releaseReverse.complete();
      expect(await agentRequest, 'reverse result');
    });

    test('unknown requestId in cancel is a no-op', () async {
      agent.onNotification(r'$/cancel_request', (_) {});
      client.cancelRequest(999);
      await Future<void>.delayed(Duration.zero);
      // No crash, connection still open.
      expect(client.isClosed, isFalse);
    });
  });

  group('sendRequest after close throws', () {
    test('cannot send after close', () async {
      await client.close();
      expect(
        () => client.sendRequest('x', mapResult: (r) => r),
        throwsStateError,
      );
    });

    test('cannot notify after close', () async {
      await client.close();
      expect(() => client.notify('x'), throwsStateError);
    });
  });
}
