import 'dart:async';
import 'package:test/test.dart';
import 'package:acpd/acpd.dart';
import 'support/acpd_test_support.dart';

void main() {
  group('integration: concurrent sessions on one connection', () {
    test('two sessions share one connection without cross-talk', () async {
      final pair = MemoryTransportPair();
      final sessions = <String, String>{};
      final agent = AgentRole().handle('session/new', (p, ctx) {
        final id = 'session-${sessions.length + 1}';
        sessions[id] = id;
        return NewSessionResponse(sessionId: id).toJson();
      }).handle('session/prompt', (p, ctx) async {
        final req = PromptRequest.fromJson(p);
        ctx.sessionUpdate(
          sessionId: req.sessionId,
          update: AgentMessageChunk(
            chunk: ContentChunk(
              content: TextContentBlock(text: 'reply to ${req.sessionId}'),
            ),
          ),
        );
        return const PromptResponse(stopReason: StopReason.endTurn).toJson();
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);
      final s1 = await Session.create(
          client, const NewSessionRequest(cwd: '.', mcpServers: []));
      final s2 = await Session.create(
          client, const NewSessionRequest(cwd: '.', mcpServers: []));

      expect(s1.sessionId, isNot(equals(s2.sessionId)));

      final r1Future = s1.sendPrompt(const [TextContentBlock(text: 'a')]);
      final r2Future = s2.sendPrompt(const [TextContentBlock(text: 'b')]);
      final results = await Future.wait([r1Future, r2Future]);

      expect(results[0].agentText, 'reply to ${s1.sessionId}');
      expect(results[1].agentText, 'reply to ${s2.sessionId}');

      s1.dispose();
      s2.dispose();
      await client.close();
      await agent.close();
      await pair.close();
    });
  });

  group('integration: connection lifecycle', () {
    test('graceful close during a turn rejects the pending prompt', () async {
      final pair = MemoryTransportPair();
      final agent = AgentRole().handle('session/new', (p, ctx) {
        return const NewSessionResponse(sessionId: 's').toJson();
      }).handle('session/prompt', (p, ctx) {
        // Never resolves.
        return Completer<Object?>().future;
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);
      final session = await Session.create(
          client, const NewSessionRequest(cwd: '.', mcpServers: []));

      Object? caught;
      final promptFuture =
          session.sendPrompt(const [TextContentBlock(text: 'x')]);
      promptFuture.catchError((e) {
        caught = e;
        return const PromptTurnResult(
            stopReason: StopReason.cancelled, updates: []);
      });
      await Future<void>.delayed(Duration.zero);

      // Close the client connection mid-turn.
      await client.close();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(caught, isNotNull);

      session.dispose();
      await agent.close();
      await pair.close();
    });

    test('new connection after close works independently', () async {
      final pair1 = MemoryTransportPair();
      final agent1 = AgentRole().handle('initialize', (p, ctx) {
        return const InitializeResponse(
          protocolVersion: ProtocolVersion.v1,
          agentInfo: Implementation(name: 'a1', version: '1'),
        ).toJson();
      }).connect(pair1.right);
      final client1 = ClientRole().connect(pair1.left);
      final r1 = await client1.client.initialize(
          const InitializeRequest(protocolVersion: ProtocolVersion.v1));
      expect(r1.agentInfo?.name, 'a1');
      await client1.close();
      await agent1.close();
      await pair1.close();

      // Second connection on a fresh pair.
      final pair2 = MemoryTransportPair();
      final agent2 = AgentRole().handle('initialize', (p, ctx) {
        return const InitializeResponse(
          protocolVersion: ProtocolVersion.v1,
          agentInfo: Implementation(name: 'a2', version: '2'),
        ).toJson();
      }).connect(pair2.right);
      final client2 = ClientRole().connect(pair2.left);
      final r2 = await client2.client.initialize(
          const InitializeRequest(protocolVersion: ProtocolVersion.v1));
      expect(r2.agentInfo?.name, 'a2');
      await client2.close();
      await agent2.close();
      await pair2.close();
    });
  });
}
