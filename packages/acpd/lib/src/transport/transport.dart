/// Transport abstraction for ACP connections.
///
/// A [Transport] is the bidirectional channel a [Connection] reads from and
/// writes to. The core package defines only the interface; concrete
/// implementations (stdio, HTTP/SSE, in-memory) live in companion packages.
library;

import '../jsonrpc/frame.dart';

/// A bidirectional framed JSON-RPC transport channel.
///
/// Implementations provide:
/// - [incoming]: a stream of complete JSON-RPC frames from the peer.
/// - [send]: sends one complete frame to the peer.
/// - [close]: terminates the channel, releasing resources.
abstract interface class Transport {
  /// The stream of complete frames received from the peer.
  Stream<TransportFrame> get incoming;

  /// Sends one complete frame to the peer.
  void send(TransportFrame frame);

  /// Closes the transport, completing [incoming] and rejecting pending sends.
  Future<void> close();
}

/// A transport that exchanges raw JSON lines (newline-delimited JSON).
///
/// Most ACP transports (stdio, HTTP/SSE) carry newline-delimited JSON. This
/// interface lets a codec layer sit between raw bytes and [Transport] without
/// forcing every implementation to re-derive the framing.
abstract interface class LineTransport implements Transport {}
