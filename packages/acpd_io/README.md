<p align="center">
  <img src="https://raw.githubusercontent.com/agentclientprotocol/dart-sdk/main/assets/acpd-logo.png" width="120" alt="acpd logo">
</p>

# acpd_io

English · [简体中文](README.zh-CN.md)

Production `dart:io` transports for [`acpd`](https://pub.dev/packages/acpd).

## Features

- `StdioTransport` for the current process or an externally managed process.
- `AcpAgent` subprocess launch, process-tree cleanup, exit tracking, and bounded stderr tail.
- `AcpAgentConfig` command parsing, environment, working directory, JSON, and fluent configuration.
- Line-delimited JSON framing with recoverable malformed-frame reporting.
- Optional inbound/outbound line tracing without changing protocol bytes.

## Usage

```dart
import 'package:acpd/acpd.dart';
import 'package:acpd_io/acpd_io.dart';

final agent = await AcpAgent.start(
  const AcpAgentConfig(
    command: 'my-acp-agent',
    args: ['--stdio'],
  ),
);
final client = ClientRole().connect(agent.transport);

try {
  // Initialize and use the ACP client.
} finally {
  await client.close();
  await agent.close();
}
```

This package supports Dart VM and native Flutter platforms. It does not support Web.

See the package [`example/`](example) for a runnable command-line client.

## License

Apache License 2.0. See [LICENSE](LICENSE).
