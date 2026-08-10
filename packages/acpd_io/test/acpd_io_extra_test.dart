import 'dart:io';

import 'package:test/test.dart';
import 'package:acpd/acpd.dart';
import 'package:acpd_io/acpd_io.dart';

void main() {
  group('LineDirection', () {
    test('has outbound and inbound values', () {
      expect(LineDirection.values.length, 2);
      expect(LineDirection.values, contains(LineDirection.outbound));
      expect(LineDirection.values, contains(LineDirection.inbound));
    });
  });

  group('AcpAgentConfig', () {
    test('constructs with required fields', () {
      const cfg = AcpAgentConfig(command: '/bin/echo');
      expect(cfg.command, '/bin/echo');
      expect(cfg.args, isEmpty);
      expect(cfg.env, isEmpty);
      expect(cfg.workingDirectory, isNull);
    });

    test('constructs with all fields', () {
      const cfg = AcpAgentConfig(
        command: '/bin/sh',
        args: ['-c', 'exit 0'],
        env: {'FOO': 'bar'},
        workingDirectory: '/tmp',
      );
      expect(cfg.args, ['-c', 'exit 0']);
      expect(cfg.env['FOO'], 'bar');
      expect(cfg.workingDirectory, '/tmp');
    });
  });

  group('LineBufferedCodec edge cases', () {
    test('empty lines are skipped', () {
      final codec = LineBufferedCodec();
      final msgs = <RpcMessage>[];
      codec.frames.expand((frame) => frame.messages).listen(msgs.add);
      codec.add(
          '{"jsonrpc":"2.0","method":"a"}\n\n{"jsonrpc":"2.0","method":"b"}\n'
              .codeUnits);
      expect(msgs.length, 2);
      codec.close();
    });

    test('malformed line emits error', () {
      final codec = LineBufferedCodec();
      final frames = <TransportFrame>[];
      codec.frames.listen(frames.add);
      codec.add('not json\n'.codeUnits);
      expect(frames.single, isA<MalformedTransportFrame>());
      codec.close();
    });

    test('carriage returns tolerated', () {
      final codec = LineBufferedCodec();
      final msgs = <RpcMessage>[];
      codec.frames.expand((frame) => frame.messages).listen(msgs.add);
      codec.add('{"jsonrpc":"2.0","method":"x"}\r\n'.codeUnits);
      expect(msgs.length, 1);
      codec.close();
    });
  });
  group('AcpAgent process lifecycle', () {
    test('spawns sleep and kill terminates it', () async {
      final agent = await AcpAgent.start(_fixtureConfig(['sleep', '30']));
      expect(agent.pid, greaterThan(0));
      final killed = await agent.kill();
      expect(killed, isTrue);
      await agent.exitCode;
      await agent.close();
    });

    test('close returns an exit code', () async {
      final agent = await AcpAgent.start(_fixtureConfig(['stdout', 'hi']));
      final code = await agent.close();
      expect(code, isA<int>());
    });

    test('kill terminates descendants as well as the direct child', () async {
      if (Platform.isWindows) return;
      final agent = await AcpAgent.start(const AcpAgentConfig(
        command: '/bin/sh',
        args: <String>[
          '-c',
          r'sleep 30 & child=$!; echo $child >&2; wait $child',
        ],
      ));
      final childPid = int.parse(await agent.stderr.first);

      expect(await agent.kill(), isTrue);
      await agent.exitCode;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final probe = await Process.run(
        'ps',
        <String>['-p', '$childPid'],
        runInShell: false,
      );

      expect(probe.exitCode, isNot(0));
      await agent.close();
    });
  });
}

AcpAgentConfig _fixtureConfig(List<String> arguments) => AcpAgentConfig(
      command: Platform.resolvedExecutable,
      args: ['run', 'test/fixtures/process_fixture.dart', ...arguments],
      workingDirectory: Directory.current.path,
    );
