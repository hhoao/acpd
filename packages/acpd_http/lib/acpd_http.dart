/// HTTP/SSE and WebSocket transports for acpd.
///
/// Use [AcpHttpClient] with either an HTTP(S) or WebSocket URL. HTTP(S)
/// connections use the ACP POST + SSE transport; WebSocket URLs use one
/// bidirectional text-frame connection.
library;

export 'src/acp_http_client.dart';
export 'src/acp_http_server.dart';
export 'src/http_sse_client_transport.dart';
export 'src/server_options.dart';
export 'src/web_socket_client_transport.dart';
