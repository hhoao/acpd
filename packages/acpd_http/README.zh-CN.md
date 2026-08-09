<p align="center">
  <img src="https://raw.githubusercontent.com/agentclientprotocol/dart-sdk/main/assets/acpd-logo.png" width="120" alt="acpd 标志">
</p>

# acpd_http

[English](README.md) · 简体中文

为 [`acpd`](https://pub.dev/packages/acpd) 提供 HTTP + 分域 SSE 和 WebSocket 客户端/服务端。

## 客户端

`AcpHttpClient` 根据 URL Scheme 自动选择传输：

- `http` / `https`：POST 请求与连接级/会话级 SSE。
- `ws` / `wss`：单条双向文本帧 WebSocket。

```dart
import 'package:acpd/acpd.dart';
import 'package:acpd_http/acpd_http.dart';

final client = await AcpHttpClient('https://agent.example').connectClient(
  ClientRole(),
);
```

传入的 URL 已经是准确 ACP Endpoint 时使用 `AcpHttpClient.withEndpoint`；否则默认自动追加 `/acp`。

## 服务端

```dart
import 'dart:io';

import 'package:acpd/acpd.dart';
import 'package:acpd_http/acpd_http.dart';

final server = AcpHttpServer(
  () => AgentRole().handle('initialize', (params, context) {
    return const InitializeResponse(
      protocolVersion: ProtocolVersion.v1,
      agentInfo: Implementation(name: 'my-agent', version: '1.0.0'),
    ).toJson();
  }),
  authorize: (request) => request.headers.value('authorization') != null,
);

await server.listen(InternetAddress.loopbackIPv4, 8080);
```

服务端支持 POST、SSE、WebSocket Upgrade、连接删除、健康检查、CORS、鉴权回调、Body/队列限制、初始化超时、批量帧和并发会话隔离。ACPD 不读取 Keychain，也不存储凭据。

本包支持 Dart VM 和 Flutter 原生平台，不支持 Web。可运行示例见 [`example/`](example)。

## 许可证

Apache License 2.0，参见 [LICENSE](LICENSE)。
