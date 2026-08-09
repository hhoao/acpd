import 'package:test/test.dart';
import 'package:acpd/acpd.dart';
import 'support/acpd_test_support.dart';

void main() {
  group('roles', () {
    test('client→agent initialize round-trip', () async {
      final pair = MemoryTransportPair();

      final agent = AgentRole().handle('initialize', (params, ctx) {
        return const InitializeResponse(
          protocolVersion: ProtocolVersion.v1,
          agentInfo: Implementation(name: 'test-agent', version: '1.0'),
        ).toJson();
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);

      final resp = await client.client.initialize(const InitializeRequest(
        protocolVersion: ProtocolVersion.v1,
        clientInfo: Implementation(name: 'test-client', version: '1.0'),
      ));
      expect(resp.protocolVersion, ProtocolVersion.v1);
      expect(resp.agentInfo?.name, 'test-agent');

      await client.close();
      await agent.close();
      await pair.close();
    });

    test('agent→client session/update notification', () async {
      final pair = MemoryTransportPair();
      final updates = <SessionUpdate>[];

      final client = ClientRole().handleNotification(
        'session/update',
        (params, ctx) {
          final notif = SessionUpdateNotification.fromJson(params);
          updates.add(notif.update);
        },
      ).connect(pair.left);

      // Agent side: connect raw and send an update via context.
      final agent = AgentRole().connect(pair.right);
      agent.agent.sessionUpdate(
        sessionId: 's1',
        update: AgentMessageChunk(
          chunk: const ContentChunk(
            content: TextContentBlock(text: 'hello'),
            messageId: 'm1',
          ),
        ),
      );

      await Future<void>.delayed(Duration.zero);
      expect(updates.length, 1);
      expect(updates.first, isA<AgentMessageChunk>());

      await client.close();
      await agent.close();
      await pair.close();
    });

    test('agent→client request_permission', () async {
      final pair = MemoryTransportPair();

      final client = ClientRole().handleRequest(
        'session/request_permission',
        (params, ctx) {
          return const RequestPermissionResponse(
            outcome: PermissionSelected(optionId: 'allow_once'),
          ).toJson();
        },
      ).connect(pair.left);

      final agent = AgentRole().connect(pair.right);
      final outcome =
          await agent.agent.requestPermission(const RequestPermissionRequest(
        sessionId: 's1',
        toolCall: ToolCall(toolCallId: 'tc1', title: 'Read file'),
        options: [
          PermissionOption(
              optionId: 'allow_once',
              name: 'Allow',
              kind: PermissionOptionKind.allowOnce),
        ],
      ));
      expect(outcome, isA<PermissionSelected>());
      expect((outcome as PermissionSelected).optionId, 'allow_once');

      await client.close();
      await agent.close();
      await pair.close();
    });

    test('full prompt turn: new → prompt → update → response', () async {
      final pair = MemoryTransportPair();

      final agent = AgentRole().handle('session/new', (params, ctx) {
        return const NewSessionResponse(sessionId: 's1').toJson();
      }).handle('session/prompt', (params, ctx) async {
        // Stream an update, then end the turn.
        ctx.sessionUpdate(
          sessionId: 's1',
          update: AgentMessageChunk(
            chunk: const ContentChunk(
              content: TextContentBlock(text: 'hi'),
            ),
          ),
        );
        return const PromptResponse(stopReason: StopReason.endTurn).toJson();
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);

      final session = await client.client
          .newSession(const NewSessionRequest(cwd: '/tmp', mcpServers: []));
      expect(session.sessionId, 's1');

      final resp = await client.client.prompt(const PromptRequest(
        sessionId: 's1',
        prompt: [TextContentBlock(text: 'hello')],
      ));
      expect(resp.stopReason, StopReason.endTurn);

      await client.close();
      await agent.close();
      await pair.close();
    });
  });
}
