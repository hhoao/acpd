import 'dart:async';

import 'package:acpd/acpd.dart';
import 'support/acpd_test_support.dart';
import 'package:test/test.dart';

void main() {
  test('frame decoding preserves batch order and malformed entries', () {
    final frame = decodeFrame('''[
      {"jsonrpc":"2.0","id":1,"method":"echo"},
      17,
      {"jsonrpc":"2.0","method":"note"}
    ]''') as BatchTransportFrame;

    expect(frame.batch.entries, hasLength(3));
    expect(frame.batch.entries[0], isA<MessageBatchEntry>());
    expect(frame.batch.entries[1], isA<MalformedBatchEntry>());
    expect(frame.batch.entries[2], isA<MessageBatchEntry>());
    expect(decodeFrame(frame.toWire()), isA<BatchTransportFrame>());
  });

  test('mixed batch produces one grouped response after trailing notification',
      () async {
    final pair = MemoryTransportPair();
    final agent = Connection(pair.right);
    final notificationRelease = Completer<void>();
    agent.onRequest('echo', (params) => <String, Object?>{'value': params});
    agent.onNotification('note', (_) => notificationRelease.future);

    final response = Completer<TransportFrame>();
    final sub = pair.left.incoming.listen((frame) {
      if (!response.isCompleted) response.complete(frame);
    });
    pair.left.send(
      TransportFrame.batch(
        TransportBatch(<TransportBatchEntry>[
          const MessageBatchEntry(
            RpcRequest(
              id: 1,
              method: 'echo',
              params: <String, Object?>{'value': 'ok'},
            ),
          ),
          const MessageBatchEntry(RpcNotification(method: 'note')),
          const MalformedBatchEntry(
            raw: 17,
            error: RpcError(code: -32600, message: 'Invalid Request'),
          ),
          const MalformedBatchEntry(
            raw: <String, Object?>{
              'jsonrpc': '2.0',
              'id': 9,
              'result': null,
              'error': <String, Object?>{
                'code': -1,
                'message': 'invalid response',
              },
            },
            error: RpcError(code: -32600, message: 'Invalid Request'),
            responseOnlyShape: true,
          ),
        ]),
      ),
    );

    await Future<void>.delayed(Duration.zero);
    expect(response.isCompleted, isFalse);
    notificationRelease.complete();
    final grouped = await response.future as BatchTransportFrame;
    final messages = grouped.messages.whereType<RpcResponse>().toList();
    expect(messages, hasLength(2));
    expect(messages[0].id, 1);
    expect(
      messages[0].result,
      <String, Object?>{
        'value': <String, Object?>{'value': 'ok'},
      },
    );
    expect(messages[1].id, isNull);
    expect(messages[1].error?.code, ErrorCode.invalidRequest.code);

    await sub.cancel();
    await agent.close();
    await pair.close();
  });

  test('notification-only batch emits no response', () async {
    final pair = MemoryTransportPair();
    final agent = Connection(pair.right);
    var count = 0;
    agent.onNotification('note', (_) => count++);
    final outbound = <TransportFrame>[];
    final sub = pair.left.incoming.listen(outbound.add);

    pair.left.send(
      TransportFrame.batch(
        TransportBatch.fromMessages(const <RpcMessage>[
          RpcNotification(method: 'note'),
          RpcNotification(method: 'note'),
        ]),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(count, 2);
    expect(outbound, isEmpty);
    await sub.cancel();
    await agent.close();
    await pair.close();
  });

  test('empty batch receives one standalone invalid-request response',
      () async {
    final pair = MemoryTransportPair();
    final agent = Connection(pair.right);
    final response = pair.left.incoming.first;

    pair.left.send(decodeFrame('[]'));

    final frame = await response as SingleTransportFrame;
    final message = frame.message as RpcResponse;
    expect(message.id, isNull);
    expect(message.error?.code, ErrorCode.invalidRequest.code);
    await agent.close();
    await pair.close();
  });

  test('cancel sibling can stop an earlier request in the same batch',
      () async {
    final pair = MemoryTransportPair();
    final agent = Connection(pair.right);
    agent.onCancellableRequest('long', (_, cancellation) async {
      await cancellation.whenCancelled;
      throw RpcError.fromCode(ErrorCode.requestCancelled);
    });
    final response = pair.left.incoming.first;

    pair.left.send(
      TransportFrame.batch(
        TransportBatch.fromMessages(const <RpcMessage>[
          RpcRequest(id: 7, method: 'long'),
          RpcNotification(
            method: r'$/cancel_request',
            params: <String, Object?>{'requestId': 7},
          ),
        ]),
      ),
    );

    final frame = await response as BatchTransportFrame;
    final reply = frame.messages.single as RpcResponse;
    expect(reply.id, 7);
    expect(reply.error?.code, ErrorCode.requestCancelled.code);
    await agent.close();
    await pair.close();
  });

  test('response batch resolves independent pending requests by id', () async {
    final pair = MemoryTransportPair();
    final client = Connection(pair.left);
    final requests = <RpcRequest>[];
    final sub = pair.right.incoming.listen((frame) {
      requests.addAll(frame.messages.whereType<RpcRequest>());
      if (requests.length == 2) {
        pair.right.send(
          TransportFrame.batch(
            TransportBatch.fromMessages(<RpcMessage>[
              RpcResponse(id: requests[1].id, result: 'second'),
              RpcResponse(id: requests[0].id, result: 'first'),
            ]),
          ),
        );
      }
    });

    final first = client.sendRequest<String>('first',
        mapResult: (value) => value! as String);
    final second = client.sendRequest<String>('second',
        mapResult: (value) => value! as String);

    expect(await first, 'first');
    expect(await second, 'second');
    await sub.cancel();
    await client.close();
    await pair.close();
  });
}
