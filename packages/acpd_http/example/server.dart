import 'dart:io';

import 'package:acpd/acpd.dart';
import 'package:acpd_http/acpd_http.dart';

Future<void> main() async {
  final server = AcpHttpServer(
    () => AgentRole().handle('initialize', (params, context) {
      return const InitializeResponse(
        protocolVersion: ProtocolVersion.v1,
        agentInfo: Implementation(
          name: 'acpd-http-example-agent',
          version: '1.0.0',
        ),
      ).toJson();
    }),
  );

  await server.listen(InternetAddress.loopbackIPv4, 8080);
  stdout.writeln(server.endpoint);
}
