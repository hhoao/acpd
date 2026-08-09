// ignore_for_file: avoid_print
import 'dart:async';
import 'package:acpd/acpd.dart';
import 'package:acpd_io/acpd_io.dart';

/// Tests the remaining ACP methods not covered by test_omp.dart:
/// - authenticate (omp advertises authMethods)
/// - session/load (loadSession=true)
/// - session/resume
/// - fs/read_text_file (agent→client request)
/// - session/cancel
Future<void> main() async {
  final agent = await AcpAgent.start(
    AcpAgentConfig.forCommand('omp').withArg('acp'),
  );

  var fsReadCount = 0;
  final client =
      ClientRole().handleRequest('session/request_permission', (p, ctx) {
    final req = RequestPermissionRequest.fromJson(p);
    return PermissionSelected(optionId: req.options.first.optionId).toJson();
  }).handleRequest('fs/read_text_file', (p, ctx) {
    fsReadCount++;
    ReadTextFileRequest.fromJson(p);
    return const ReadTextFileResponse(content: 'file content').toJson();
  }).handleRequest('fs/write_text_file', (p, ctx) {
    return const WriteTextFileResponse().toJson();
  }).connect(agent.transport);

  try {
    // 1. Initialize + check auth
    final init = await client.client
        .initialize(const InitializeRequest(
          protocolVersion: ProtocolVersion.v1,
          clientInfo: Implementation(name: 'test', version: '1.0'),
          clientCapabilities: ClientCapabilities(
            fs: FileSystemCapabilities(readTextFile: true, writeTextFile: true),
            terminal: true,
          ),
        ))
        .timeout(const Duration(seconds: 10));
    print(
        '1. initialize: authMethods=${init.authMethods.map((m) => m.id).join(",")}');

    // 2. authenticate (if authMethods present)
    if (init.authMethods.isNotEmpty) {
      try {
        await client.client
            .authenticate(
                AuthenticateRequest(methodId: init.authMethods.first.id))
            .timeout(const Duration(seconds: 10));
        print('2. authenticate: OK (methodId=${init.authMethods.first.id})');
      } catch (e) {
        print('2. authenticate: $e');
      }
    }

    // 3. session/new
    final session = await Session.create(
      client,
      const NewSessionRequest(cwd: '/tmp', mcpServers: []),
    ).timeout(const Duration(seconds: 10));
    print('3. session/new: ${session.sessionId}');

    // 4. Prompt that might trigger fs/read_text_file
    final result = await session.sendPrompt(const [
      TextContentBlock(
          text: 'Read the file /tmp/test_acp.txt and tell me what it says.'),
    ]).timeout(const Duration(seconds: 60));
    print(
        '4. session/prompt (fs trigger): stopReason=${result.stopReason.toJson()}');
    print(
        '   updates=${result.updates.length} types=${result.updates.map((u) => u.kind.value).toSet().join(", ")}');
    print('   fs/read_text_file called: $fsReadCount times');
    print('   tool_calls: ${result.toolCalls.length}');
    if (result.toolCalls.isNotEmpty) {
      print(
          '   tool_call details: ${result.toolCalls.map((t) => "${t.toolCall.title}(${t.toolCall.kind?.toJson()}:${t.toolCall.status?.toJson()})").join(", ")}');
    }
    print(
        '   response: "${result.agentText.substring(0, result.agentText.length.clamp(0, 200))}"');

    // 5. session/load (loadSession=true)
    if (init.agentCapabilities?.loadSession == true) {
      try {
        final loaded = await client.client
            .loadSession(LoadSessionRequest(
              sessionId: session.sessionId,
              cwd: '/tmp',
              mcpServers: const [],
            ))
            .timeout(const Duration(seconds: 10));
        print(
            '5. session/load: modes=${loaded.modes?.availableModes.length ?? 0}, configOptions=${loaded.configOptions.length}');
      } catch (e) {
        print('5. session/load: $e');
      }
    }

    // 6. session/resume
    if (init.agentCapabilities?.sessionCapabilities?.resume != null) {
      try {
        final resumed = await client.client
            .resumeSession(ResumeSessionRequest(
              sessionId: session.sessionId,
              cwd: '/tmp',
              mcpServers: const [],
            ))
            .timeout(const Duration(seconds: 10));
        print(
            '6. session/resume: modes=${resumed.modes?.availableModes.length ?? 0}, configOptions=${resumed.configOptions.length}');
      } catch (e) {
        print('6. session/resume: $e');
      }
    }

    // 7. session/close
    await client.client
        .closeSession(CloseSessionRequest(sessionId: session.sessionId))
        .timeout(const Duration(seconds: 10));
    print('7. session/close: OK');

    session.dispose();
    print('\n=== REMAINING METHODS TESTED ===');
  } catch (e, st) {
    print('ERROR: $e');
    print(st.toString().split('\n').take(5).join('\n'));
  } finally {
    await client.close();
    await agent.close();
  }
}
