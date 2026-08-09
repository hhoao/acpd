import 'package:test/test.dart';
import 'package:acpd/acpd.dart';
import 'support/acpd_test_support.dart';

void main() {
  test('Session.sendPrompt collects updates and returns stopReason', () async {
    final pair = MemoryTransportPair();

    final agent = AgentRole().handle('session/new', (params, ctx) {
      return const NewSessionResponse(sessionId: 's1').toJson();
    }).handle('session/prompt', (params, ctx) async {
      ctx.sessionUpdate(
        sessionId: 's1',
        update: AgentMessageChunk(
          chunk: const ContentChunk(
            content: TextContentBlock(text: 'Hello, '),
            messageId: 'm1',
          ),
        ),
      );
      ctx.sessionUpdate(
        sessionId: 's1',
        update: AgentMessageChunk(
          chunk: const ContentChunk(
            content: TextContentBlock(text: 'world!'),
            messageId: 'm1',
          ),
        ),
      );
      return const PromptResponse(stopReason: StopReason.endTurn).toJson();
    }).connect(pair.right);

    final client = ClientRole().connect(pair.left);

    final session = await Session.create(
      client,
      const NewSessionRequest(cwd: '/tmp', mcpServers: []),
    );
    expect(session.sessionId, 's1');

    final result =
        await session.sendPrompt(const [TextContentBlock(text: 'hi')]);
    expect(result.stopReason, StopReason.endTurn);
    expect(result.agentText, 'Hello, world!');
    expect(result.updates.length, 2);
    expect(result.updates.every((u) => u is AgentMessageChunk), isTrue);

    session.dispose();
    await client.close();
    await agent.close();
    await pair.close();
  });

  test('Session.load resumes an existing session', () async {
    final pair = MemoryTransportPair();

    final agent = AgentRole().handle('session/load', (params, ctx) {
      return const LoadSessionResponse().toJson();
    }).connect(pair.right);

    final client = ClientRole().connect(pair.left);

    final session = await Session.load(
      client,
      const LoadSessionRequest(sessionId: 'existing', cwd: '/tmp'),
    );
    expect(session.sessionId, 'existing');

    session.dispose();
    await client.close();
    await agent.close();
    await pair.close();
  });
}
