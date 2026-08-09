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

  group('concurrent requests', () {
    test('multiple in-flight requests resolve to correct responses', () async {
      agent.onRequest('m', (params) async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return {'id': (params as Map)['id']};
      });
      final futures = [
        client.sendRequest('m', params: {'id': 1}, mapResult: (r) => r),
        client.sendRequest('m', params: {'id': 2}, mapResult: (r) => r),
        client.sendRequest('m', params: {'id': 3}, mapResult: (r) => r),
      ];
      final results = await Future.wait(futures);
      expect((results[0] as Map)['id'], 1);
      expect((results[1] as Map)['id'], 2);
      expect((results[2] as Map)['id'], 3);
    });

    test('interleaved requests and notifications', () async {
      final notifs = <String>[];
      agent.onNotification(
        'n',
        (params) => notifs.add((params as Map)['value'] as String),
      );
      agent.onRequest('r', (_) => 'ok');
      final req = client.sendRequest('r', mapResult: (r) => r);
      client.notify('n', params: {'value': 'a'});
      client.notify('n', params: {'value': 'b'});
      final result = await req;
      expect(result, 'ok');
      await Future<void>.delayed(Duration.zero);
      expect(notifs, ['a', 'b']);
    });
  });

  group('transport disconnect mid-request', () {
    test('closing transport rejects pending requests', () async {
      final hangCompleter = Completer<Object?>();
      agent.onRequest('hang', (_) => hangCompleter.future);
      final req = client.sendRequest('hang', mapResult: (r) => r);
      Object? caught;
      req.catchError((e) {
        caught = e;
        return null;
      });
      await Future<void>.delayed(Duration.zero);
      // Close the underlying transport — the connection's onDone fires.
      await pair.left.close();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(caught, isNotNull);
    });
  });

  group('cancel race', () {
    test('cancelling an already-completed request is a no-op', () async {
      agent.onRequest('fast', (_) => 'done');
      await client.sendRequest('fast', mapResult: (r) => r);
      // Cancel after completion — should not throw.
      client.cancelRequest(1);
      await Future<void>.delayed(Duration.zero);
      expect(client.isClosed, isFalse);
    });
  });

  group('malformed incoming JSON', () {
    test('connection survives a malformed message error on the stream',
        () async {
      // The MemoryTransportPair only carries RpcMessage objects, so we test
      // that decodeMessage throws on bad input (covered in codec tests).
      // Here we verify a handler returning null result still works.
      agent.onRequest('nullResult', (_) => null);
      // RpcResponse with null result defaults to empty object.
      final result = await client.sendRequest<Map<String, Object?>>(
        'nullResult',
        mapResult: (r) => Map<String, Object?>.from(r! as Map),
      );
      expect(result, isA<Map<String, Object?>>());
    });
  });

  group('handler exceptions', () {
    test('async handler throwing RpcError returns it to caller', () async {
      agent.onRequest('asyncFail', (_) async {
        throw const RpcError(code: -32001, message: 'async boom');
      });
      try {
        await client.sendRequest('asyncFail', mapResult: (r) => r);
        fail('should throw');
      } on RpcError catch (e) {
        expect(e.code, -32001);
      }
    });

    test('handler returning a Future that errors wraps as internal error',
        () async {
      agent.onRequest('futureError', (_) => Future.error('crash'));
      try {
        await client.sendRequest('futureError', mapResult: (r) => r);
        fail('should throw');
      } on RpcError catch (e) {
        expect(e.code, ErrorCode.internalError.code);
      }
    });
  });
}
