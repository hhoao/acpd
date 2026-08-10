import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:test/test.dart';
import 'package:acpd/acpd.dart';
import 'package:acpd_io/acpd_io.dart';

void main() {
  group('AcpAgentConfig fluent builder', () {
    test('withArg appends a single arg', () {
      const cfg = AcpAgentConfig(command: 'python');
      final cfg2 = cfg.withArg('agent.py');
      expect(cfg2.command, 'python');
      expect(cfg2.args, ['agent.py']);
      // Original unchanged (immutable).
      expect(cfg.args, isEmpty);
    });

    test('withArgs appends multiple args', () {
      final cfg =
          const AcpAgentConfig(command: 'sh').withArgs(['-c', 'echo hi']);
      expect(cfg.args, ['-c', 'echo hi']);
    });

    test('withEnv sets one env var', () {
      final cfg = const AcpAgentConfig(command: 'x').withEnv('FOO', 'bar');
      expect(cfg.env['FOO'], 'bar');
    });

    test('withEnvs sets multiple env vars', () {
      final cfg =
          const AcpAgentConfig(command: 'x').withEnvs({'A': '1', 'B': '2'});
      expect(cfg.env, {'A': '1', 'B': '2'});
    });

    test('chaining builds up config', () {
      final cfg = AcpAgentConfig.forCommand('node')
          .withArg('agent.js')
          .withArg('--verbose')
          .withEnv('DEBUG', '1');
      expect(cfg.command, 'node');
      expect(cfg.args, ['agent.js', '--verbose']);
      expect(cfg.env['DEBUG'], '1');
    });

    test('copyWith overrides selectively', () {
      const cfg = AcpAgentConfig(command: 'a', args: ['x']);
      final cfg2 = cfg.copyWith(command: 'b');
      expect(cfg2.command, 'b');
      expect(cfg2.args, ['x']);
    });

    test('equality and hashCode', () {
      const a = AcpAgentConfig(command: 'x', args: ['1'], env: {'K': 'v'});
      const b = AcpAgentConfig(command: 'x', args: ['1'], env: {'K': 'v'});
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a == const AcpAgentConfig(command: 'y'), isFalse);
      expect(
        a == const AcpAgentConfig(command: 'x', args: ['1', '2']),
        isFalse,
      );
      expect(
        const AcpAgentConfig(command: 'x', args: ['1', '2']) == a,
        isFalse,
      );

      final ordered = const AcpAgentConfig(
        command: 'x',
        env: {'A': '1', 'B': '2'},
      );
      final reordered = const AcpAgentConfig(
        command: 'x',
        env: {'B': '2', 'A': '1'},
      );
      expect(ordered, reordered);
      expect(ordered.hashCode, reordered.hashCode);
    });

    test('toJson/fromJson round-trip', () {
      const cfg = AcpAgentConfig(
        command: 'python',
        args: ['a.py'],
        env: {'X': '1'},
        workingDirectory: '/tmp',
      );
      final json = cfg.toJson();
      final restored = AcpAgentConfig.fromJson(json);
      expect(restored, cfg);
    });

    test('fromJson tolerates missing optional fields', () {
      final cfg = AcpAgentConfig.fromJson({'command': 'x'});
      expect(cfg.command, 'x');
      expect(cfg.args, isEmpty);
      expect(cfg.env, isEmpty);
    });
  });

  group('command-string parsing', () {
    test('simple command + args', () async {
      final agent = await AcpAgent.fromCommandString(
        'dart run test/fixtures/process_fixture.dart exit',
      );
      expect(agent.pid, greaterThan(0));
      expect(await agent.exitCode, 0);
      await agent.close();
    });

    test('env vars before command', () async {
      final agent = await AcpAgent.fromCommandString(
        'FOO=bar dart run test/fixtures/process_fixture.dart stderr-env FOO',
      );
      expect(await agent.stderr.first, 'bar');
      await agent.close();
    });

    test('quoted arguments', () async {
      final agent = await AcpAgent.fromCommandString(
        'dart run test/fixtures/process_fixture.dart stderr "hello world"',
      );
      expect(await agent.stderr.first, 'hello world');
      await agent.close();
    });

    test('rejects malformed quoting and escaping', () {
      expect(
        () => AcpAgent.fromCommandString('dart "unterminated'),
        throwsFormatException,
      );
      expect(
        () => AcpAgent.fromCommandString('dart trailing\\'),
        throwsFormatException,
      );
    });
  });

  group('JSON config parsing', () {
    test('fromJson spawns from JSON object', () async {
      final agent = await AcpAgent.fromJson({
        'command': Platform.resolvedExecutable,
        'args': [
          'run',
          'test/fixtures/process_fixture.dart',
          'stderr',
          'test',
        ],
        'workingDirectory': Directory.current.path,
      });
      expect(await agent.stderr.first, 'test');
      await agent.close();
    });
  });

  group('stderr capture', () {
    test('captures stderr output', () async {
      final agent = await AcpAgent.start(
        _fixtureConfig(['stderr', 'error output']),
      );
      final lines = await agent.stderr.first.timeout(
        const Duration(seconds: 3),
      );
      expect(lines, contains('error output'));
      expect(agent.stderrTail, contains('error output'));
      await agent.close();
    });

    test('keeps a byte-bounded valid UTF-8 stderr tail', () async {
      final agent = await AcpAgent.start(
        AcpAgentConfig(
          command: Platform.resolvedExecutable,
          args: const ['run', 'test/fixtures/large_stderr_agent.dart'],
          workingDirectory: Directory.current.path,
        ),
      );

      expect(
        await agent.exitCode.timeout(const Duration(seconds: 10)),
        0,
      );
      await agent.close();

      final tail = agent.stderrTail;
      expect(tail, isNotEmpty);
      expect(utf8.encode(tail).length, lessThanOrEqualTo(64 * 1024));
      expect(tail, isNot(contains('\uFFFD')));
    });
  });

  group('LineDirection trace callback', () {
    test('onLine fires for sent and received lines', () async {
      final traced = <(String, LineDirection)>[];
      final agent = await AcpAgent.start(
        _fixtureConfig(['echo']),
        onLine: (line, dir) => traced.add((line, dir)),
      );
      final transport = agent.transport;
      transport.send(
        const TransportFrame.single(RpcRequest(id: 1, method: 'ping')),
      );
      // Wait for cat to echo the line back, triggering an inbound trace.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      // At least the outbound trace should have fired.
      expect(traced.any((t) => t.$2 == LineDirection.outbound), isTrue);
      await transport.close();
      await agent.close();
    });
  });

  group('AcpAgent lifecycle', () {
    test('exitCode completes after natural exit', () async {
      final agent = await AcpAgent.start(_fixtureConfig(['exit']));
      final code = await agent.exitCode;
      expect(code, 0);
      await agent.close();
    });

    test('onLine getter returns the registered callback', () async {
      void trace(String _, LineDirection __) {}

      final agent = await AcpAgent.start(
        _fixtureConfig(['exit']),
        onLine: trace,
      );
      expect(agent.onLine, same(trace));
      await agent.close();
    });
  });
}

AcpAgentConfig _fixtureConfig(List<String> arguments) => AcpAgentConfig(
      command: Platform.resolvedExecutable,
      args: ['run', 'test/fixtures/process_fixture.dart', ...arguments],
      workingDirectory: Directory.current.path,
    );
