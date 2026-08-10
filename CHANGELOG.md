# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- Initial public release of the `acpd` workspace.
- `acpd` core package: full ACP v1 schema types (enums, content blocks, tool
  calls, session updates, capabilities, all request/response pairs), JSON-RPC
  2.0 engine (request/response correlation, notifications, `$/cancel_request`
  cancellation, error codes), fully typed `AgentRole`/`ClientRole` handlers,
  and a high-level `Session` helper.
- `acpd_io`: `StdioTransport`, `LineBufferedCodec`, and `AcpAgent` subprocess
  management.
- `acpd_http`: HTTP + scoped SSE and WebSocket clients and servers, with
  authorization, CORS, health checks, body/queue limits, session routing, and
  batch-frame preservation.
- `acpd_test`: `MemoryTransportPair`, `MemoryLineTransportPair`, `MockAgent`,
  `MockClient`.
- `acpd_example`: `simple_agent` and `yolo_client` example apps.
- Comprehensive unit and integration test suites for schema round-trips, the
  JSON-RPC engine, role interactions, the session helper, and transports.
- English and Simplified Chinese documentation, runnable package examples,
  cross-platform CI, and the ACPD project logo.
