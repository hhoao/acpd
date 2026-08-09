import 'dart:async';

import 'package:acpd/acpd.dart';

/// Runs a complete in-process ACP client and agent exchange.
Future<void> runExample() async {
  final transports = _MemoryTransportPair();
  final agent = AgentRole().handle('initialize', (params, context) {
    return const InitializeResponse(
      protocolVersion: ProtocolVersion.v1,
      agentInfo: Implementation(name: 'echo-agent', version: '1.0.0'),
    ).toJson();
  }).handle('session/new', (params, context) {
    return const NewSessionResponse(sessionId: 'example-session').toJson();
  }).handle('session/prompt', (params, context) {
    final request = PromptRequest.fromJson(params);
    final text = request.prompt
        .whereType<TextContentBlock>()
        .map((block) => block.text)
        .join();
    context.sessionUpdate(
      sessionId: request.sessionId,
      update: AgentMessageChunk(
        chunk: ContentChunk(
          content: TextContentBlock(text: 'Echo: $text'),
        ),
      ),
    );
    return const PromptResponse(stopReason: StopReason.endTurn).toJson();
  }).connect(transports.agent);

  try {
    final result = await promptAgent(transports.client, 'Hello, ACP!');
    if (result.agentText != 'Echo: Hello, ACP!') {
      throw StateError('Unexpected agent response: ${result.agentText}');
    }
  } finally {
    await agent.close();
    await transports.close();
  }
}

/// Runs one ACP prompt turn over an application-provided transport.
Future<PromptTurnResult> promptAgent(
  Transport transport,
  String prompt,
) async {
  final client = ClientRole().connect(transport);
  try {
    await client.client.initialize(
      const InitializeRequest(
        protocolVersion: ProtocolVersion.v1,
        clientInfo: Implementation(name: 'acpd-example', version: '1.0.0'),
      ),
    );
    final session = await Session.create(
      client,
      const NewSessionRequest(cwd: '.', mcpServers: []),
    );
    try {
      return await session.sendPrompt(
        <ContentBlock>[TextContentBlock(text: prompt)],
      );
    } finally {
      session.dispose();
    }
  } finally {
    await client.close();
  }
}

final class _MemoryTransportPair {
  _MemoryTransportPair() {
    client = _MemoryTransport(
      name: 'client',
      sink: _clientToAgent.sink,
      source: _agentToClient.stream,
    );
    agent = _MemoryTransport(
      name: 'agent',
      sink: _agentToClient.sink,
      source: _clientToAgent.stream,
    );
  }

  late final Transport client;
  late final Transport agent;

  final _clientToAgent = StreamController<TransportFrame>.broadcast();
  final _agentToClient = StreamController<TransportFrame>.broadcast();

  Future<void> close() async {
    await client.close();
    await agent.close();
    await _clientToAgent.close();
    await _agentToClient.close();
  }
}

final class _MemoryTransport implements Transport {
  _MemoryTransport({
    required this.name,
    required StreamSink<TransportFrame> sink,
    required Stream<TransportFrame> source,
  })  : _sink = sink,
        _source = source;

  final String name;
  final StreamSink<TransportFrame> _sink;
  final Stream<TransportFrame> _source;
  final _incoming = StreamController<TransportFrame>.broadcast();

  StreamSubscription<TransportFrame>? _subscription;
  bool _closed = false;

  @override
  Stream<TransportFrame> get incoming {
    _subscription ??= _source.listen(
      _incoming.add,
      onError: _incoming.addError,
      onDone: _incoming.close,
    );
    return _incoming.stream;
  }

  @override
  void send(TransportFrame frame) {
    if (_closed) throw StateError('Transport "$name" is closed.');
    _sink.add(frame);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _subscription?.cancel();
    await _incoming.close();
  }
}
