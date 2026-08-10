import 'package:test/test.dart';
import 'package:acpd/acpd.dart';
import 'package:acpd_test/acpd_test.dart';

void main() {
  test('MockAgent lets a client call agent methods', () async {
    final mock = MockAgent();
    mock.connection.onRequest('initialize', (params) {
      return const InitializeResponse(
        protocolVersion: ProtocolVersion.v1,
        agentInfo: Implementation(name: 'mock', version: '1.0'),
      ).toJson();
    });

    final client = ClientRole().connect(mock.clientTransport);
    final resp = await client.client.initialize(const InitializeRequest(
      protocolVersion: ProtocolVersion.v1,
    ));
    expect(resp.agentInfo?.name, 'mock');

    await client.close();
    await mock.close();
  });

  test('MockClient lets an agent call client methods', () async {
    final mock = MockClient();
    mock.connection.onRequest('session/request_permission', (params) {
      return const RequestPermissionResponse(
        outcome: PermissionCancelled(),
      ).toJson();
    });

    final agent = AgentRole().connect(mock.agentTransport);
    final outcome =
        await agent.agent.requestPermission(const RequestPermissionRequest(
      sessionId: 's1',
      toolCall: ToolCallUpdate(toolCallId: 'tc', title: 'x'),
      options: [],
    ));
    expect(outcome, isA<PermissionCancelled>());

    await agent.close();
    await mock.close();
  });
}
