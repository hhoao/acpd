/// Configuration for [AcpHttpServer].
library;

import 'package:acpd/acpd.dart';

import 'protocol.dart';

/// Creates one independent agent role per remote ACP connection.
typedef AcpAgentFactory = AgentRole Function();

/// Cross-origin policy for the ACP HTTP endpoint.
sealed class CorsOptions {
  const CorsOptions();

  /// Disables browser cross-origin access while allowing non-browser clients.
  const factory CorsOptions.disabled() = DisabledCors;

  /// Allows any browser origin.
  const factory CorsOptions.allowAnyOrigin() = AllowAnyOriginCors;

  /// Allows only the exact browser [origins].
  factory CorsOptions.allowOrigins(Iterable<String> origins) {
    final values = origins.map(_validateOrigin).toSet();
    if (values.isEmpty) {
      throw ArgumentError.value(origins, 'origins', 'Must not be empty.');
    }
    return AllowOriginsCors(values);
  }

  /// Whether a request with [origin] is allowed.
  bool allows(String? origin);

  /// The value for `Access-Control-Allow-Origin`, when one should be emitted.
  String? responseOrigin(String? origin);
}

/// Browser cross-origin requests are disabled.
final class DisabledCors extends CorsOptions {
  const DisabledCors();

  @override
  bool allows(String? origin) => origin == null;

  @override
  String? responseOrigin(String? origin) => null;
}

/// Every browser origin is allowed.
final class AllowAnyOriginCors extends CorsOptions {
  const AllowAnyOriginCors();

  @override
  bool allows(String? origin) => true;

  @override
  String? responseOrigin(String? origin) => origin == null ? null : '*';
}

/// Only a fixed set of exact browser origins is allowed.
final class AllowOriginsCors extends CorsOptions {
  AllowOriginsCors(Iterable<String> origins)
      : origins = Set<String>.unmodifiable(origins);

  /// Allowed normalized origins.
  final Set<String> origins;

  @override
  bool allows(String? origin) => origin == null || origins.contains(origin);

  @override
  String? responseOrigin(String? origin) =>
      origin != null && origins.contains(origin) ? origin : null;
}

/// Runtime options for an ACP HTTP/SSE/WebSocket server.
final class ServerOptions {
  const ServerOptions({
    this.path = '/acp',
    this.cors = const CorsOptions.disabled(),
    this.healthEndpoint = true,
    this.maximumBodyBytes = defaultMaximumBodyBytes,
    this.maximumQueuedBytes = defaultMaximumBodyBytes,
    this.initializeTimeout = const Duration(seconds: 30),
  });

  /// Exact endpoint path served by the server.
  final String path;

  /// Browser cross-origin policy. Disabled by default.
  final CorsOptions cors;

  /// Whether `GET /health` returns `ok`.
  final bool healthEndpoint;

  /// Maximum accepted POST body size.
  final int maximumBodyBytes;

  /// Maximum buffered outbound bytes per connection or session stream.
  final int maximumQueuedBytes;

  /// Maximum time to wait for an initialize response from the agent.
  final Duration initializeTimeout;

  /// Validates the complete option set.
  void validate() {
    if (!path.startsWith('/') || path.length < 2 || path.contains('?')) {
      throw ArgumentError.value(
        path,
        'path',
        'Must be an absolute path such as /acp.',
      );
    }
    if (maximumBodyBytes <= 0) {
      throw ArgumentError.value(maximumBodyBytes, 'maximumBodyBytes');
    }
    if (maximumQueuedBytes <= 0) {
      throw ArgumentError.value(maximumQueuedBytes, 'maximumQueuedBytes');
    }
    if (initializeTimeout <= Duration.zero) {
      throw ArgumentError.value(initializeTimeout, 'initializeTimeout');
    }
  }
}

String _validateOrigin(String value) {
  final uri = Uri.parse(value);
  if ((uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.path.isNotEmpty && uri.path != '/')) {
    throw ArgumentError.value(value, 'origins', 'Invalid browser origin.');
  }
  return uri.replace(path: '').toString().replaceFirst(RegExp(r'/$'), '');
}
