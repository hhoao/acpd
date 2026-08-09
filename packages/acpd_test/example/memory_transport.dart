import 'package:acpd/acpd.dart';
import 'package:acpd_test/acpd_test.dart';

Future<String> runExchange() async {
  final pair = MemoryTransportPair();
  final client = ClientRole().connect(pair.left);
  final agent = AgentRole()
      .handle('echo', (params, context) => params)
      .connect(pair.right);

  try {
    final response = await client.connection.sendRequest<Map<String, Object?>>(
      'echo',
      params: const <String, Object?>{'value': 'hello'},
      mapResult: (value) => Map<String, Object?>.from(value! as Map),
    );
    return response['value']! as String;
  } finally {
    await client.close();
    await agent.close();
    await pair.close();
  }
}
