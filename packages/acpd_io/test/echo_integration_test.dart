import 'dart:io' show Directory;
import 'package:test/test.dart';
import 'package:acpd/acpd.dart';
import 'package:acpd_io/acpd_io.dart';

void main() {
  group('integration: real subprocess echo agent', () {
    test('full ACP exchange over stdio', () async {
      final agent = await AcpAgent.start(AcpAgentConfig(
        command: 'dart',
        args: [
          'run',
          'test/fixtures/echo_agent.dart',
        ],
        workingDirectory: Directory.current.path,
      ));

      final client =
          ClientRole().handleRequest('session/request_permission', (p, ctx) {
        return const PermissionCancelled().toJson();
      }).connect(agent.transport);

      try {
        // 1. Initialize
        final init = await client.client
            .initialize(const InitializeRequest(
              protocolVersion: ProtocolVersion.v1,
              clientInfo: Implementation(name: 'test', version: '1.0'),
            ))
            .timeout(const Duration(seconds: 10));
        expect(init.protocolVersion, ProtocolVersion.v1);
        expect(init.agentInfo?.name, 'echo-agent');

        // 2. New session
        final session = await Session.create(
          client,
          const NewSessionRequest(cwd: '.', mcpServers: []),
        ).timeout(const Duration(seconds: 10));
        expect(session.sessionId, 'echo-1');

        // 3. Prompt
        final result = await session
            .sendPrompt(const [TextContentBlock(text: 'hello')]).timeout(
                const Duration(seconds: 10));
        expect(result.stopReason, StopReason.endTurn);
        expect(result.agentText, 'echo: hello');

        session.dispose();
      } finally {
        await client.close();
        await agent.close();
      }
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('stderr is captured when agent writes to it', () async {
      // echo_agent doesn't write stderr, so spawn sh that does.
      final agent = await AcpAgent.start(const AcpAgentConfig(
        command: '/bin/sh',
        args: ['-c', 'echo "stderr msg" >&2; sleep 0.2'],
      ));
      final line = await agent.stderr.first.timeout(
        const Duration(seconds: 3),
      );
      expect(line, contains('stderr msg'));
      await agent.close();
    });
  });
}
