// ignore_for_file: avoid_print
//
// Real-world integration test: connects to an ACP agent (omp or claude)
// over stdio, initializes, creates a session, sends a prompt, and prints
// the streamed response.
//
// Usage:
//   dart run packages/acpd_example/bin/connect_agent.dart omp
//   dart run packages/acpd_example/bin/connect_agent.dart claude
//
// Requires the agent binary in PATH and valid authentication.

import 'dart:async';
import 'dart:io';
import 'package:acpd/acpd.dart';
import 'package:acpd_io/acpd_io.dart';

Future<void> main(List<String> args) async {
  final agentName = args.isNotEmpty ? args.first : 'omp';
  final cwd = args.length > 1 ? args[1] : Directory.current.path;

  final config = switch (agentName) {
    'omp' => AcpAgentConfig.forCommand('omp').withArg('acp'),
    'claude' =>
      AcpAgentConfig.forCommand('claude').withArg('--add-dir').withArg(cwd),
    _ => AcpAgentConfig(command: agentName, args: args.skip(1).toList()),
  };

  print('[client] spawning "$agentName" as ACP agent in $cwd ...');
  final agent = await AcpAgent.start(config, onLine: (line, dir) {
    final arrow = dir == LineDirection.outbound ? '→' : '←';
    if (line.length > 200) {
      print('  $arrow ${line.substring(0, 200)}...');
    } else {
      print('  $arrow $line');
    }
  });
  print('[client] agent pid=${agent.pid}');

  // Monitor stderr for diagnostics.
  agent.stderr.listen((line) => print('  [stderr] $line'));

  // Auto-approve all permission requests.
  final client =
      ClientRole().handleRequest('session/request_permission', (params, ctx) {
    final req = RequestPermissionRequest.fromJson(params);
    if (req.options.isNotEmpty) {
      print('[client] auto-approving: ${req.toolCall.title}');
      return PermissionSelected(optionId: req.options.first.optionId).toJson();
    }
    return const PermissionCancelled().toJson();
  }).connect(agent.transport);

  try {
    // 1. Initialize
    print('[client] initialize...');
    final init = await client.client
        .initialize(const InitializeRequest(
          protocolVersion: ProtocolVersion.v1,
          clientInfo: Implementation(
            name: 'acpd-test-client',
            version: '1.0.0',
            title: 'acpd Test Client',
          ),
          clientCapabilities: ClientCapabilities(
            fs: FileSystemCapabilities(
                readTextFile: true, writeTextFile: false),
            terminal: false,
          ),
        ))
        .timeout(const Duration(seconds: 15));
    print('[client] connected: ${init.agentInfo?.name} '
        'v${init.agentInfo?.version} (protocol ${init.protocolVersion.value})');
    if (init.agentCapabilities != null) {
      final caps = init.agentCapabilities!;
      print('[client] caps: loadSession=${caps.loadSession}, '
          'prompt.image=${caps.promptCapabilities?.image}, '
          'mcp.http=${caps.mcpCapabilities?.http}');
    }

    // 2. Create session
    print('[client] session/new...');
    final session = await Session.create(
      client,
      NewSessionRequest(cwd: cwd, mcpServers: const []),
    ).timeout(const Duration(seconds: 15));
    print('[client] session: ${session.sessionId}');
    if (session.modes != null) {
      print(
          '[client] modes: ${session.modes!.availableModes.map((m) => "${m.id}(${m.name})").join(", ")}');
    }

    // 3. Send prompt
    final prompt = 'What is 2 + 2? Reply with just the number.';
    print('[client] prompt: "$prompt"');
    final result = await session.sendPrompt(
        [TextContentBlock(text: prompt)]).timeout(const Duration(seconds: 120));
    print('[client] stopReason: ${result.stopReason.toJson()}');
    print('[client] updates: ${result.updates.length}');
    print('[client] response:\n  ${result.agentText}');

    session.dispose();
  } on TimeoutException {
    print('[client] TIMEOUT');
  } catch (e, st) {
    print('[client] ERROR: $e');
    print(st);
  } finally {
    await client.close();
    final code = await agent.close();
    print('[client] agent exited: $code');
  }
}
