import 'package:test/test.dart';
import 'package:acpd/acpd.dart';
import 'support/acpd_test_support.dart';

void main() {
  group('complex: multi-turn prompt session', () {
    test('two consecutive turns each stream updates', () async {
      final pair = MemoryTransportPair();
      final agent = AgentRole().handle('session/new', (p, ctx) {
        return const NewSessionResponse(sessionId: 's').toJson();
      }).handle('session/prompt', (p, ctx) async {
        final req = PromptRequest.fromJson(p);
        final promptText =
            req.prompt.isNotEmpty && req.prompt.first is TextContentBlock
                ? (req.prompt.first as TextContentBlock).text
                : '?';
        ctx.sessionUpdate(
          sessionId: req.sessionId,
          update: AgentMessageChunk(
            chunk: ContentChunk(
                content: TextContentBlock(text: 'Turn: $promptText')),
          ),
        );
        return const PromptResponse(stopReason: StopReason.endTurn).toJson();
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);
      final session = await Session.create(
          client, const NewSessionRequest(cwd: '.', mcpServers: []));

      final r1 =
          await session.sendPrompt(const [TextContentBlock(text: 'first')]);
      expect(r1.agentText, 'Turn: first');
      final r2 =
          await session.sendPrompt(const [TextContentBlock(text: 'second')]);
      expect(r2.agentText, 'Turn: second');
      expect(r1.updates, isNot(equals(r2.updates)));

      session.dispose();
      await client.close();
      await agent.close();
      await pair.close();
    });
  });

  group('complex: tool call full lifecycle', () {
    test('pending → in_progress → completed with content + diff', () async {
      final pair = MemoryTransportPair();
      final agent = AgentRole().handle('session/new', (p, ctx) {
        return const NewSessionResponse(sessionId: 's').toJson();
      }).handle('session/prompt', (p, ctx) async {
        final sessionId = (p)['sessionId'] as String;
        // Tool call initiated.
        ctx.sessionUpdate(
          sessionId: sessionId,
          update: ToolCallUpdateSession(
            toolCall: const ToolCall(
              toolCallId: 'tc1',
              title: 'Edit file',
              kind: ToolKind.edit,
              status: ToolCallStatus.pending,
              locations: [ToolCallLocation(path: '/main.dart')],
            ),
          ),
        );
        // Tool call in progress.
        ctx.sessionUpdate(
          sessionId: sessionId,
          update: ToolCallStatusUpdate(
            update: const ToolCallUpdate(
                toolCallId: 'tc1', status: ToolCallStatus.inProgress),
          ),
        );
        // Tool call completed with diff content.
        ctx.sessionUpdate(
          sessionId: sessionId,
          update: ToolCallStatusUpdate(
            update: const ToolCallUpdate(
              toolCallId: 'tc1',
              status: ToolCallStatus.completed,
              content: [
                ToolCallDiff(
                    path: '/main.dart', newText: 'new', oldText: 'old'),
              ],
            ),
          ),
        );
        return const PromptResponse(stopReason: StopReason.endTurn).toJson();
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);
      final session = await Session.create(
          client, const NewSessionRequest(cwd: '.', mcpServers: []));
      final result =
          await session.sendPrompt(const [TextContentBlock(text: 'edit')]);

      expect(result.toolCalls.length, 1);
      expect(result.toolCalls.first.toolCall.status, ToolCallStatus.pending);
      expect(result.toolCallUpdates.length, 2);
      expect(
          result.toolCallUpdates[0].update.status, ToolCallStatus.inProgress);
      expect(result.toolCallUpdates[1].update.status, ToolCallStatus.completed);
      expect(
        result.toolCallUpdates[1].update.content!.first,
        isA<ToolCallDiff>(),
      );

      session.dispose();
      await client.close();
      await agent.close();
      await pair.close();
    });
  });

  group('complex: plan evolution', () {
    test('plan with 3 entries evolves across updates', () async {
      final pair = MemoryTransportPair();
      final agent = AgentRole().handle('session/new', (p, ctx) {
        return const NewSessionResponse(sessionId: 's').toJson();
      }).handle('session/prompt', (p, ctx) async {
        final sessionId = p['sessionId'] as String;
        // Initial plan.
        ctx.sessionUpdate(
          sessionId: sessionId,
          update: PlanUpdate(
            plan: const Plan(entries: [
              PlanEntry(
                  content: 'A',
                  priority: PlanEntryPriority.high,
                  status: PlanEntryStatus.inProgress),
              PlanEntry(
                  content: 'B',
                  priority: PlanEntryPriority.medium,
                  status: PlanEntryStatus.pending),
              PlanEntry(
                  content: 'C',
                  priority: PlanEntryPriority.low,
                  status: PlanEntryStatus.pending),
            ]),
          ),
        );
        // Updated plan: A done, B in progress.
        ctx.sessionUpdate(
          sessionId: sessionId,
          update: PlanUpdate(
            plan: const Plan(entries: [
              PlanEntry(
                  content: 'A',
                  priority: PlanEntryPriority.high,
                  status: PlanEntryStatus.completed),
              PlanEntry(
                  content: 'B',
                  priority: PlanEntryPriority.medium,
                  status: PlanEntryStatus.inProgress),
              PlanEntry(
                  content: 'C',
                  priority: PlanEntryPriority.low,
                  status: PlanEntryStatus.pending),
            ]),
          ),
        );
        return const PromptResponse(stopReason: StopReason.endTurn).toJson();
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);
      final session = await Session.create(
          client, const NewSessionRequest(cwd: '.', mcpServers: []));
      final result =
          await session.sendPrompt(const [TextContentBlock(text: 'plan')]);

      final plans = result.updates.whereType<PlanUpdate>().toList();
      expect(plans.length, 2);
      expect(plans.first.plan.entries.first.status, PlanEntryStatus.inProgress);
      expect(plans.last.plan.entries.first.status, PlanEntryStatus.completed);

      session.dispose();
      await client.close();
      await agent.close();
      await pair.close();
    });
  });

  group('complex: capability negotiation', () {
    test('agent advertises capabilities; client checks them', () async {
      final pair = MemoryTransportPair();
      final agent = AgentRole().handle('initialize', (p, ctx) {
        return const InitializeResponse(
          protocolVersion: ProtocolVersion.v1,
          agentCapabilities: AgentCapabilities(
            loadSession: true,
            promptCapabilities: PromptCapabilities(image: true, audio: false),
            mcpCapabilities: McpCapabilities(http: true, sse: true),
            sessionCapabilities: SessionCapabilities(
              list: CapabilityFlag(),
              delete: CapabilityFlag(),
              close: CapabilityFlag(),
            ),
            auth: AgentAuthCapabilities(logout: LogoutCapabilities()),
          ),
        ).toJson();
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);
      final resp = await client.client.initialize(
          const InitializeRequest(protocolVersion: ProtocolVersion.v1));

      expect(resp.agentCapabilities?.loadSession, isTrue);
      expect(resp.agentCapabilities?.promptCapabilities?.image, isTrue);
      expect(resp.agentCapabilities?.promptCapabilities?.audio, isFalse);
      expect(resp.agentCapabilities?.mcpCapabilities?.http, isTrue);
      expect(resp.agentCapabilities?.sessionCapabilities?.list, isNotNull);
      expect(resp.agentCapabilities?.sessionCapabilities?.close, isNotNull);
      expect(resp.agentCapabilities?.auth?.logout, isNotNull);

      await client.close();
      await agent.close();
      await pair.close();
    });

    test('client advertises fs + terminal capabilities', () async {
      final pair = MemoryTransportPair();
      Object? receivedCaps;
      final agent = AgentRole().handle('initialize', (p, ctx) {
        receivedCaps = p['clientCapabilities'];
        return const InitializeResponse(
          protocolVersion: ProtocolVersion.v1,
        ).toJson();
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);
      await client.client.initialize(const InitializeRequest(
        protocolVersion: ProtocolVersion.v1,
        clientCapabilities: ClientCapabilities(
          fs: FileSystemCapabilities(readTextFile: true, writeTextFile: true),
          terminal: true,
        ),
        clientInfo: Implementation(name: 'ide', version: '1.0'),
      ));

      final caps = receivedCaps as Map;
      expect(caps['terminal'], true);
      expect((caps['fs'] as Map)['readTextFile'], true);

      await client.close();
      await agent.close();
      await pair.close();
    });
  });

  group('complex: error propagation through full stack', () {
    test('agent returns authRequired during session/new', () async {
      final pair = MemoryTransportPair();
      final agent = AgentRole().handle('initialize', (p, ctx) {
        return const InitializeResponse(
          protocolVersion: ProtocolVersion.v1,
          authMethods: [
            AgentAuthMethod(AuthMethodAgent(id: 'm1', name: 'API'))
          ],
        ).toJson();
      }).handle('session/new', (p, ctx) {
        throw const RpcError(code: -32000, message: 'auth required');
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);
      final init = await client.client.initialize(
          const InitializeRequest(protocolVersion: ProtocolVersion.v1));
      expect(init.authMethods.first.id, 'm1');

      try {
        await client.client
            .newSession(const NewSessionRequest(cwd: '.', mcpServers: []));
        fail('should require auth');
      } on RpcError catch (e) {
        expect(e.code, -32000);
        expect(e.message, 'auth required');
      }

      await client.close();
      await agent.close();
      await pair.close();
    });

    test('agent streams partial output then errors on prompt', () async {
      final pair = MemoryTransportPair();
      final agent = AgentRole().handle('session/new', (p, ctx) {
        return const NewSessionResponse(sessionId: 's').toJson();
      }).handle('session/prompt', (p, ctx) async {
        final sessionId = p['sessionId'] as String;
        ctx.sessionUpdate(
          sessionId: sessionId,
          update: AgentMessageChunk(
            chunk: const ContentChunk(
                content: TextContentBlock(text: 'partial...')),
          ),
        );
        throw const RpcError(code: -32603, message: 'model overloaded');
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);
      final session = await Session.create(
          client, const NewSessionRequest(cwd: '.', mcpServers: []));
      try {
        await session.sendPrompt(const [TextContentBlock(text: 'go')]);
        fail('should error');
      } on RpcError catch (e) {
        expect(e.message, 'model overloaded');
      }

      session.dispose();
      await client.close();
      await agent.close();
      await pair.close();
    });
  });

  group('complex: full prompt turn with permission request', () {
    test('agent requests permission mid-turn, client allows', () async {
      final pair = MemoryTransportPair();
      final agent = AgentRole().handle('session/new', (p, ctx) {
        return const NewSessionResponse(sessionId: 's').toJson();
      }).handle('session/prompt', (p, ctx) async {
        final sessionId = p['sessionId'] as String;
        // Request permission for a tool call.
        final outcome = await ctx.requestPermission(RequestPermissionRequest(
          sessionId: sessionId,
          toolCall: const ToolCallUpdate(
              toolCallId: 'tc', title: 'Run command', kind: ToolKind.execute),
          options: const [
            PermissionOption(
                optionId: 'allow',
                name: 'Allow',
                kind: PermissionOptionKind.allowOnce),
            PermissionOption(
                optionId: 'deny',
                name: 'Deny',
                kind: PermissionOptionKind.rejectOnce),
          ],
        ));
        // Stream result based on outcome.
        final allowed =
            outcome is PermissionSelected && outcome.optionId == 'allow';
        ctx.sessionUpdate(
          sessionId: sessionId,
          update: AgentMessageChunk(
            chunk: ContentChunk(
                content: TextContentBlock(text: allowed ? 'ran' : 'blocked')),
          ),
        );
        return PromptResponse(
                stopReason: allowed ? StopReason.endTurn : StopReason.refusal)
            .toJson();
      }).connect(pair.right);

      final client = ClientRole().handleRequest('session/request_permission',
          (params, ctx) {
        return const PermissionSelected(optionId: 'allow').toJson();
      }).connect(pair.left);

      final session = await Session.create(
          client, const NewSessionRequest(cwd: '.', mcpServers: []));
      final result =
          await session.sendPrompt(const [TextContentBlock(text: 'run')]);
      expect(result.agentText, 'ran');
      expect(result.stopReason, StopReason.endTurn);

      session.dispose();
      await client.close();
      await agent.close();
      await pair.close();
    });
  });
}
