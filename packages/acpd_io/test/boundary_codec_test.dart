import 'dart:convert';
import 'package:test/test.dart';
import 'package:acpd/acpd.dart';
import 'dart:async';
import 'package:acpd_io/acpd_io.dart';

void main() {
  group('LineBufferedCodec boundary', () {
    test('huge single line decodes correctly', () {
      final codec = LineBufferedCodec();
      final msgs = <RpcMessage>[];
      codec.frames.expand((frame) => frame.messages).listen(msgs.add);
      // Build a large valid JSON-RPC notification.
      final bigText = 'x' * 50000;
      final line =
          '{"jsonrpc":"2.0","method":"big","params":{"text":"$bigText"}}\n';
      codec.add(utf8.encode(line));
      expect(msgs.length, 1);
      expect((msgs.first as RpcNotification).method, 'big');
      codec.close();
    });

    test('partial data then close flushes trailing line', () {
      final codec = LineBufferedCodec();
      final msgs = <RpcMessage>[];
      codec.frames.expand((frame) => frame.messages).listen(msgs.add);
      codec.add(utf8.encode('{"jsonrpc":"2.0","method":"tail"}'));
      expect(msgs, isEmpty);
      codec.close();
      expect(msgs.length, 1);
    });

    test('multiple lines in one byte chunk with no trailing newline', () {
      final codec = LineBufferedCodec();
      final msgs = <RpcMessage>[];
      codec.frames.expand((frame) => frame.messages).listen(msgs.add);
      codec.add(utf8.encode(
          '{"jsonrpc":"2.0","method":"a"}\n{"jsonrpc":"2.0","method":"b"}'));
      expect(msgs.length, 1);
      codec.add(utf8.encode('\n'));
      expect(msgs.length, 2);
      codec.close();
    });

    test('mixed valid and invalid lines', () {
      final codec = LineBufferedCodec();
      final msgs = <RpcMessage>[];
      final malformed = <MalformedTransportFrame>[];
      codec.frames.listen((frame) {
        msgs.addAll(frame.messages);
        if (frame is MalformedTransportFrame) malformed.add(frame);
      });
      codec.add(utf8.encode(
          '{"jsonrpc":"2.0","method":"good"}\nNOT JSON\n{"jsonrpc":"2.0","method":"also"}\n'));
      expect(msgs.length, 2);
      expect(malformed.length, 1);
      codec.close();
    });

    test('empty input produces no messages', () {
      final codec = LineBufferedCodec();
      final msgs = <RpcMessage>[];
      codec.frames.expand((frame) => frame.messages).listen(msgs.add);
      codec.add(<int>[]);
      expect(msgs, isEmpty);
      codec.close();
      expect(msgs, isEmpty);
    });

    test('only newlines produce no messages', () {
      final codec = LineBufferedCodec();
      final msgs = <RpcMessage>[];
      codec.frames.expand((frame) => frame.messages).listen(msgs.add);
      codec.add(utf8.encode('\n\n\n'));
      expect(msgs, isEmpty);
      codec.close();
    });
  });

  group('StdioTransport boundary', () {
    test('sending after close throws StateError', () async {
      final ctrl = StreamController<List<int>>.broadcast();
      final transport = StdioTransport(
        input: ctrl.stream,
        writeOutput: (_) {},
        onClose: () async {},
      );
      await transport.close();
      expect(
          () => transport
              .send(const TransportFrame.single(RpcNotification(method: 'x'))),
          throwsStateError);
      await ctrl.close();
    });

    test('input stream closing completes incoming', () async {
      final ctrl = StreamController<List<int>>.broadcast();
      final transport = StdioTransport(
        input: ctrl.stream,
        writeOutput: (_) {},
        onClose: () async {},
      );
      var done = false;
      transport.incoming.listen(null, onDone: () => done = true);
      await ctrl.close();
      await Future<void>.delayed(Duration.zero);
      expect(done, isTrue);
      await transport.close();
    });
  });
}
