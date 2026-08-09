import 'package:test/test.dart';
import 'package:acpd/acpd.dart';
import 'support/acpd_test_support.dart';

void main() {
  group('Session.cancel', () {
    test('sends session/cancel notification', () async {
      final pair = MemoryTransportPair();
      var cancelled = false;
      final agent = AgentRole().handle('session/new', (p, ctx) {
        return const NewSessionResponse(sessionId: 's').toJson();
      }).connect(pair.right);
      agent.connection.onNotification('session/cancel', (params) {
        cancelled = (params as Map)['sessionId'] == 's';
      });

      final client = ClientRole().connect(pair.left);
      final session = await Session.create(
          client, const NewSessionRequest(cwd: '.', mcpServers: []));
      session.cancel();
      await Future<void>.delayed(Duration.zero);
      expect(cancelled, isTrue);

      session.dispose();
      await client.close();
      await agent.close();
      await pair.close();
    });
  });

  group('Session background update buffering', () {
    test('updates arriving before sendPrompt are carried into the turn',
        () async {
      final pair = MemoryTransportPair();
      final agent = AgentRole().handle('session/new', (p, ctx) {
        // Send a background update immediately on session creation.
        ctx.sessionUpdate(
          sessionId: 's1',
          update: AgentMessageChunk(
            chunk: const ContentChunk(content: TextContentBlock(text: 'early')),
          ),
        );
        return const NewSessionResponse(sessionId: 's1').toJson();
      }).handle('session/prompt', (p, ctx) {
        return const PromptResponse(stopReason: StopReason.endTurn).toJson();
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);
      final session = await Session.create(
          client, const NewSessionRequest(cwd: '.', mcpServers: []));
      await Future<void>.delayed(Duration.zero);

      final result =
          await session.sendPrompt(const [TextContentBlock(text: 'go')]);
      expect(result.agentText, 'early');

      session.dispose();
      await client.close();
      await agent.close();
      await pair.close();
    });
  });

  group('PromptTurnResult accessors', () {
    test('toolCalls and toolCallUpdates are collected', () async {
      final pair = MemoryTransportPair();
      final agent = AgentRole().handle('session/new', (p, ctx) {
        return const NewSessionResponse(sessionId: 's').toJson();
      }).handle('session/prompt', (p, ctx) {
        ctx.sessionUpdate(
          sessionId: 's',
          update: ToolCallUpdateSession(
            toolCall: const ToolCall(
                toolCallId: 'tc1', title: 'Run', kind: ToolKind.execute),
          ),
        );
        ctx.sessionUpdate(
          sessionId: 's',
          update: ToolCallStatusUpdate(
            update: const ToolCallUpdate(
                toolCallId: 'tc1', status: ToolCallStatus.completed),
          ),
        );
        return const PromptResponse(stopReason: StopReason.endTurn).toJson();
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);
      final session = await Session.create(
          client, const NewSessionRequest(cwd: '.', mcpServers: []));
      final result =
          await session.sendPrompt(const [TextContentBlock(text: 'x')]);

      expect(result.toolCalls.length, 1);
      expect(result.toolCalls.first.toolCall.toolCallId, 'tc1');
      expect(result.toolCallUpdates.length, 1);
      expect(
          result.toolCallUpdates.first.update.status, ToolCallStatus.completed);

      session.dispose();
      await client.close();
      await agent.close();
      await pair.close();
    });

    test('userText collects user message chunks', () async {
      final pair = MemoryTransportPair();
      final agent = AgentRole().handle('session/new', (p, ctx) {
        return const NewSessionResponse(sessionId: 's').toJson();
      }).handle('session/prompt', (p, ctx) {
        ctx.sessionUpdate(
          sessionId: 's',
          update: UserMessageChunk(
            chunk:
                const ContentChunk(content: TextContentBlock(text: 'echoed')),
          ),
        );
        return const PromptResponse(stopReason: StopReason.endTurn).toJson();
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);
      final session = await Session.create(
          client, const NewSessionRequest(cwd: '.', mcpServers: []));
      final result =
          await session.sendPrompt(const [TextContentBlock(text: 'q')]);
      expect(result.userText, 'echoed');

      session.dispose();
      await client.close();
      await agent.close();
      await pair.close();
    });
  });

  group('stop-reason coverage', () {
    for (final reason in StopReason.values) {
      test('turn ends with $reason', () async {
        final pair = MemoryTransportPair();
        final agent = AgentRole().handle('session/new', (p, ctx) {
          return const NewSessionResponse(sessionId: 's').toJson();
        }).handle('session/prompt', (p, ctx) {
          return PromptResponse(stopReason: reason).toJson();
        }).connect(pair.right);

        final client = ClientRole().connect(pair.left);
        final session = await Session.create(
            client, const NewSessionRequest(cwd: '.', mcpServers: []));
        final result =
            await session.sendPrompt(const [TextContentBlock(text: 'hi')]);
        expect(result.stopReason, reason);

        session.dispose();
        await client.close();
        await agent.close();
        await pair.close();
      });
    }
  });

  group('Session.load', () {
    test('creates a session bound to the loaded id', () async {
      final pair = MemoryTransportPair();
      final agent = AgentRole().handle('session/load', (p, ctx) {
        return const LoadSessionResponse().toJson();
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);
      final session = await Session.load(
          client, const LoadSessionRequest(sessionId: 'loaded', cwd: '.'));
      expect(session.sessionId, 'loaded');

      session.dispose();
      await client.close();
      await agent.close();
      await pair.close();
    });
  });

  group('Session lifecycle management', () {
    test('resume, mode, config, and close use typed session APIs', () async {
      final pair = MemoryTransportPair();
      var selectedMode = '';
      var closed = false;
      final agent = AgentRole().handle('session/resume', (params, ctx) {
        return const ResumeSessionResponse(
          modes: SessionModeState(
            currentModeId: 'normal',
            availableModes: [
              SessionMode(id: 'normal', name: 'Normal'),
              SessionMode(id: 'plan', name: 'Plan'),
            ],
          ),
          configOptions: [
            SessionConfigBooleanOption(
              id: 'thinking',
              name: 'Thinking',
              currentValue: false,
            ),
          ],
        ).toJson();
      }).handle('session/set_mode', (params, ctx) {
        selectedMode = params['modeId']! as String;
        return const SetSessionModeResponse().toJson();
      }).handle('session/set_config_option', (params, ctx) {
        return const SetSessionConfigOptionResponse(
          configOptions: [
            SessionConfigBooleanOption(
              id: 'thinking',
              name: 'Thinking',
              currentValue: true,
            ),
          ],
        ).toJson();
      }).handle('session/close', (params, ctx) {
        closed = true;
        return const CloseSessionResponse().toJson();
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);
      final session = await Session.resume(
        client,
        const ResumeSessionRequest(sessionId: 'resumed', cwd: '.'),
      );

      expect(session.sessionId, 'resumed');
      expect(session.modes?.currentModeId, 'normal');
      await session.setMode('plan');
      expect(selectedMode, 'plan');
      expect(session.modes?.currentModeId, 'plan');

      final options = await session.setConfigOption(
        const SetBooleanConfigOption(
          sessionId: 'resumed',
          configId: 'thinking',
          value: true,
        ),
      );
      expect(
        (options.single as SessionConfigBooleanOption).currentValue,
        isTrue,
      );

      await session.close();
      expect(closed, isTrue);
      await client.close();
      await agent.close();
      await pair.close();
    });

    test('session updates keep mode and config state current', () async {
      final pair = MemoryTransportPair();
      final agent = AgentRole().handle('session/new', (params, ctx) {
        return const NewSessionResponse(
          sessionId: 's',
          modes: SessionModeState(
            currentModeId: 'normal',
            availableModes: [
              SessionMode(id: 'normal', name: 'Normal'),
              SessionMode(id: 'plan', name: 'Plan'),
            ],
          ),
        ).toJson();
      }).handle('session/prompt', (params, ctx) {
        ctx.sessionUpdate(
          sessionId: 's',
          update: CurrentModeSessionUpdate(currentModeId: 'plan'),
        );
        ctx.sessionUpdate(
          sessionId: 's',
          update: ConfigOptionSessionUpdate(
            configOptions: const [
              SessionConfigBooleanOption(
                id: 'thinking',
                name: 'Thinking',
                currentValue: true,
              ),
            ],
          ),
        );
        return const PromptResponse(
          stopReason: StopReason.endTurn,
        ).toJson();
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);
      final session = await Session.create(
        client,
        const NewSessionRequest(cwd: '.', mcpServers: []),
      );
      await session.sendPrompt(const [TextContentBlock(text: 'go')]);

      expect(session.modes?.currentModeId, 'plan');
      expect(
        (session.configOptions.single as SessionConfigBooleanOption)
            .currentValue,
        isTrue,
      );

      session.dispose();
      await client.close();
      await agent.close();
      await pair.close();
    });
  });
}
