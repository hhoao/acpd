// ignore_for_file: avoid_print

import 'dart:async';
import 'package:acpd/acpd.dart';
import 'package:acpd_io/acpd_io.dart';

/// A one-shot ACP client: spawns an agent, initializes, creates a session,
/// sends a single prompt, prints the response, and exits.
///
/// Usage:
///   dart run acpd_example:bin/yolo_client.dart -- `agent-command` [args...]
///
/// Example (against the bundled simple agent):
///   dart run acpd_example:bin/yolo_client.dart -- dart run \
///       acpd_example:bin/simple_agent.dart
Future<void> main(List<String> args) async {
  final command = args.isEmpty ? 'echo-agent' : args.first;
  final rest = args.skip(1).toList();
  final promptText = 'Hello from yolo client!';

  print('[yolo-client] spawning: $command ${rest.join(' ')}');

  final agent = await AcpAgent.start(AcpAgentConfig(
    command: command,
    args: rest,
  ));
  print('[yolo-client] agent pid=${agent.pid}');

  final client =
      ClientRole().handleRequest('session/request_permission', (params, ctx) {
    // Auto-approve every tool call.
    final req = RequestPermissionRequest.fromJson(params);
    if (req.options.isNotEmpty) {
      return PermissionSelected(optionId: req.options.first.optionId).toJson();
    }
    return const PermissionCancelled().toJson();
  }).connect(agent.transport);

  try {
    // 1. Initialize
    final init = await client.client.initialize(const InitializeRequest(
      protocolVersion: ProtocolVersion.v1,
      clientInfo: Implementation(name: 'yolo-client', version: '1.0.0'),
    ));
    print('[yolo-client] connected to ${init.agentInfo?.name} '
        '(protocol ${init.protocolVersion.value})');

    // 2. New session
    final session = await Session.create(
      client,
      const NewSessionRequest(cwd: '.', mcpServers: []),
    );
    print('[yolo-client] session: ${session.sessionId}');

    // 3. Prompt
    final result =
        await session.sendPrompt([TextContentBlock(text: promptText)]);
    print('[yolo-client] stopReason: ${result.stopReason.toJson()}');
    print('[yolo-client] agent said:\n${result.agentText}');

    session.dispose();
  } finally {
    await client.close();
    final code = await agent.close();
    print('[yolo-client] agent exited with code $code');
  }
}
