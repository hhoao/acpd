import 'dart:io';

import 'package:acpd/acpd.dart';

import 'http_sse_client_transport.dart';
import 'web_socket_client_transport.dart';

/// Creates an ACP client transport from one remote endpoint.
///
/// `http` and `https` URLs use POST + SSE. `ws` and `wss` URLs use a single
/// WebSocket. Unless [exactEndpoint] is true, `/acp` is appended to a URL that
/// does not already end in `/acp`.
final class AcpHttpClient {
  AcpHttpClient(
    String baseUrl, {
    Map<String, String> headers = const {},
    Duration requestTimeout = const Duration(seconds: 30),
    HttpClient? httpClient,
  }) : this._(
          _resolveEndpoint(baseUrl, exact: false),
          headers: headers,
          requestTimeout: requestTimeout,
          httpClient: httpClient,
        );

  /// Creates a client for the exact endpoint URL without appending `/acp`.
  AcpHttpClient.withEndpoint(
    String endpoint, {
    Map<String, String> headers = const {},
    Duration requestTimeout = const Duration(seconds: 30),
    HttpClient? httpClient,
  }) : this._(
          _resolveEndpoint(endpoint, exact: true),
          headers: headers,
          requestTimeout: requestTimeout,
          httpClient: httpClient,
        );

  AcpHttpClient._(
    this.endpoint, {
    required Map<String, String> headers,
    required this.requestTimeout,
    required this.httpClient,
  }) : headers = Map<String, String>.unmodifiable(headers) {
    if (requestTimeout <= Duration.zero) {
      throw ArgumentError.value(requestTimeout, 'requestTimeout');
    }
  }

  /// Resolved ACP endpoint.
  final Uri endpoint;

  /// Headers applied to every HTTP request or the WebSocket handshake.
  final Map<String, String> headers;

  /// Timeout for connection setup and finite HTTP responses.
  final Duration requestTimeout;

  /// Optional caller-owned HTTP client used by HTTP(S) transports.
  final HttpClient? httpClient;

  /// Opens the physical transport selected by [endpoint].
  Future<Transport> connect() async {
    switch (endpoint.scheme) {
      case 'http':
      case 'https':
        return HttpSseClientTransport(
          endpoint: endpoint,
          headers: headers,
          requestTimeout: requestTimeout,
          httpClient: httpClient,
        );
      case 'ws':
      case 'wss':
        if (httpClient != null) {
          throw ArgumentError(
            'httpClient is only supported for HTTP(S) ACP endpoints.',
          );
        }
        return WebSocketClientTransport.connect(
          endpoint,
          headers: headers,
          timeout: requestTimeout,
        );
      default:
        throw ArgumentError.value(
          endpoint,
          'endpoint',
          'ACP remote endpoints must use http, https, ws, or wss.',
        );
    }
  }

  /// Opens the transport and connects a client-side ACP [role].
  ///
  /// This is the shortest path for editor, console, and automation clients:
  /// the returned connection exposes typed agent calls through
  /// [ClientConnection.client].
  Future<ClientConnection> connectClient(ClientRole role) async =>
      role.connect(await connect());

  /// Opens the transport and connects an agent-side ACP [role].
  ///
  /// Most remote consumers use [connectClient]; this counterpart supports
  /// proxies and agents that intentionally initiate a remote transport.
  Future<AgentConnection> connectAgent(AgentRole role) async =>
      role.connect(await connect());
}

Uri _resolveEndpoint(String value, {required bool exact}) {
  final endpoint = Uri.parse(value);
  if (!endpoint.hasScheme || endpoint.host.isEmpty) {
    throw ArgumentError.value(
        value, 'endpoint', 'A valid absolute URL is required.');
  }
  if (exact) return endpoint;
  final trimmed = endpoint.path.replaceFirst(RegExp(r'/+$'), '');
  final path = trimmed.endsWith('/acp')
      ? trimmed
      : trimmed.isEmpty
          ? '/acp'
          : '$trimmed/acp';
  return endpoint.replace(path: path, fragment: '');
}
