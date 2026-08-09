import 'dart:io';

import 'package:acpd/acpd.dart';
import 'package:acpd_http/acpd_http.dart';

Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    stderr.writeln('Usage: dart run example/client.dart ACP_ENDPOINT');
    exitCode = 64;
    return;
  }

  final client = await AcpHttpClient(arguments.single).connectClient(
    ClientRole(),
  );
  try {
    final initialized = await client.client.initialize(
      const InitializeRequest(
        protocolVersion: ProtocolVersion.v1,
        clientInfo: Implementation(
          name: 'acpd-http-example',
          version: '1.0.0',
        ),
      ),
    );
    stdout.writeln(initialized.agentInfo?.name ?? 'ACP agent');
  } finally {
    await client.close();
  }
}
