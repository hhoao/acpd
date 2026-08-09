import 'package:acpd/acpd.dart';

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
