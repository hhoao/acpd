import 'dart:async';

import 'package:test/test.dart';
import 'package:acpd/acpd.dart';
import 'support/acpd_test_support.dart';

/// A [Transport] whose [send] always throws, while [incoming] stays open.
///
/// Used to prove that internally-generated replies (and the [Connection]'s
/// send-failure cleanup) never leak an unhandled asynchronous error and never
/// strand a pending request — even when the write side of a transport is dead
/// before the [Connection] itself has observed a close.
class _SendFailingTransport implements Transport {
  _SendFailingTransport(this._incoming, {this.onSend});

  final StreamController<TransportFrame> _incoming;
  final void Function()? onSend;

  @override
  Stream<TransportFrame> get incoming => _incoming.stream;

  @override
  void send(TransportFrame frame) {
    onSend?.call();
    throw StateError('send failed');
  }

  @override
  Future<void> close() async => _incoming.close();
}

void main() {
  group('cancellation contract', () {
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

    test(
        '\$/cancel_request never gets a reply; the original request still '
        'receives its late result', () async {
      // A handler that ignores cancellation: if the agent replied to the
      // *notification* (the old, non-compliant behaviour) a response would
      // appear here before the handler finishes.
      final release = Completer<void>();
      agent.onCancellableRequest('long', (_, c) async {
        await release.future; // non-cooperative: ignores cancellation
        return 'late';
      });

      final sentByAgent = <RpcMessage>[];
      final sub = pair.left.incoming.listen(
        (frame) => sentByAgent.addAll(frame.messages),
      );

      final request = client.sendRequest('long', mapResult: (r) => r);
      await Future<void>.delayed(Duration.zero);

      // Cancel via the protocol notification directly (no local reject), so the
      // wire behaviour is fully observable.
      client.notify(r'$/cancel_request', params: {'requestId': 1});
      await Future<void>.delayed(const Duration(milliseconds: 15));

      // No reply must exist yet: the notification is unanswered and the handler
      // has not finished.
      expect(sentByAgent.whereType<RpcResponse>(), isEmpty);

      release.complete();
      // The cancelled-but-ignored request still receives its result on the wire
      // — cancellation never suppresses the response to the original request.
      expect(await request, 'late');

      final responses = sentByAgent.whereType<RpcResponse>().toList();
      expect(responses, hasLength(1));
      expect(responses.single.id, 1);
      expect(responses.single.error, isNull);

      await sub.cancel();
    });

    test(
        'a cooperative handler answers the original request with '
        'requestCancelled and never replies to the notification', () async {
      final started = Completer<void>();
      agent.onCancellableRequest('long', (_, c) async {
        started.complete();
        await c.whenCancelled;
        throw RpcError.fromCode(ErrorCode.requestCancelled);
      });

      final sentByAgent = <RpcMessage>[];
      final sub = pair.left.incoming.listen(
        (frame) => sentByAgent.addAll(frame.messages),
      );

      final request = client.sendRequest('long', mapResult: (r) => r);
      await started.future;

      // Cancel via the protocol notification directly so the response is
      // observable on the request future itself.
      client.notify(r'$/cancel_request', params: {'requestId': 1});

      await expectLater(
        request,
        throwsA(isA<RpcError>()
            .having((e) => e.code, 'code', ErrorCode.requestCancelled.code)),
      );

      final responses = sentByAgent.whereType<RpcResponse>().toList();
      expect(responses, hasLength(1));
      expect(responses.single.id, 1);
      expect(responses.single.error?.code, ErrorCode.requestCancelled.code);

      await sub.cancel();
    });

    test('malformed/unknown cancel params are ignored without a reply',
        () async {
      final sentByAgent = <RpcMessage>[];
      final sub = pair.left.incoming.listen(
        (frame) => sentByAgent.addAll(frame.messages),
      );

      // Non-object params.
      pair.left.send(
        const TransportFrame.single(
          RpcNotification(method: r'$/cancel_request', params: 'nope'),
        ),
      );
      // Missing requestId.
      client.notify(r'$/cancel_request', params: {'unrelated': 1});
      // Unknown request id.
      client.notify(r'$/cancel_request', params: {'requestId': 999});
      await Future<void>.delayed(const Duration(milliseconds: 15));

      expect(sentByAgent, isEmpty);
      expect(agent.isClosed, isFalse);

      await sub.cancel();
    });
  });

  group('send failure safety', () {
    test(
        'sendRequest does not leak a pending entry when the transport '
        'rejects the send', () async {
      final incoming = StreamController<TransportFrame>.broadcast();
      final transport = _SendFailingTransport(incoming);
      final conn = Connection(transport);

      // A timeout is set: if the pending entry leaked, the timer would later
      // complete an unawaited completer and surface an unhandled error.
      expect(
        () => conn.sendRequest(
          'x',
          mapResult: (r) => r,
          timeout: const Duration(milliseconds: 30),
        ),
        throwsA(isA<StateError>()),
      );

      // Pump past the timeout window; a leaked timer would fire here.
      await Future<void>.delayed(const Duration(milliseconds: 60));

      await conn.close();
    });

    test(
        'a reply sent on a failing transport does not leak an unhandled '
        'error', () async {
      final incoming = StreamController<TransportFrame>.broadcast();
      var repliesAttempted = 0;
      final transport = _SendFailingTransport(
        incoming,
        onSend: () => repliesAttempted++,
      );
      final conn = Connection(transport);
      conn.onRequest('m', (_) => 'ok');

      // Deliver a request; the handler will try to reply on the dead transport.
      incoming.add(
        const TransportFrame.single(RpcRequest(id: 1, method: 'm')),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(repliesAttempted, greaterThan(0));
      await conn.close();
    });
  });

  group('observable connection failures', () {
    test('request handler failures are reported without leaking remotely',
        () async {
      final pair = MemoryTransportPair();
      final client = Connection(pair.left);
      final agent = Connection(pair.right);
      addTearDown(client.close);
      addTearDown(agent.close);
      addTearDown(pair.close);
      agent.onRequest('boom', (_) => throw StateError('private detail'));
      final localFailure = agent.errors.first;

      await expectLater(
        client.sendRequest<Object?>('boom', mapResult: (value) => value),
        throwsA(
          isA<RpcError>()
              .having(
                (error) => error.code,
                'code',
                ErrorCode.internalError.code,
              )
              .having(
                (error) => error.message,
                'message',
                isNot(contains('private detail')),
              ),
        ),
      );
      final failure = await localFailure;
      expect(failure.error, isA<StateError>());
      expect(failure.method, 'boom');
      expect(failure.fatal, isFalse);
    });

    test('notification and transport failures are emitted with severity',
        () async {
      final incoming = StreamController<TransportFrame>.broadcast();
      final transport = _PassthroughTransport(incoming);
      final connection = Connection(transport);
      connection.onNotification('notice', (_) {
        throw StateError('notification failed');
      });
      final failures = StreamIterator<ConnectionFailure>(connection.errors);
      addTearDown(failures.cancel);
      addTearDown(connection.close);

      incoming.add(
        const TransportFrame.single(RpcNotification(method: 'notice')),
      );
      expect(await failures.moveNext(), isTrue);
      expect(failures.current.method, 'notice');
      expect(failures.current.fatal, isFalse);

      incoming.addError(StateError('transport failed'));
      expect(await failures.moveNext(), isTrue);
      expect(failures.current.method, isNull);
      expect(failures.current.fatal, isTrue);
    });
  });

  test('outgoing params accept only object, array, or null', () async {
    final pair = MemoryTransportPair();
    final connection = Connection(pair.left);
    addTearDown(connection.close);
    addTearDown(pair.close);

    expect(
      () => connection.sendRequest<Object?>(
        'invalid',
        params: 'scalar',
        mapResult: (value) => value,
      ),
      throwsFormatException,
    );
    expect(
      () => connection.notify('invalid', params: true),
      throwsFormatException,
    );
  });

  group('role connection lifecycle', () {
    test('AcpConnection.closed completes when awaited after close', () async {
      final pair = MemoryTransportPair();
      final conn = AgentRole().connect(pair.right);
      await conn.close();

      // Broadcast streams do not replay their single event, so the naive
      // `onClose.first` throws "No element" once already closed.
      await conn.closed;

      await pair.close();
    });

    test('AcpConnection.closed completes when awaited before close', () async {
      final pair = MemoryTransportPair();
      final conn = ClientRole().connect(pair.left);
      var closed = false;
      final f = conn.closed.then((_) => closed = true);
      await conn.close();
      await f;
      expect(closed, isTrue);
      await pair.close();
    });
  });
}

class _PassthroughTransport implements Transport {
  _PassthroughTransport(this._incoming);

  final StreamController<TransportFrame> _incoming;

  @override
  Stream<TransportFrame> get incoming => _incoming.stream;

  @override
  void send(TransportFrame frame) {}

  @override
  Future<void> close() async {
    if (!_incoming.isClosed) await _incoming.close();
  }
}
