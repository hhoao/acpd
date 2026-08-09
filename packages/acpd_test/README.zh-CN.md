<p align="center">
  <img src="https://raw.githubusercontent.com/agentclientprotocol/dart-sdk/main/assets/acpd-logo.png" width="120" alt="acpd 标志">
</p>

# acpd_test

[English](README.md) · 简体中文

为 [`acpd`](https://pub.dev/packages/acpd) 提供确定性的测试工具。

## 功能

- `MemoryTransportPair`：首尾相接、支持协议帧的双向内存传输。
- `MemoryLineTransportPair`：用于 Codec 测试的换行分隔 JSON 传输。
- `MockAgent` 与 `MockClient`：基于真实 `Connection` 的可编程 Peer。
- 适用于单元测试和集成测试的明确关闭语义。

## 使用

```dart
import 'package:acpd/acpd.dart';
import 'package:acpd_test/acpd_test.dart';

final pair = MemoryTransportPair();
final client = ClientRole().connect(pair.left);
final agent = AgentRole()
    .handle('echo', (params, context) => params)
    .connect(pair.right);
```

完整可运行交换见 [`example/`](example)。

## 许可证

Apache License 2.0，参见 [LICENSE](LICENSE)。
