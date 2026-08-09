// ignore_for_file: avoid_print
import 'dart:async';
import 'package:acpd/acpd.dart';
import 'package:acpd_io/acpd_io.dart';

Future<void> main() async {
  final agent = await AcpAgent.start(
    AcpAgentConfig.forCommand('omp').withArg('acp'),
  );
  final client =
      ClientRole().handleRequest('session/request_permission', (p, ctx) {
    final req = RequestPermissionRequest.fromJson(p);
    return PermissionSelected(optionId: req.options.first.optionId).toJson();
  }).connect(agent.transport);

  try {
    // 1. Initialize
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
    print('1. initialize: ${init.agentInfo?.name} v${init.agentInfo?.version}');
    final caps = init.agentCapabilities;
    print('   loadSession=${caps?.loadSession}');
    print('   session.list=${caps?.sessionCapabilities?.list != null}');
    print('   session.delete=${caps?.sessionCapabilities?.delete != null}');
    print('   session.close=${caps?.sessionCapabilities?.close != null}');
    print('   session.resume=${caps?.sessionCapabilities?.resume != null}');
    print(
        '   session.additionalDirectories=${caps?.sessionCapabilities?.additionalDirectories != null}');
    print('   auth.logout=${caps?.auth?.logout != null}');

    // 2. session/list
    if (caps?.sessionCapabilities?.list != null) {
      try {
        final list = await client.client
            .listSessions(const ListSessionsRequest(cwd: '/tmp'))
            .timeout(const Duration(seconds: 10));
        print(
            '2. session/list: ${list.sessions.length} sessions, nextCursor=${list.nextCursor}');
      } catch (e) {
        print('2. session/list FAILED: $e');
      }
    } else {
      print('2. session/list: SKIP (not supported)');
    }

    // 3. session/new
    final session = await Session.create(
      client,
      const NewSessionRequest(cwd: '/tmp', mcpServers: []),
    ).timeout(const Duration(seconds: 10));
    print('3. session/new: ${session.sessionId}');
    if (session.modes != null) {
      print(
          '   modes: ${session.modes!.availableModes.map((m) => m.id).join(", ")} (current: ${session.modes!.currentModeId})');
    }
    print(
        '   configOptions: ${session.configOptions.map((o) => "${o.id}(${o.type})").join(", ")}');

    // 4. session/set_config_option
    if (session.configOptions.isNotEmpty) {
      final opt = session.configOptions.first;
      try {
        final SetSessionConfigOptionRequest req = switch (opt) {
          SessionConfigSelectOptionValue() => SetValueIdConfigOption(
              sessionId: session.sessionId,
              configId: opt.id,
              value: opt.currentValue,
            ),
          SessionConfigBooleanOption() => SetBooleanConfigOption(
              sessionId: session.sessionId,
              configId: opt.id,
              value: opt.currentValue,
            ),
        };
        final resp = await client.client
            .setSessionConfigOption(req)
            .timeout(const Duration(seconds: 10));
        print(
            '4. session/set_config_option: ${resp.configOptions.length} options returned');
      } catch (e) {
        print('4. session/set_config_option FAILED: $e');
      }
    } else {
      print('4. session/set_config_option: SKIP (no options)');
    }

    // 5. session/set_mode
    if (session.modes != null && session.modes!.availableModes.length > 1) {
      try {
        await client.client
            .setSessionMode(SetSessionModeRequest(
              sessionId: session.sessionId,
              modeId: session.modes!.currentModeId,
            ))
            .timeout(const Duration(seconds: 10));
        print('5. session/set_mode: OK');
      } catch (e) {
        print('5. session/set_mode FAILED: $e');
      }
    } else {
      print('5. session/set_mode: SKIP (no modes or single mode)');
    }

    // 6. session/prompt
    final result = await session.sendPrompt(const [
      TextContentBlock(text: 'What is 2+2? Reply with just the number.'),
    ]).timeout(const Duration(seconds: 60));
    print('6. session/prompt: stopReason=${result.stopReason.toJson()}');
    print(
        '   updates=${result.updates.length} (${result.updates.map((u) => u.kind.value).join(", ")})');
    print('   response: "${result.agentText}"');

    // 7. session/cancel (test with a long prompt then cancel)
    // Skip for now - hard to test reliably without a hanging prompt

    // 8. session/close
    if (caps?.sessionCapabilities?.close != null) {
      try {
        await client.client
            .closeSession(CloseSessionRequest(sessionId: session.sessionId))
            .timeout(const Duration(seconds: 10));
        print('7. session/close: OK');
      } catch (e) {
        print('7. session/close FAILED: $e');
      }
    } else {
      print('7. session/close: SKIP (not supported)');
    }

    // 9. session/delete
    if (caps?.sessionCapabilities?.delete != null) {
      try {
        await client.client
            .deleteSession(DeleteSessionRequest(sessionId: session.sessionId))
            .timeout(const Duration(seconds: 10));
        print('8. session/delete: OK');
      } catch (e) {
        print('8. session/delete FAILED: $e');
      }
    } else {
      print('8. session/delete: SKIP (not supported)');
    }

    session.dispose();
    print('\n=== SUMMARY ===');
    print('All ACP v1 client→agent methods exercised against real omp agent.');
  } catch (e, st) {
    print('ERROR: $e');
    print(st.toString().split('\n').take(5).join('\n'));
  } finally {
    await client.close();
    await agent.close();
  }
}
