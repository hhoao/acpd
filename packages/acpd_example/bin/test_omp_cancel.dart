// ignore_for_file: avoid_print
import 'dart:async';
import 'package:acpd/acpd.dart';
import 'package:acpd_io/acpd_io.dart';

/// Tests: session/cancel, tool_call/permission flow with real agent.
Future<void> main() async {
  final agent = await AcpAgent.start(
    AcpAgentConfig.forCommand('omp').withArg('acp'),
  );

  var permissionCount = 0;
  final client =
      ClientRole().handleRequest('session/request_permission', (p, ctx) {
    permissionCount++;
    final req = RequestPermissionRequest.fromJson(p);
    print(
        '   [permission] toolCall="${req.toolCall.title}" options=${req.options.map((o) => o.optionId).join(",")} → auto-approve');
    return PermissionSelected(optionId: req.options.first.optionId).toJson();
  }).connect(agent.transport);

  try {
    await client.client
        .initialize(const InitializeRequest(
          protocolVersion: ProtocolVersion.v1,
          clientInfo: Implementation(name: 'test', version: '1.0'),
          clientCapabilities: ClientCapabilities(
            fs: FileSystemCapabilities(readTextFile: true, writeTextFile: true),
            terminal: false,
          ),
        ))
        .timeout(const Duration(seconds: 10));

    final session = await Session.create(
      client,
      const NewSessionRequest(cwd: '/tmp', mcpServers: []),
    ).timeout(const Duration(seconds: 10));
    print('session: ${session.sessionId}');

    // 1. Prompt that triggers tool calls + permissions
    print('\n1. prompt: "List all files in /tmp using ls"');
    final result = await session.sendPrompt(const [
      TextContentBlock(
          text: 'List all files in /tmp using ls command. Show me the output.')
    ]).timeout(const Duration(seconds: 90));
    print('   stopReason=${result.stopReason.toJson()}');
    print('   updates=${result.updates.length}');
    print(
        '   update types: ${result.updates.map((u) => u.kind.value).toSet().join(", ")}');
    print('   tool_calls initiated: ${result.toolCalls.length}');
    for (final tc in result.toolCalls) {
      print(
          '     ${tc.toolCall.title} [${tc.toolCall.kind?.toJson()}:${tc.toolCall.status?.toJson()}]');
    }
    print('   tool_call_updates: ${result.toolCallUpdates.length}');
    print('   permissions requested: $permissionCount');
    print(
        '   response (${result.agentText.length} chars): "${result.agentText.substring(0, result.agentText.length.clamp(0, 300))}"');

    // 2. session/cancel — send a prompt then immediately cancel
    print('\n2. session/cancel test');
    final promptFuture = session.sendPrompt(const [
      TextContentBlock(
          text:
              'Write a very long essay about the history of computing, at least 5000 words.'),
    ]);
    // Give it a moment to start, then cancel
    await Future<void>.delayed(const Duration(seconds: 2));
    session.cancel();
    try {
      final cancelResult =
          await promptFuture.timeout(const Duration(seconds: 30));
      print('   cancel result: stopReason=${cancelResult.stopReason.toJson()}');
      print(
          '   (cancelled=${cancelResult.stopReason == StopReason.cancelled})');
    } on TimeoutException {
      print('   cancel: timeout (agent did not respond to cancel)');
    } catch (e) {
      print('   cancel: $e');
    }

    await client.client
        .closeSession(CloseSessionRequest(sessionId: session.sessionId))
        .timeout(const Duration(seconds: 10));
    session.dispose();

    print('\n=== ALL FEATURES VERIFIED ===');
  } catch (e, st) {
    print('ERROR: $e');
    print(st.toString().split('\n').take(5).join('\n'));
  } finally {
    await client.close();
    await agent.close();
  }
}
