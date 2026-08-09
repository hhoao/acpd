# Changelog

## 0.1.0

- Complete stable ACP v1 schema and typed contexts.
- Frame-aware JSON-RPC with batching, bidirectional concurrency, errors,
  timeouts, and cooperative cancellation.
- Agent/client roles and high-level session lifecycle.
- Typed client requests expose transport-level timeouts with cooperative peer
  cancellation.
- High-level sessions support resume, close, mode and config changes while
  keeping mode and config state synchronized with streamed updates.
