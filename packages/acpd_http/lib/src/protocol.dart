import 'package:acpd/acpd.dart';

const connectionIdHeader = 'Acp-Connection-Id';
const sessionIdHeader = 'Acp-Session-Id';
const eventStreamMimeType = 'text/event-stream';
const jsonMimeType = 'application/json';
const defaultMaximumBodyBytes = 16 * 1024 * 1024;

String? methodForMessage(RpcMessage message) => switch (message) {
      RpcRequest(:final method) || RpcNotification(:final method) => method,
      RpcResponse() => null,
    };

bool isConnectionScopedMessage(RpcMessage message) {
  final method = methodForMessage(message);
  if (method == null || method.startsWith(r'$/')) return true;
  final params = switch (message) {
    RpcRequest(:final params) || RpcNotification(:final params) => params,
    RpcResponse() => null,
  };
  return method == '_proxy/successor' &&
      params is Map &&
      params['method'] == r'$/cancel_request';
}

String? sessionIdForMessage(RpcMessage message) {
  if (isConnectionScopedMessage(message)) return null;
  final params = switch (message) {
    RpcRequest(:final params) || RpcNotification(:final params) => params,
    RpcResponse() => null,
  };
  return params is Map && params['sessionId'] is String
      ? params['sessionId'] as String
      : null;
}

bool methodRequiresSession(String method) => const <String>{
      'session/prompt',
      'session/cancel',
      'session/close',
      'session/delete',
      'session/fork',
      'session/load',
      'session/resume',
      'session/set_config_option',
      'session/set_mode',
      'session/set_model',
    }.contains(method);

bool opensSession(String? method) =>
    method == 'session/new' || method == 'session/fork';

bool isResponseOnlyFrame(TransportFrame frame) => switch (frame) {
      SingleTransportFrame(:final message) => message is RpcResponse,
      BatchTransportFrame(:final batch) => batch.entries.every(
          (entry) => switch (entry) {
            MessageBatchEntry(:final message) => message is RpcResponse,
            MalformedBatchEntry(:final responseOnlyShape) => responseOnlyShape,
          },
        ),
      MalformedTransportFrame(:final responseOnlyShape) => responseOnlyShape,
    };

TransportFrame applySessionHeader(TransportFrame frame, String sessionId) {
  if (sessionId.isEmpty) {
    throw const FormatException('Acp-Session-Id must not be empty.');
  }
  return switch (frame) {
    SingleTransportFrame(:final message) =>
      TransportFrame.single(_applyToMessage(message, sessionId)),
    BatchTransportFrame(:final batch) => TransportFrame.batch(
        TransportBatch(
          batch.entries.map(
            (entry) => switch (entry) {
              MessageBatchEntry(:final message) =>
                MessageBatchEntry(_applyToMessage(message, sessionId)),
              MalformedBatchEntry() => entry,
            },
          ),
        ),
      ),
    MalformedTransportFrame() => frame,
  };
}

RpcMessage _applyToMessage(RpcMessage message, String sessionId) {
  if (message is RpcResponse || isConnectionScopedMessage(message)) {
    return message;
  }
  final params = switch (message) {
    RpcRequest(:final params) || RpcNotification(:final params) => params,
    RpcResponse() => null,
  };
  final updated = _applyToParams(params, sessionId);
  return switch (message) {
    RpcRequest(:final id, :final method) =>
      RpcRequest(id: id, method: method, params: updated),
    RpcNotification(:final method) =>
      RpcNotification(method: method, params: updated),
    RpcResponse() => message,
  };
}

Map<String, Object?> _applyToParams(Object? params, String sessionId) {
  if (params == null) return <String, Object?>{'sessionId': sessionId};
  if (params is! Map) {
    throw const FormatException(
      'Acp-Session-Id requires JSON object params.',
    );
  }
  final result = Map<String, Object?>.from(params);
  final existing = result['sessionId'];
  if (existing != null && existing is! String) {
    throw const FormatException('params.sessionId must be a string.');
  }
  if (existing is String && existing != sessionId) {
    throw const FormatException(
      'Acp-Session-Id does not match params.sessionId.',
    );
  }
  result['sessionId'] = sessionId;
  return result;
}

RequestId? initializeRequestId(TransportFrame frame) {
  for (final entry in switch (frame) {
    SingleTransportFrame(:final message) => <TransportBatchEntry>[
        MessageBatchEntry(message)
      ],
    BatchTransportFrame(:final batch) => batch.entries,
    MalformedTransportFrame() => const <TransportBatchEntry>[],
  }) {
    switch (entry) {
      case MessageBatchEntry(:final message):
        if (message is RpcResponse) continue;
        if (message is RpcRequest && message.method == 'initialize') {
          return message.id;
        }
        return null;
      case MalformedBatchEntry(:final responseOnlyShape):
        if (responseOnlyShape) continue;
        return null;
    }
  }
  return null;
}

bool frameContainsResponse(TransportFrame frame, RequestId id) => frame.messages
    .whereType<RpcResponse>()
    .any((response) => response.id == id);

bool responseSucceeded(TransportFrame frame, RequestId id) {
  for (final response in frame.messages.whereType<RpcResponse>()) {
    if (response.id == id) return !response.isError;
  }
  return false;
}
