<p align="center">
  <img src="assets/acpd-logo.png" width="144" alt="acpd 标志">
</p>

# acpd — Dart Agent Client Protocol SDK

[![CI](https://github.com/fluttercandies/acpd/actions/workflows/ci.yml/badge.svg)](https://github.com/fluttercandies/acpd/actions/workflows/ci.yml)
[![pub package](https://img.shields.io/pub/v/acpd.svg)](https://pub.dev/packages/acpd)
[![license](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

[English](README.md) · 简体中文

面向生产环境的 Dart [Agent Client Protocol（ACP）](https://agentclientprotocol.com/) SDK。ACP 是连接代码编辑器与 AI 编程 Agent 的开放协议。本项目参照官方 [Rust SDK](https://github.com/agentclientprotocol/rust-sdk) 实现，当前完整支持稳定版 ACP v1。

## 包结构

| 包 | 平台 | 用途 |
| --- | --- | --- |
| [`acpd`](packages/acpd) | Dart VM、Flutter、Web、WASM | 完整 ACP v1 Schema、支持批量帧的 JSON-RPC、取消、角色封装和高级会话 API。 |
| [`acpd_io`](packages/acpd_io) | Dart VM、Flutter 原生平台 | Stdio、行帧、子进程启动、stderr 尾部记录、链路追踪和进程树清理。 |
| [`acpd_http`](packages/acpd_http) | Dart VM、Flutter 原生平台 | HTTP + 分域 SSE、WebSocket 客户端和服务端，以及鉴权、CORS、资源限制和会话路由。 |
| [`acpd_test`](packages/acpd_test) | `acpd` 支持的全部平台 | 内存传输对和可编程 Mock Peer。 |
| [`acpd_example`](packages/acpd_example) | Dart VM | 可直接运行的 Stdio Agent 和客户端。 |

## 安装

只添加应用实际需要的传输包：

```bash
dart pub add acpd
dart pub add acpd_io       # Stdio 和本地进程
dart pub add acpd_http     # HTTP/SSE 和 WebSocket
```

## 客户端快速开始

```dart
import 'package:acpd/acpd.dart';
import 'package:acpd_io/acpd_io.dart';

Future<void> main() async {
  final agent = await AcpAgent.start(
    const AcpAgentConfig(command: 'my-agent'),
  );
  final client = ClientRole()
      .onRequestPermission((context, request, cancellation) {
        return const RequestPermissionResponse(
          outcome: PermissionCancelled(),
        );
      })
      .connect(agent.transport);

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
      final turn = await session.sendPrompt(
        const <ContentBlock>[TextContentBlock(text: '你好！')],
      );
      print(turn.agentText);
    } finally {
      session.dispose();
    }
  } finally {
    await client.close();
    await agent.close();
  }
}
```

连接远程 Agent 时，将 `agent.transport` 替换为：

```dart
final transport = await AcpHttpClient('https://agent.example').connect();
```

## 协议覆盖

- 完整的稳定版 ACP v1 Schema 和强类型请求/响应模型。
- `AgentRole` 与 `ClientRole` 为全部稳定版 ACP v1 方法提供强类型 Handler；
  raw Handler 仅用于协议扩展。
- 单条与批量 JSON-RPC 帧，批量响应保持顺序和分组。
- 双向并发请求、通知、超时和协作式取消。
- 会话创建/加载、Prompt Turn、流式更新、模式、配置、权限、文件系统和终端 API。
- Stdio/进程、HTTP + 分域 SSE、WebSocket 传输。
- HTTP 服务端鉴权、CORS、健康检查、Body/队列限制、连接级与会话级路由。
- 显式错误流和有界进程 stderr 捕获，不向远端泄漏 Handler 内部错误。

## 安全模型

ACPD 不读取 Keychain，也不持久化凭据。应用通过 `AcpHttpServer.authorize` 自行检查每个 HTTP/WebSocket 请求；传输 Header 和进程环境变量始终由调用方控制。

## 环境要求

- Dart `>=3.5.0 <4.0.0`
- 在 Flutter 中使用时要求 Flutter `>=3.24.0`

## 开发与验证

```bash
dart pub get
dart run melos bootstrap
dart fix --apply
dart format .
dart analyze
dart run melos run test --no-select
```

## 许可证

Apache License 2.0，与官方 ACP SDK 保持一致。
