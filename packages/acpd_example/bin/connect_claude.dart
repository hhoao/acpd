// ignore_for_file: avoid_print
//
// Real-world integration test: connects to Claude Code as an ACP agent,
// initializes, creates a session, sends a prompt, and prints the response.
//
// Usage:
//   dart run packages/acpd_example/bin/connect_claude.dart
//
// Requires `claude` in PATH and valid authentication.

import 'dart:async';
import 'dart:io';
import 'package:acpd/acpd.dart';
import 'package:acpd_io/acpd_io.dart';

Future<void> main(List<String> args) async {
  final cwd = args.isNotEmpty ? args.first : Directory.current.path;

  print('[client] spawning claude as ACP agent in $cwd ...');
  final agent = await AcpAgent.start(
    AcpAgentConfig.forCommand('claude').withArg('--add-dir').withArg(cwd),
    onLine: (line, dir) {
      final arrow = dir == LineDirection.outbound ? '→' : '←';
      if (line.length > 200) {
        print('  $arrow ${line.substring(0, 200)}...');
      } else {
        print('  $arrow $line');
      }
    },
  );
  print('[client] agent pid=${agent.pid}');

  // Auto-approve all permission requests.
  final client =
      ClientRole().handleRequest('session/request_permission', (params, ctx) {
    final req = RequestPermissionRequest.fromJson(params);
    if (req.options.isNotEmpty) {
      print('[client] auto-approving: ${req.toolCall.title}');
      return PermissionSelected(optionId: req.options.first.optionId).toJson();
    }
    return const PermissionCancelled().toJson();
  }).handleNotification('session/update', (params, ctx) {
    // Updates are collected by Session; no-op here.
  }).connect(agent.transport);

  try {
    // 1. Initialize
    print('[client] sending initialize...');
    final init = await client.client
        .initialize(const InitializeRequest(
          protocolVersion: ProtocolVersion.v1,
          clientInfo: Implementation(
            name: 'acpd-test-client',
            version: '0.1.0',
            title: 'acpd Test Client',
          ),
          clientCapabilities: ClientCapabilities(
            fs: FileSystemCapabilities(
                readTextFile: true, writeTextFile: false),
            terminal: false,
          ),
        ))
        .timeout(const Duration(seconds: 15));
    print('[client] connected to ${init.agentInfo?.name} '
        'v${init.agentInfo?.version} (protocol ${init.protocolVersion.value})');
    if (init.agentCapabilities != null) {
      print(
          '[client] agent caps: loadSession=${init.agentCapabilities!.loadSession}, '
          'terminal=${init.agentCapabilities!.sessionCapabilities != null}');
    }

    // 2. Create session
    print('[client] creating session...');
    final session = await Session.create(
      client,
      NewSessionRequest(cwd: cwd, mcpServers: const []),
    ).timeout(const Duration(seconds: 15));
    print('[client] session: ${session.sessionId}');
    if (session.modes != null) {
      print(
          '[client] modes: ${session.modes!.availableModes.map((m) => m.id).join(", ")}');
    }

    // 3. Send prompt
    final prompt = 'What is 2 + 2? Reply with just the number.';
    print('[client] prompt: "$prompt"');
    final result = await session.sendPrompt(
        [TextContentBlock(text: prompt)]).timeout(const Duration(seconds: 60));
    print('[client] stopReason: ${result.stopReason.toJson()}');
    print('[client] updates received: ${result.updates.length}');
    print('[client] agent response:');
    print('  ${result.agentText}');

    session.dispose();
  } on TimeoutException {
    print('[client] TIMEOUT — agent did not respond in time');
  } catch (e, st) {
    print('[client] ERROR: $e');
    print(st);
  } finally {
    print('[client] closing...');
    await client.close();
    final code = await agent.close();
    print('[client] agent exited with code $code');
  }
}
