<p align="center">
  <img src="https://raw.githubusercontent.com/agentclientprotocol/dart-sdk/main/assets/acpd-logo.png" width="120" alt="acpd 标志">
</p>

# acpd

[English](README.md) · 简体中文

[Agent Client Protocol（ACP）](https://agentclientprotocol.com/) 的平台无关 Dart SDK。

## 功能

- 完整的稳定版 ACP v1 Schema 和全部协议方法。
- 单条与批量 JSON-RPC 帧，批量响应保持顺序和分组。
- 双向并发请求、通知、扩展方法、超时和协作式取消。
- 带强类型 Context 的 `AgentRole` 与 `ClientRole`，支持请求超时和协作式取消。
- 高级 `Session` create/load/resume/close 生命周期，支持流式更新、实时模式、配置和 Prompt 结果。
- 纯 Dart：支持 VM、Flutter、Web 和 WASM，不依赖 `dart:io`。

Stdio/进程传输使用 [`acpd_io`](https://pub.dev/packages/acpd_io)，HTTP/SSE/WebSocket 使用 [`acpd_http`](https://pub.dev/packages/acpd_http)，测试 Peer 使用 [`acpd_test`](https://pub.dev/packages/acpd_test)。

## 使用

```dart
import 'package:acpd/acpd.dart';

Future<PromptTurnResult> promptAgent(
  Transport transport,
  String text,
) async {
  final client = ClientRole().connect(transport);
  try {
    await client.client.initialize(
      const InitializeRequest(
        protocolVersion: ProtocolVersion.v1,
        clientInfo: Implementation(name: 'my-client', version: '1.0.0'),
      ),
    );
    final session = await Session.create(
      client,
      const NewSessionRequest(cwd: '.', mcpServers: []),
    );
    try {
      return await session.sendPrompt(
        <ContentBlock>[TextContentBlock(text: text)],
      );
    } finally {
      session.dispose();
    }
  } finally {
    await client.close();
  }
}
```

更多内容参见包内 [`example/`](example) 和完整[工作区文档](https://github.com/agentclientprotocol/dart-sdk/blob/main/README.zh-CN.md)。

## 许可证

Apache License 2.0，参见 [LICENSE](LICENSE)。
