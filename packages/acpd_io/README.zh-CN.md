<p align="center">
  <img src="https://raw.githubusercontent.com/agentclientprotocol/dart-sdk/main/assets/acpd-logo.png" width="120" alt="acpd 标志">
</p>

# acpd_io

[English](README.md) · 简体中文

为 [`acpd`](https://pub.dev/packages/acpd) 提供生产级 `dart:io` 传输。

## 功能

- 当前进程或外部进程可用的 `StdioTransport`。
- `AcpAgent` 子进程启动、进程树清理、退出状态和有界 stderr 尾部记录。
- `AcpAgentConfig` 命令解析、环境变量、工作目录、JSON 和链式配置。
- 按行分隔的 JSON 帧，以及可恢复的畸形帧错误报告。
- 不改变协议字节的可选入站/出站行追踪。

## 使用

```dart
import 'package:acpd/acpd.dart';
import 'package:acpd_io/acpd_io.dart';

final agent = await AcpAgent.start(
  const AcpAgentConfig(command: 'my-acp-agent', args: ['--stdio']),
);
final client = ClientRole().connect(agent.transport);

try {
  // 初始化并使用 ACP 客户端。
} finally {
  await client.close();
  await agent.close();
}
```

本包支持 Dart VM 和 Flutter 原生平台，不支持 Web。可运行示例见 [`example/`](example)。

## 许可证

Apache License 2.0，参见 [LICENSE](LICENSE)。
