import 'dart:convert';

import 'package:test/test.dart';
import 'package:acpd/acpd.dart';

/// Focused contract tests for the hardened JSON-RPC envelope and the
/// recoverable [decodeLine] classification. Each test pins a concrete
/// schema/runtime invariant drawn from JSON-RPC 2.0 and the rust-sdk
/// transport-actor parse rules.
void main() {
  group('RpcResponse result:null support', () {
    test('deserializes an explicit result:null success', () {
      final msg = RpcMessage.fromJson(
          jsonDecode('{"jsonrpc":"2.0","id":1,"result":null}'));
      expect(msg, isA<RpcResponse>());
      final r = msg as RpcResponse;
      expect(r.isError, isFalse);
      expect(r.result, isNull);
      expect(r.error, isNull);
    });

    test('withExplicitNullResult round-trips result:null on the wire', () {
      const r = RpcResponse.withExplicitNullResult(id: 7);
      final json = r.toJson();
      expect(json['result'], isNull);
      expect(json.containsKey('error'), isFalse);
      // Re-serialize to a line and parse back.
      final restored = RpcMessage.fromJson(jsonDecode(r.toLine().trim()));
      expect(restored, isA<RpcResponse>());
      expect((restored as RpcResponse).result, isNull);
      expect(restored.isError, isFalse);
    });

    test('rejects a response carrying both result and error', () {
      expect(
        () => RpcMessage.fromJson(jsonDecode(
            '{"jsonrpc":"2.0","id":1,"result":{},"error":{"code":-1,"message":"x"}}')),
        throwsFormatException,
      );
    });

    test('rejects a non-object error member, even beside a result', () {
      for (final wire in [
        {'jsonrpc': '2.0', 'id': 1, 'error': null},
        {'jsonrpc': '2.0', 'id': 1, 'error': 'bad'},
        {'jsonrpc': '2.0', 'id': 1, 'result': {}, 'error': null},
      ]) {
        expect(() => RpcMessage.fromJson(wire), throwsFormatException);
      }
    });

    test('error response with null result is still an error', () {
      final msg = RpcMessage.fromJson(jsonDecode(
          '{"jsonrpc":"2.0","id":1,"error":{"code":-32600,"message":"bad"}}'));
      expect((msg as RpcResponse).isError, isTrue);
      expect(msg.error?.code, -32600);
    });
  });

  group('envelope invariants', () {
    test('requires jsonrpc == "2.0"', () {
      expect(
        () => RpcMessage.fromJson({'jsonrpc': '1.0', 'id': 1, 'method': 'x'}),
        throwsFormatException,
      );
      expect(
        () => RpcMessage.fromJson({'id': 1, 'method': 'x'}),
        throwsFormatException,
      );
    });

    test('rejects a non-string method', () {
      expect(
        () => RpcMessage.fromJson({'jsonrpc': '2.0', 'id': 1, 'method': 5}),
        throwsFormatException,
      );
    });

    test('rejects an invalid id (bool, double, array, object)', () {
      for (final id in [
        true,
        1.5,
        [1],
        {'a': 1}
      ]) {
        expect(
          () =>
              RpcMessage.fromJson({'jsonrpc': '2.0', 'id': id, 'method': 'x'}),
          throwsFormatException,
          reason: 'id $id should be rejected',
        );
      }
    });

    test('accepts valid ids: string, integer, null', () {
      expect(
          RpcMessage.fromJson({'jsonrpc': '2.0', 'id': 'abc', 'method': 'x'}),
          isA<RpcRequest>());
      expect(RpcMessage.fromJson({'jsonrpc': '2.0', 'id': 42, 'method': 'x'}),
          isA<RpcRequest>());
      expect(RpcMessage.fromJson({'jsonrpc': '2.0', 'id': null, 'method': 'x'}),
          isA<RpcRequest>());
    });

    test('rejects scalar params (non array/object/null)', () {
      expect(
        () => RpcMessage.fromJson(
            {'jsonrpc': '2.0', 'id': 1, 'method': 'x', 'params': 5}),
        throwsFormatException,
      );
    });

    test('accepts array and object params', () {
      expect(
          RpcMessage.fromJson({
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'x',
            'params': [1]
          }),
          isA<RpcRequest>());
      expect(
          RpcMessage.fromJson(
              {'jsonrpc': '2.0', 'id': 1, 'method': 'x', 'params': {}}),
          isA<RpcRequest>());
    });
  });

  group('TransportFrame classification', () {
    test('valid message becomes a single frame', () {
      final frame = decodeFrame('{"jsonrpc":"2.0","id":1,"method":"ping"}');
      expect(frame, isA<SingleTransportFrame>());
      final message = (frame as SingleTransportFrame).message as RpcRequest;
      expect(message.method, 'ping');
    });

    test('invalid JSON → parse-error (-32700)', () {
      final frame = decodeFrame('{not json') as MalformedTransportFrame;
      expect(frame.error.code, ErrorCode.parseError.code);
      expect(frame.responseOnlyShape, isFalse);
      expect(frame.recoverableId, isNull);
    });

    test('valid JSON, invalid envelope (bare scalar) → invalid-request', () {
      final frame = decodeFrame('17') as MalformedTransportFrame;
      expect(frame.error.code, ErrorCode.invalidRequest.code);
      expect(frame.responseOnlyShape, isFalse);
      expect(frame.recoverableId, isNull);
    });

    test('valid JSON, invalid envelope (missing jsonrpc) → invalid-request',
        () {
      final frame =
          decodeFrame('{"id":1,"method":"x"}') as MalformedTransportFrame;
      expect(frame.error.code, ErrorCode.invalidRequest.code);
    });

    test('a bare success response is a valid message (result present)', () {
      final frame =
          decodeFrame('{"jsonrpc":"2.0","id":1,"result":{"ok":true}}');
      expect(frame, isA<SingleTransportFrame>());
    });

    test('a bare error response is a valid message', () {
      final frame = decodeFrame(
              '{"jsonrpc":"2.0","id":1,"error":{"code":-1,"message":"x"}}')
          as SingleTransportFrame;
      expect((frame.message as RpcResponse).isError, isTrue);
    });

    test('response-only malformed shape (result+error) → suppressed failure',
        () {
      final frame = decodeFrame(
              '{"jsonrpc":"2.0","id":1,"result":null,"error":{"code":-1,"message":"x"}}')
          as MalformedTransportFrame;
      expect(frame.responseOnlyShape, isTrue);
    });

    test(
        'call-shaped malformed (missing jsonrpc, has method+id) → recoverable id',
        () {
      final frame =
          decodeFrame('{"id":7,"method":"x"}') as MalformedTransportFrame;
      expect(frame.responseOnlyShape, isFalse);
      expect(frame.recoverableId, 7);
    });

    test('call-shaped malformed with null id → recoverable id null', () {
      // Non-string method makes this invalid-request despite having method+id.
      final frame = decodeFrame('{"jsonrpc":"2.0","id":null,"method":5}')
          as MalformedTransportFrame;
      expect(frame.responseOnlyShape, isFalse);
      expect(frame.recoverableId, isNull);
    });

    test('call-shaped malformed with invalid id → no recoverable id', () {
      final frame =
          decodeFrame('{"id":1.5,"method":"x"}') as MalformedTransportFrame;
      expect(frame.recoverableId, isNull); // fractional id is not recoverable
    });
  });
}
