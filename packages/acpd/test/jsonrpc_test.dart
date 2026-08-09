import 'dart:async';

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

  group('message envelope', () {
    test('RpcRequest serializes with jsonrpc 2.0', () {
      final json = const RpcRequest(id: 1, method: 'test').toJson();
      expect(json['jsonrpc'], '2.0');
      expect(json['id'], 1);
      expect(json['method'], 'test');
    });

    test('RpcNotification omits id', () {
      final json = const RpcNotification(method: 'notify').toJson();
      expect(json.containsKey('id'), isFalse);
      expect(json['method'], 'notify');
    });

    test('RpcResponse error omits result', () {
      final json = const RpcResponse(
        id: 1,
        error: RpcError(code: -32601, message: 'not found'),
      ).toJson();
      expect(json.containsKey('result'), isFalse);
      expect((json['error'] as Map)['code'], -32601);
    });

    test('RpcMessage.fromJson dispatches by shape', () {
      expect(RpcMessage.fromJson({'jsonrpc': '2.0', 'id': 1, 'method': 'x'}),
          isA<RpcRequest>());
      expect(RpcMessage.fromJson({'jsonrpc': '2.0', 'method': 'x'}),
          isA<RpcNotification>());
      expect(RpcMessage.fromJson({'jsonrpc': '2.0', 'id': 1, 'result': {}}),
          isA<RpcResponse>());
    });

    test('RpcError.fromCode uses canonical message', () {
      final e = RpcError.fromCode(ErrorCode.methodNotFound);
      expect(e.code, -32601);
      expect(e.message, contains('Method not found'));
    });
  });

  group('request/response correlation', () {
    test('round-trips a request through paired connections', () async {
      agent.onRequest('echo', (params) => {'echoed': params});
      final result = await client.sendRequest<Map<String, Object?>>(
        'echo',
        params: {'hello': 'world'},
        mapResult: (r) => r! as Map<String, Object?>,
      );
      expect(result['echoed'], {'hello': 'world'});
    });

    test('returns error when method not found', () async {
      expect(
        () => client.sendRequest('bogus', mapResult: (r) => r),
        throwsA(isA<RpcError>()
            .having((e) => e.code, 'code', ErrorCode.methodNotFound.code)),
      );
    });

    test('handler throwing RpcError propagates the error', () async {
      agent.onRequest(
          'fail', (_) => throw const RpcError(code: -32000, message: 'boom'));
      expect(
        () => client.sendRequest('fail', mapResult: (r) => r),
        throwsA(isA<RpcError>().having((e) => e.code, 'code', -32000)),
      );
    });

    test('handler throwing generic error returns internal error', () async {
      agent.onRequest('crash', (_) => throw Exception('kaboom'));
      expect(
        () => client.sendRequest('crash', mapResult: (r) => r),
        throwsA(isA<RpcError>()
            .having((e) => e.code, 'code', ErrorCode.internalError.code)),
      );
    });

    test('timeout rejects the future and cancels the peer handler', () async {
      final started = Completer<void>();
      final cancelled = Completer<void>();
      agent.onCancellableRequest('slow', (_, cancellation) async {
        started.complete();
        await cancellation.whenCancelled;
        cancelled.complete();
        return 'late';
      });
      final request = client.sendRequest(
        'slow',
        mapResult: (r) => r,
        timeout: const Duration(milliseconds: 50),
      );
      await started.future;
      await expectLater(
        request,
        throwsA(isA<TimeoutException>()),
      );
      // The peer's cancellation token completing proves the timeout path
      // sent `$/cancel_request` with the exact request id.
      await cancelled.future.timeout(const Duration(seconds: 1));
    });
  });

  group('notifications', () {
    test('notifications reach registered handler', () async {
      final received = <Object?>[];
      agent.onNotification('progress', (params) => received.add(params));
      client.notify('progress', params: {'pct': 50});
      await Future<void>.delayed(Duration.zero);
      expect(received, [
        {'pct': 50}
      ]);
    });

    test('any-notification handler catches all', () async {
      var count = 0;
      agent.onAnyNotification((_, __) => count++);
      client.notify('a');
      client.notify('b');
      await Future<void>.delayed(Duration.zero);
      expect(count, 2);
    });
  });

  group('lifecycle', () {
    test('close rejects pending requests', () async {
      agent.onRequest('hang', (_) => Completer<Object?>().future);
      Object? caught;
      final req = client.sendRequest('hang', mapResult: (r) => r);
      req.catchError((e) {
        caught = e;
        return null;
      });
      await Future<void>.delayed(Duration.zero);
      await client.close();
      await Future<void>.delayed(Duration.zero);
      expect(caught, isA<StateError>());
    });

    test('onClose emits once', () async {
      var closed = 0;
      final sub = client.onClose.listen((_) => closed++);
      await client.close();
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(closed, 1);
    });
  });
}
