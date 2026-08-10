import 'dart:async';

import 'package:test/test.dart';
import 'package:acpd/acpd.dart';
import 'support/acpd_test_support.dart';

void main() {
  group('roles', () {
    test('client→agent initialize round-trip', () async {
      final pair = MemoryTransportPair();

      final agent = AgentRole().onInitialize((ctx, request, cancellation) {
        expect(request.clientInfo?.name, 'test-client');
        expect(cancellation.isCancelled, isFalse);
        return const InitializeResponse(
          protocolVersion: ProtocolVersion.v1,
          agentInfo: Implementation(name: 'test-agent', version: '1.0'),
        );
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

      final client = ClientRole().onSessionUpdate((ctx, notification) {
        updates.add(notification.update);
      }).connect(pair.left);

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

    test('client→agent session/cancel notification', () async {
      final pair = MemoryTransportPair();
      final cancelled = Completer<CancelNotification>();
      final agent = AgentRole().onSessionCancel((context, notification) {
        cancelled.complete(notification);
      }).connect(pair.right);
      final client = ClientRole().connect(pair.left);

      client.client.cancel('s1');
      final notification = await cancelled.future;
      expect(notification.sessionId, 's1');

      await client.close();
      await agent.close();
      await pair.close();
    });

    test('agent→client request_permission', () async {
      final pair = MemoryTransportPair();

      final client = ClientRole().onRequestPermission((
        ctx,
        request,
        cancellation,
      ) {
        expect(request.toolCall.toolCallId, 'tc1');
        expect(cancellation.isCancelled, isFalse);
        return const RequestPermissionResponse(
          outcome: PermissionSelected(optionId: 'allow_once'),
        );
      }).connect(pair.left);

      final agent = AgentRole().connect(pair.right);
      final outcome =
          await agent.agent.requestPermission(const RequestPermissionRequest(
        sessionId: 's1',
        toolCall: ToolCallUpdate(toolCallId: 'tc1', title: 'Read file'),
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

      final agent = AgentRole().onNewSession((ctx, request, cancellation) {
        expect(request.cwd, '/tmp');
        return const NewSessionResponse(sessionId: 's1');
      }).onPrompt((ctx, request, cancellation) async {
        expect(request.sessionId, 's1');
        // Stream an update, then end the turn.
        ctx.sessionUpdate(
          sessionId: 's1',
          update: AgentMessageChunk(
            chunk: const ContentChunk(
              content: TextContentBlock(text: 'hi'),
            ),
          ),
        );
        return const PromptResponse(stopReason: StopReason.endTurn);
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
