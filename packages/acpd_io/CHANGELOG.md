# Changelog

## 0.1.0

- Stdio and line-buffered JSON transports.
- ACP subprocess launch, tracing, stderr tail, exit lifecycle, and process-tree
  cleanup.
- Strict command-string parsing rejects unterminated quotes and escapes.
- Agent configuration equality and hashing remain consistent across argument
  lengths and environment insertion order.
- Stderr retention enforces the documented 64 KiB byte ceiling without
  corrupting split UTF-8 sequences.
