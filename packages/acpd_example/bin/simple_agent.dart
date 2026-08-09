// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:io';
import 'package:acpd/acpd.dart';
import 'package:acpd_io/acpd_io.dart';

/// A minimal ACP agent that echoes prompts.
///
/// Run with:
///   dart run acpd_example:bin/simple_agent.dart
///
/// An ACP client (like Zed, or the bundled yolo client) can then connect to
/// this agent over stdio.
Future<void> main(List<String> args) async {
  final transport = StdioTransport(
    name: 'stdio',
    input: stdin,
    writeOutput: stdout.add,
    onClose: () async {
      await stdout.flush();
    },
  );

  final agent = AgentRole().handle('initialize', (params, ctx) {
    return const InitializeResponse(
      protocolVersion: ProtocolVersion.v1,
      agentInfo: Implementation(
        name: 'simple-agent',
        version: '0.1.0',
        title: 'Simple Echo Agent',
      ),
    ).toJson();
  }).handle('session/new', (params, ctx) {
    return const NewSessionResponse(sessionId: 'session-1').toJson();
  }).handle('session/prompt', (params, ctx) async {
    final req = PromptRequest.fromJson(params);
    final promptText = req.prompt.map(_textOf).join();

    // Stream the echo back as agent message chunks.
    ctx.sessionUpdate(
      sessionId: req.sessionId,
      update: AgentMessageChunk(
        chunk: const ContentChunk(
          content: TextContentBlock(text: 'You said: '),
          messageId: 'echo',
        ),
      ),
    );
    ctx.sessionUpdate(
      sessionId: req.sessionId,
      update: AgentMessageChunk(
        chunk: ContentChunk(
          content: TextContentBlock(text: '$promptText\n'),
          messageId: 'echo',
        ),
      ),
    );

    return const PromptResponse(stopReason: StopReason.endTurn).toJson();
  }).connect(transport);

  stderr.writeln('[simple-agent] ready on stdio');
  await agent.closed;
  await transport.close();
}

String _textOf(ContentBlock block) {
  if (block is TextContentBlock) return block.text;
  return '';
}
