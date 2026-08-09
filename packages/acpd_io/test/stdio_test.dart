import 'dart:async';
import 'dart:convert';
import 'package:test/test.dart';
import 'package:acpd/acpd.dart';
import 'package:acpd_io/acpd_io.dart';

void main() {
  group('LineBufferedCodec', () {
    test('decodes a single complete line', () {
      final codec = LineBufferedCodec();
      final msgs = <RpcMessage>[];
      codec.frames.expand((frame) => frame.messages).listen(msgs.add);
      codec.add(utf8.encode(
          '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}\n'));
      expect(msgs.length, 1);
      expect(msgs.first, isA<RpcRequest>());
      expect((msgs.first as RpcRequest).method, 'initialize');
      codec.close();
    });

    test('buffers partial lines across chunks', () {
      final codec = LineBufferedCodec();
      final msgs = <RpcMessage>[];
      codec.frames.expand((frame) => frame.messages).listen(msgs.add);
      codec.add(utf8.encode('{"jsonrpc":"2.0","id":1,"meth'));
      expect(msgs.length, 0);
      codec.add(utf8.encode('od":"x"}\n'));
      expect(msgs.length, 1);
      codec.close();
    });

    test('decodes multiple lines in one chunk', () {
      final codec = LineBufferedCodec();
      final msgs = <RpcMessage>[];
      codec.frames.expand((frame) => frame.messages).listen(msgs.add);
      codec.add(utf8.encode(
          '{"jsonrpc":"2.0","method":"a"}\n{"jsonrpc":"2.0","method":"b"}\n'));
      expect(msgs.length, 2);
      codec.close();
    });

    test('flushes trailing partial line on close', () {
      final codec = LineBufferedCodec();
      final msgs = <RpcMessage>[];
      codec.frames.expand((frame) => frame.messages).listen(msgs.add);
      codec.add(utf8.encode('{"jsonrpc":"2.0","method":"tail"}'));
      expect(msgs.length, 0);
      codec.close();
      expect(msgs.length, 1);
    });
  });

  group('StdioTransport', () {
    test('round-trips messages through byte streams', () async {
      final inA = StreamController<List<int>>.broadcast();
      final inB = StreamController<List<int>>.broadcast();
      final outA = StreamController<List<int>>.broadcast();
      final outB = StreamController<List<int>>.broadcast();

      final a = StdioTransport(
        name: 'a',
        input: inA.stream,
        writeOutput: outA.add,
        onClose: () async {},
      );
      final b = StdioTransport(
        name: 'b',
        input: inB.stream,
        writeOutput: outB.add,
        onClose: () async {},
      );

      // Cross-connect: a's output feeds b's input and vice versa.
      outA.stream.listen(inB.add);
      outB.stream.listen(inA.add);

      final connA = Connection(a);
      final connB = Connection(b);
      connB.onRequest('echo', (params) => {'ok': true});

      final result = await connA.sendRequest<Map<String, Object?>>(
        'echo',
        params: null,
        mapResult: (r) => r! as Map<String, Object?>,
      );
      expect(result['ok'], true);

      await connA.close();
      await connB.close();
      await inA.close();
      await inB.close();
      await outA.close();
      await outB.close();
    });
  });
}
