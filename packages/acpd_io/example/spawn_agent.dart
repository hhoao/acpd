import 'dart:io';

import 'package:acpd/acpd.dart';
import 'package:acpd_io/acpd_io.dart';

Future<void> main(List<String> arguments) async {
  if (arguments.isEmpty) {
    stderr.writeln('Usage: dart run example/spawn_agent.dart AGENT [ARGS...]');
    exitCode = 64;
    return;
  }

  final agent = await AcpAgent.start(
    AcpAgentConfig(command: arguments.first, args: arguments.skip(1).toList()),
  );
  final client = ClientRole().connect(agent.transport);
  try {
    final initialized = await client.client.initialize(
      const InitializeRequest(
        protocolVersion: ProtocolVersion.v1,
        clientInfo: Implementation(name: 'acpd-io-example', version: '1.0.0'),
      ),
    );
    stdout.writeln(initialized.agentInfo?.name ?? 'ACP agent');
  } finally {
    await client.close();
    await agent.close();
  }
}
