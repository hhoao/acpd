import 'dart:async';

import 'package:test/test.dart';
import 'package:acpd/acpd.dart';
import 'support/acpd_test_support.dart';

void main() {
  group('AgentContext methods', () {
    test('sessionUpdate sends notification', () async {
      final mock = MockClient();
      final agent = AgentRole().connect(mock.agentTransport);
      final received = <SessionUpdate>[];
      mock.connection.onNotification('session/update', (params) {
        received.add(
            SessionUpdateNotification.fromJson(params as Map<String, Object?>)
                .update);
      });
      agent.agent.sessionUpdate(
        sessionId: 's1',
        update: AgentMessageChunk(
          chunk: const ContentChunk(content: TextContentBlock(text: 'hi')),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(received.length, 1);
      await agent.close();
      await mock.close();
    });

    test('requestPermission returns outcome', () async {
      final mock = MockClient();
      mock.connection.onRequest('session/request_permission', (params) {
        return const PermissionSelected(optionId: 'ok').toJson();
      });
      final agent = AgentRole().connect(mock.agentTransport);
      final outcome =
          await agent.agent.requestPermission(const RequestPermissionRequest(
        sessionId: 's',
        toolCall: ToolCallUpdate(toolCallId: 't', title: 'X'),
        options: [],
      ));
      expect(outcome, isA<PermissionSelected>());
      await agent.close();
      await mock.close();
    });

    test('typed request timeout cancels the client handler', () async {
      final mock = MockClient();
      final cancelled = Completer<void>();
      mock.connection.onCancellableRequest(
        RequestPermissionRequest.methodName,
        (params, cancellation) async {
          await cancellation.whenCancelled;
          cancelled.complete();
          return const PermissionCancelled().toJson();
        },
      );
      final agent = AgentRole().connect(mock.agentTransport);

      await expectLater(
        agent.agent.requestPermission(
          const RequestPermissionRequest(
            sessionId: 's',
            toolCall: ToolCallUpdate(toolCallId: 't', title: 'X'),
            options: [],
          ),
          timeout: const Duration(milliseconds: 20),
        ),
        throwsA(isA<TimeoutException>()),
      );
      await cancelled.future.timeout(const Duration(seconds: 1));

      await agent.close();
      await mock.close();
    });

    test('readTextFile returns content', () async {
      final mock = MockClient();
      mock.connection.onRequest('fs/read_text_file', (params) {
        return const ReadTextFileResponse(content: 'file data').toJson();
      });
      final agent = AgentRole().connect(mock.agentTransport);
      final resp = await agent.agent
          .readTextFile(const ReadTextFileRequest(sessionId: 's', path: '/f'));
      expect(resp.content, 'file data');
      await agent.close();
      await mock.close();
    });

    test('writeTextFile completes', () async {
      final mock = MockClient();
      mock.connection.onRequest('fs/write_text_file', (_) => {});
      final agent = AgentRole().connect(mock.agentTransport);
      await agent.agent.writeTextFile(
          const WriteTextFileRequest(sessionId: 's', path: '/f', content: 'x'));
      await agent.close();
      await mock.close();
    });

    test('createTerminal returns terminalId', () async {
      final mock = MockClient();
      mock.connection.onRequest('terminal/create', (_) {
        return const CreateTerminalResponse(terminalId: 't1').toJson();
      });
      final agent = AgentRole().connect(mock.agentTransport);
      final resp = await agent.agent.createTerminal(
          const CreateTerminalRequest(sessionId: 's', command: 'ls'));
      expect(resp.terminalId, 't1');
      await agent.close();
      await mock.close();
    });

    test('terminalOutput returns output', () async {
      final mock = MockClient();
      mock.connection.onRequest('terminal/output', (_) {
        return const TerminalOutputResponse(output: 'out', truncated: false)
            .toJson();
      });
      final agent = AgentRole().connect(mock.agentTransport);
      final resp = await agent.agent.terminalOutput(
          const TerminalOutputRequest(sessionId: 's', terminalId: 't'));
      expect(resp.output, 'out');
      expect(resp.truncated, isFalse);
      await agent.close();
      await mock.close();
    });

    test('releaseTerminal completes', () async {
      final mock = MockClient();
      mock.connection.onRequest('terminal/release', (_) => {});
      final agent = AgentRole().connect(mock.agentTransport);
      await agent.agent.releaseTerminal(
          const ReleaseTerminalRequest(sessionId: 's', terminalId: 't'));
      await agent.close();
      await mock.close();
    });

    test('waitForTerminalExit returns exit code', () async {
      final mock = MockClient();
      mock.connection.onRequest('terminal/wait_for_exit', (_) {
        return const WaitForTerminalExitResponse(exitCode: 0).toJson();
      });
      final agent = AgentRole().connect(mock.agentTransport);
      final resp = await agent.agent.waitForTerminalExit(
          const WaitForTerminalExitRequest(sessionId: 's', terminalId: 't'));
      expect(resp.exitCode, 0);
      await agent.close();
      await mock.close();
    });

    test('killTerminal completes', () async {
      final mock = MockClient();
      mock.connection.onRequest('terminal/kill', (_) => {});
      final agent = AgentRole().connect(mock.agentTransport);
      await agent.agent.killTerminal(
          const KillTerminalRequest(sessionId: 's', terminalId: 't'));
      await agent.close();
      await mock.close();
    });
  });

  group('ClientContext methods', () {
    test('initialize round-trips', () async {
      final mock = MockAgent();
      mock.connection.onRequest('initialize', (_) {
        return const InitializeResponse(
          protocolVersion: ProtocolVersion.v1,
          agentCapabilities: AgentCapabilities(loadSession: true),
        ).toJson();
      });
      final client = ClientRole().connect(mock.clientTransport);
      final resp = await client.client.initialize(
          const InitializeRequest(protocolVersion: ProtocolVersion.v1));
      expect(resp.agentCapabilities?.loadSession, isTrue);
      await client.close();
      await mock.close();
    });

    test('typed request timeout cancels the agent handler', () async {
      final mock = MockAgent();
      final cancelled = Completer<void>();
      mock.connection.onCancellableRequest('initialize', (
        params,
        cancellation,
      ) async {
        await cancellation.whenCancelled;
        cancelled.complete();
        return const InitializeResponse(
          protocolVersion: ProtocolVersion.v1,
        ).toJson();
      });
      final client = ClientRole().connect(mock.clientTransport);

      await expectLater(
        client.client.initialize(
          const InitializeRequest(protocolVersion: ProtocolVersion.v1),
          timeout: const Duration(milliseconds: 20),
        ),
        throwsA(isA<TimeoutException>()),
      );
      await cancelled.future.timeout(const Duration(seconds: 1));

      await client.close();
      await mock.close();
    });

    test('authenticate completes', () async {
      final mock = MockAgent();
      mock.connection.onRequest('authenticate', (_) => {});
      final client = ClientRole().connect(mock.clientTransport);
      await client.client
          .authenticate(const AuthenticateRequest(methodId: 'm'));
      await client.close();
      await mock.close();
    });

    test('logout completes', () async {
      final mock = MockAgent();
      mock.connection.onRequest('logout', (_) => {});
      final client = ClientRole().connect(mock.clientTransport);
      await client.client.logout();
      await client.close();
      await mock.close();
    });

    test('newSession returns sessionId + modes', () async {
      final mock = MockAgent();
      mock.connection.onRequest('session/new', (_) {
        return const NewSessionResponse(
          sessionId: 'ns',
          modes: SessionModeState(
            currentModeId: 'normal',
            availableModes: [SessionMode(id: 'normal', name: 'Normal')],
          ),
        ).toJson();
      });
      final client = ClientRole().connect(mock.clientTransport);
      final resp = await client.client
          .newSession(const NewSessionRequest(cwd: '.', mcpServers: []));
      expect(resp.sessionId, 'ns');
      expect(resp.modes?.currentModeId, 'normal');
      await client.close();
      await mock.close();
    });

    test('loadSession returns modes', () async {
      final mock = MockAgent();
      mock.connection.onRequest('session/load', (_) {
        return const LoadSessionResponse(
          modes: SessionModeState(
            currentModeId: 'm',
            availableModes: [SessionMode(id: 'm', name: 'M')],
          ),
        ).toJson();
      });
      final client = ClientRole().connect(mock.clientTransport);
      final resp = await client.client
          .loadSession(const LoadSessionRequest(sessionId: 'x', cwd: '.'));
      expect(resp.modes?.currentModeId, 'm');
      await client.close();
      await mock.close();
    });

    test('listSessions returns sessions + cursor', () async {
      final mock = MockAgent();
      mock.connection.onRequest('session/list', (_) {
        return const ListSessionsResponse(
          sessions: [SessionInfo(sessionId: 's', cwd: '/')],
          nextCursor: 'c2',
        ).toJson();
      });
      final client = ClientRole().connect(mock.clientTransport);
      final resp =
          await client.client.listSessions(const ListSessionsRequest());
      expect(resp.sessions.first.sessionId, 's');
      expect(resp.nextCursor, 'c2');
      await client.close();
      await mock.close();
    });

    test('deleteSession completes', () async {
      final mock = MockAgent();
      mock.connection.onRequest('session/delete', (_) => {});
      final client = ClientRole().connect(mock.clientTransport);
      await client.client
          .deleteSession(const DeleteSessionRequest(sessionId: 'd'));
      await client.close();
      await mock.close();
    });

    test('resumeSession returns response', () async {
      final mock = MockAgent();
      mock.connection.onRequest('session/resume', (_) {
        return const ResumeSessionResponse(
          modes: SessionModeState(
            currentModeId: 'r',
            availableModes: [SessionMode(id: 'r', name: 'R')],
          ),
        ).toJson();
      });
      final client = ClientRole().connect(mock.clientTransport);
      final resp = await client.client
          .resumeSession(const ResumeSessionRequest(sessionId: 'r', cwd: '.'));
      expect(resp.modes?.currentModeId, 'r');
      await client.close();
      await mock.close();
    });

    test('closeSession completes', () async {
      final mock = MockAgent();
      mock.connection.onRequest('session/close', (_) => {});
      final client = ClientRole().connect(mock.clientTransport);
      await client.client
          .closeSession(const CloseSessionRequest(sessionId: 'c'));
      await client.close();
      await mock.close();
    });

    test('setSessionMode completes', () async {
      final mock = MockAgent();
      mock.connection.onRequest('session/set_mode', (_) => {});
      final client = ClientRole().connect(mock.clientTransport);
      await client.client.setSessionMode(
          const SetSessionModeRequest(sessionId: 's', modeId: 'plan'));
      await client.close();
      await mock.close();
    });

    test('setSessionConfigOption returns config', () async {
      final mock = MockAgent();
      mock.connection.onRequest('session/set_config_option', (_) {
        return const SetSessionConfigOptionResponse(configOptions: [
          SessionConfigBooleanOption(id: 'b', name: 'B', currentValue: true),
        ]).toJson();
      });
      final client = ClientRole().connect(mock.clientTransport);
      final resp = await client.client.setSessionConfigOption(
          const SetBooleanConfigOption(
              sessionId: 's', configId: 'b', value: true));
      expect(resp.configOptions.first, isA<SessionConfigBooleanOption>());
      await client.close();
      await mock.close();
    });

    test('prompt returns stopReason', () async {
      final mock = MockAgent();
      mock.connection.onRequest('session/prompt', (_) {
        return const PromptResponse(stopReason: StopReason.endTurn).toJson();
      });
      final client = ClientRole().connect(mock.clientTransport);
      final resp = await client.client.prompt(const PromptRequest(
        sessionId: 's',
        prompt: [TextContentBlock(text: 'hi')],
      ));
      expect(resp.stopReason, StopReason.endTurn);
      await client.close();
      await mock.close();
    });

    test('cancel sends notification', () async {
      final mock = MockAgent();
      var cancelled = false;
      mock.connection.onNotification('session/cancel', (params) {
        cancelled = (params as Map)['sessionId'] == 'sx';
      });
      final client = ClientRole().connect(mock.clientTransport);
      client.client.cancel('sx');
      await Future<void>.delayed(Duration.zero);
      expect(cancelled, isTrue);
      await client.close();
      await mock.close();
    });
  });

  group('role builder edge cases', () {
    test('unknown method returns method-not-found', () async {
      final mock = MockAgent();
      final client = ClientRole().connect(mock.clientTransport);
      try {
        await client.client.initialize(
            const InitializeRequest(protocolVersion: ProtocolVersion.v1));
        // Force an unknown method via the raw transport-backed connection.
        final rawResp =
            mock.connection.sendRequest('nope', mapResult: (r) => r);
        await rawResp;
        fail('should throw');
      } on RpcError catch (e) {
        expect(e.code, ErrorCode.methodNotFound.code);
      }
      await client.close();
      await mock.close();
    });

    test('handle with raw params map', () async {
      final mock = MockAgent();
      var capturedParams = <String, Object?>{};
      mock.connection.onRequest('custom', (params) {
        capturedParams = params as Map<String, Object?>;
        return {'echo': capturedParams};
      });
      final rawConn = Connection(mock.clientTransport);
      final result = await rawConn.sendRequest<Map<String, Object?>>(
        'custom',
        params: {'k': 'v'},
        mapResult: (r) => Map<String, Object?>.from(r! as Map),
      );
      expect(capturedParams['k'], 'v');
      expect(result['echo'], {'k': 'v'});
      await rawConn.close();
      await mock.close();
    });

    test('AcpConnection.closed completes on close', () async {
      final mock = MockAgent();
      final client = ClientRole().connect(mock.clientTransport);
      var closed = false;
      client.closed.then((_) => closed = true);
      await client.close();
      await Future<void>.delayed(Duration.zero);
      expect(closed, isTrue);
      await mock.close();
    });
  });
}
