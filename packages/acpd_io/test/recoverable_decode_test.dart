import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';
import 'package:acpd/acpd.dart';
import 'package:acpd_io/acpd_io.dart';

/// A controllable byte input + capturing output sink for driving a
/// [StdioTransport] without a real process.
class _ByteChannel {
  final _input = StreamController<List<int>>();
  final List<List<int>> written = [];

  Stream<List<int>> get input => _input.stream;
  void Function(List<int>) get writeOutput => written.add;
  void emit(List<int> bytes) => _input.add(bytes);
  Future<void> close() => _input.close();
}

void main() {
  group('LineBufferedCodec incremental UTF-8', () {
    test('multibyte code point split across byte chunks decodes intact', () {
      final codec = LineBufferedCodec();
      final msgs = <RpcMessage>[];
      codec.frames.expand((frame) => frame.messages).listen(msgs.add);
      // 'héllo' with é = 0xC3 0xA9. Split the é across two add() calls.
      final full = utf8.encode('{"jsonrpc":"2.0","method":"héllo"}\n');
      final splitAt = full.indexOf(0xC3);
      codec.add(full.sublist(0, splitAt)); // ...up to 0xC3
      expect(msgs, isEmpty); // incomplete line held
      codec.add(full.sublist(splitAt)); // 0xC3 0xA9 + rest + \n
      expect(msgs.length, 1);
      expect((msgs.first as RpcNotification).method, 'héllo');
      codec.close();
    });

    test('malformed UTF-8 sequence produces a parse-error frame, not a message',
        () {
      final codec = LineBufferedCodec();
      final frames = <TransportFrame>[];
      codec.frames.listen(frames.add);
      // 0xFF is an invalid UTF-8 leading byte.
      codec.add([...utf8.encode('line '), 0xFF, 0x0A]);
      expect(frames.length, 1);
      final malformed = frames.first as MalformedTransportFrame;
      expect(malformed.error.code, ErrorCode.parseError.code);
      codec.close();
    });
  });
  group('LineBufferedCodec bounded lines', () {
    test(
        'a line over the ceiling emits one parse-error and recovers at '
        'newline', () {
      // Limit large enough for the valid follow-up line (32 bytes) but not the
      // oversized first line (~63 bytes).
      final codec = LineBufferedCodec(maxLineBytes: 40);
      final frames = <TransportFrame>[];
      codec.frames.listen(frames.add);
      final big = 'x' * 50;
      codec.add(
          utf8.encode('{"method":"$big"}\n{"jsonrpc":"2.0","method":"ok"}\n'));
      final failures = frames.whereType<MalformedTransportFrame>().toList();
      final messages = frames.expand((f) => f.messages).toList();
      expect(failures.length, 1);
      expect(failures.first.error.code, ErrorCode.parseError.code);
      expect(messages.length, 1);
      expect((messages.first as RpcNotification).method, 'ok');
      codec.close();
    });

    test('a valid line just under the ceiling decodes normally', () {
      final codec = LineBufferedCodec(maxLineBytes: 100);
      final frames = <TransportFrame>[];
      codec.frames.listen(frames.add);
      codec.add(utf8.encode('{"jsonrpc":"2.0","method":"ok"}\n'));
      expect(frames.whereType<SingleTransportFrame>().length, 1);
      expect(frames.whereType<MalformedTransportFrame>().length, 0);
      codec.close();
    });

    test('accepts a valid line exactly at the byte ceiling', () {
      final line = utf8.encode('{"jsonrpc":"2.0","method":"ok"}');
      final codec = LineBufferedCodec(maxLineBytes: line.length);
      final frames = <TransportFrame>[];
      codec.frames.listen(frames.add);

      codec.add([...line, 0x0A]);

      expect(frames, hasLength(1));
      expect(frames.single, isA<SingleTransportFrame>());
      codec.close();
    });

    test('rejects a non-positive byte ceiling', () {
      expect(() => LineBufferedCodec(maxLineBytes: 0), throwsArgumentError);
      expect(() => LineBufferedCodec(maxLineBytes: -1), throwsArgumentError);
    });
  });

  group('StdioTransport framed decode', () {
    test('implements Transport', () {
      final ch = _ByteChannel();
      final t = StdioTransport(
        input: ch.input,
        writeOutput: ch.writeOutput,
        onClose: () async {},
      );
      expect(t, isA<Transport>());
      t.close();
    });

    test('valid and malformed values share the framed incoming stream',
        () async {
      final ch = _ByteChannel();
      final t = StdioTransport(
        input: ch.input,
        writeOutput: ch.writeOutput,
        onClose: () async {},
      );
      final incoming = <TransportFrame>[];
      t.incoming.listen(incoming.add);

      ch.emit(utf8.encode('{"jsonrpc":"2.0","method":"good"}\n'));
      ch.emit(utf8.encode('NOT JSON\n'));
      await Future<void>.delayed(Duration.zero);

      expect(incoming.length, 2);
      final valid = incoming.first as SingleTransportFrame;
      expect((valid.message as RpcNotification).method, 'good');
      final malformed = incoming.last as MalformedTransportFrame;
      expect(malformed.error.code, ErrorCode.parseError.code);

      await ch.close();
      await t.close();
    });
  });

  group('Connection recoverable decode end-to-end', () {
    test('malformed line yields a parse-error reply with id null, no teardown',
        () async {
      final ch = _ByteChannel();
      final outputs = <List<int>>[];
      final tx = StdioTransport(
        input: ch.input,
        writeOutput: outputs.add,
        onClose: () async {},
      );
      final conn = Connection(tx);

      ch.emit(utf8.encode('{not json\n'));
      // Also send a valid request afterward to prove no teardown.
      ch.emit(utf8.encode('{"jsonrpc":"2.0","id":5,"method":"ping"}\n'));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // The connection should have sent an error response (id null,
      // parse-error) for the malformed line. It is NOT a handler for "ping",
      // so ping gets method-not-found; both prove the connection survived.
      final sentLines = outputs.map((b) => utf8.decode(b)).join();
      expect(sentLines, contains('"code":-32700'));
      expect(sentLines, contains('"id":null'));
      expect(conn.isClosed, isFalse);

      await conn.close();
      await tx.close();
      await ch.close();
    });

    test('response-only-shape malformed line yields no reply', () async {
      final ch = _ByteChannel();
      final outputs = <List<int>>[];
      final tx = StdioTransport(
        input: ch.input,
        writeOutput: outputs.add,
        onClose: () async {},
      );
      final conn = Connection(tx);

      // A response-shaped malformed object: result+error both present.
      ch.emit(utf8.encode(
          '{"jsonrpc":"2.0","id":1,"result":null,"error":{"code":-1,"message":"x"}}\n'));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(outputs, isEmpty); // suppressed: no error reply
      expect(conn.isClosed, isFalse);

      await conn.close();
      await tx.close();
      await ch.close();
    });

    test('call-shaped malformed line echoes recoverable id', () async {
      final ch = _ByteChannel();
      final outputs = <List<int>>[];
      final tx = StdioTransport(
        input: ch.input,
        writeOutput: outputs.add,
        onClose: () async {},
      );
      final conn = Connection(tx);

      // Missing jsonrpc → invalid-request; has method+id so it is call-shaped
      // and the recoverable id (42) is echoed in the error response.
      ch.emit(utf8.encode('{"id":42,"method":"x"}\n'));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final sentLines = outputs.map((b) => utf8.decode(b)).join();
      expect(sentLines, contains('"code":-32600'));
      expect(sentLines, contains('"id":42'));

      await conn.close();
      await tx.close();
      await ch.close();
    });
  });
}
