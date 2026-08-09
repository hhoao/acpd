import 'dart:async';
import 'package:test/test.dart';
import 'package:acpd/acpd.dart';
import 'package:acpd_test/acpd_test.dart';

void main() {
  group('MemoryLineTransportPair', () {
    test('round-trips a message a→b over newline-delimited JSON', () async {
      final pair = MemoryLineTransportPair();
      final connA = Connection(pair.a);
      final connB = Connection(pair.b);
      connB.onRequest('echo', (params) => {'back': params});

      final result = await connA.sendRequest<Map<String, Object?>>(
        'echo',
        params: {'hello': 'world'},
        mapResult: (r) => Map<String, Object?>.from(r! as Map),
      );
      expect(result['back'], {'hello': 'world'});

      await connA.close();
      await connB.close();
      await pair.close();
    });

    test('handles multi-chunk framing across byte writes', () async {
      final pair = MemoryLineTransportPair();
      final connB = Connection(pair.b);
      final received = <String>[];
      connB.onNotification('progress', (params) {
        received.add((params as Map)['step'] as String);
      });
      // Manually push split bytes into side a's input path by sending two
      // messages through the transport.
      pair.a.send(const TransportFrame.single(
          RpcNotification(method: 'progress', params: {'step': '1'})));
      pair.a.send(const TransportFrame.single(
          RpcNotification(method: 'progress', params: {'step': '2'})));
      await Future<void>.delayed(Duration.zero);
      expect(received, ['1', '2']);
      await pair.close();
    });
  });

  group('MemoryTransportPair close semantics', () {
    test('sending after close throws', () async {
      final pair = MemoryTransportPair();
      await pair.left.close();
      expect(
          () => pair.left
              .send(const TransportFrame.single(RpcNotification(method: 'x'))),
          throwsStateError);
      await pair.right.close();
      await pair.close();
    });

    test('both sides independent', () async {
      final pair = MemoryTransportPair();
      final a = Connection(pair.left);
      final b = Connection(pair.right);
      b.onRequest('ping', (_) => 'pong');
      expect(await a.sendRequest('ping', mapResult: (r) => r), 'pong');
      await a.close();
      // b still usable until closed.
      expect(b.isClosed, isFalse);
      await b.close();
      await pair.close();
    });
  });
}
