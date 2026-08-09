<p align="center">
  <img src="https://raw.githubusercontent.com/agentclientprotocol/dart-sdk/main/assets/acpd-logo.png" width="120" alt="acpd logo">
</p>

# acpd_test

English · [简体中文](README.zh-CN.md)

Deterministic test utilities for [`acpd`](https://pub.dev/packages/acpd).

## Features

- `MemoryTransportPair`: two frame-aware transports wired back-to-back.
- `MemoryLineTransportPair`: newline-delimited JSON transport pair for codec tests.
- `MockAgent` and `MockClient`: programmable peers backed by real `Connection` instances.
- Explicit close behavior suitable for unit and integration tests.

## Usage

```dart
import 'package:acpd/acpd.dart';
import 'package:acpd_test/acpd_test.dart';

final pair = MemoryTransportPair();
final client = ClientRole().connect(pair.left);
final agent = AgentRole()
    .handle('echo', (params, context) => params)
    .connect(pair.right);

try {
  final result = await client.connection.sendRequest<Map<String, Object?>>(
    'echo',
    params: const <String, Object?>{'value': 'hello'},
    mapResult: (value) => Map<String, Object?>.from(value! as Map),
  );
  print(result['value']);
} finally {
  await client.close();
  await agent.close();
  await pair.close();
}
```

See the package [`example/`](example) for a complete runnable exchange.

## License

Apache License 2.0. See [LICENSE](LICENSE).
