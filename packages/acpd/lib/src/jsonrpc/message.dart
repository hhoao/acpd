/// JSON-RPC 2.0 message envelope and error handling for ACP.
///
/// ACP uses standard JSON-RPC 2.0 with three message kinds: requests (with
/// `id`, expecting a response), notifications (no `id`, no response), and
/// responses (with `id`, carrying `result` or `error`). This module models
/// the wire envelope generically; typed schema types plug into it via
/// [Connection].
library;

import 'dart:convert';
import '../json_codec.dart';
import '../schema/enums.dart';

export '../schema/enums.dart' show ErrorCode;

/// A JSON-RPC 2.0 error.
///
/// Carries an integer [code], a human-readable [message], and optional
/// structured [data]. Standard codes are defined in [ErrorCode]; ACP-specific
/// codes occupy the -32000 to -32099 range.
class RpcError implements Exception {
  const RpcError({required this.code, required this.message, this.data});

  /// Constructs an error from a known [ErrorCode], appending optional [data].
  factory RpcError.fromCode(ErrorCode code, {Object? data}) =>
      RpcError(code: code.code, message: code.message, data: data);

  /// The integer error code.
  final int code;

  /// Human-readable error message.
  final String message;

  /// Optional structured error data.
  final Object? data;

  /// Serializes to the JSON-RPC `error` object.
  Map<String, Object?> toJson() {
    final json = <String, Object?>{
      'code': code,
      'message': message,
    };
    if (data != null) json['data'] = data;
    return json;
  }

  /// Deserializes a JSON-RPC `error` object.
  factory RpcError.fromJson(Map<String, Object?> json) {
    return RpcError(
      code: requireField<int>(json, 'code'),
      message: requireField<String>(json, 'message'),
      data: json['data'],
    );
  }

  @override
  String toString() => 'RpcError($code): $message';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RpcError &&
          code == other.code &&
          message == other.message &&
          data == other.data;

  @override
  int get hashCode => Object.hash(code, message, data);
}

/// A JSON-RPC 2.0 request identifier: string, integer, or null.
typedef RequestId = Object?;

/// A JSON-RPC 2.0 request message.
class RpcRequest extends RpcMessage {
  const RpcRequest({
    required this.id,
    required this.method,
    this.params,
  });

  /// The constant `"2.0"` version string.
  static const version = kJsonRpcVersion;

  /// The request identifier echoed by the response.
  final RequestId id;

  /// The method name.
  final String method;

  /// Optional method parameters.
  final Object? params;

  @override
  Map<String, Object?> toJson() {
    final json = <String, Object?>{
      'jsonrpc': version,
      'id': id,
      'method': method,
    };
    if (params != null) json['params'] = params;
    return json;
  }

  factory RpcRequest.fromJson(Map<String, Object?> json) {
    return RpcRequest(
      id: json['id'],
      method: requireField<String>(json, 'method'),
      params: json['params'],
    );
  }
}

/// A JSON-RPC 2.0 notification (no `id`, no response expected).
class RpcNotification extends RpcMessage {
  const RpcNotification({required this.method, this.params});

  static const version = kJsonRpcVersion;

  final String method;
  final Object? params;

  @override
  Map<String, Object?> toJson() {
    final json = <String, Object?>{
      'jsonrpc': version,
      'method': method,
    };
    if (params != null) json['params'] = params;
    return json;
  }

  factory RpcNotification.fromJson(Map<String, Object?> json) {
    return RpcNotification(
      method: requireField<String>(json, 'method'),
      params: json['params'],
    );
  }
}

class RpcResponse extends RpcMessage {
  /// Constructs a JSON-RPC response.
  ///
  /// A success response carries a [result]; an error response carries [error].
  /// The const assert guards against accidentally building a response with
  /// neither. To faithfully reproduce a wire `"result": null` (a valid, if
  /// unusual, JSON-RPC success) use [withExplicitNullResult] or the
  /// Internal `_deserialize` constructor reached by [fromJson].
  const RpcResponse({required this.id, this.result, this.error})
      : assert(error != null || result != null,
            'response must have result or error');

  /// A response that explicitly carries `"result": null`.
  ///
  /// This mirrors a peer that wrote `{"jsonrpc":"2.0","id":..,"result":null}`.
  /// It is only constructible here (not via the const constructor, whose
  /// assert would reject a bare `result: null`) so deserialization can round-
  /// trip an explicit null distinct from an omitted field.
  const RpcResponse.withExplicitNullResult({required this.id})
      : result = null,
        error = null;

  static const version = kJsonRpcVersion;

  /// The request identifier this response resolves.
  final RequestId id;

  /// The successful result.
  ///
  /// `null` means the peer wrote `"result": null` (see
  /// [withExplicitNullResult]) OR this is an error response ([error] is set).
  /// Distinguish with [isError].
  final Object? result;

  /// The error (null when this is a success response).
  final RpcError? error;

  /// Whether this response carries an error.
  bool get isError => error != null;

  @override
  Map<String, Object?> toJson() {
    final json = <String, Object?>{
      'jsonrpc': version,
      'id': id,
    };
    if (error != null) {
      json['error'] = error!.toJson();
    } else {
      // Serialize the result verbatim. A null result is valid JSON-RPC
      // (`"result": null`) and is preserved exactly. Callers that build a
      // response without an explicit result still pass a non-null value (the
      // Connection layer defaults to `{}`), so this path only emits literal
      // null for withExplicitNullResult / deserialized null results.
      json['result'] = result;
    }
    return json;
  }

  const RpcResponse._deserialize({required this.id, this.result, this.error});

  factory RpcResponse.fromJson(Map<String, Object?> json) {
    final hasResult = json.containsKey('result');
    final hasError = json.containsKey('error');
    if (hasResult && hasError) {
      throw FormatException(
        'JSON-RPC response must not have both result and error: $json',
      );
    }
    if (!hasResult && !hasError) {
      throw FormatException(
        'JSON-RPC response must have result or error: $json',
      );
    }
    final errorRaw = json['error'];
    if (hasError && errorRaw is! Map) {
      throw FormatException('JSON-RPC response error must be an object: $json');
    }
    return RpcResponse._deserialize(
      id: json['id'],
      result: json['result'],
      error: hasError ? RpcError.fromJson(asJsonObject(errorRaw)) : null,
    );
  }
}

/// A discriminated union over all JSON-RPC message kinds.
sealed class RpcMessage {
  const RpcMessage();

  /// Parses any JSON-RPC message from a decoded JSON object.
  ///
  /// Enforces the JSON-RPC 2.0 envelope invariants: the `jsonrpc` member must
  /// equal `"2.0"`, `method` (when present) must be a string, `id` must be a
  /// string, integer, or `null` (booleans, fractional numbers, arrays, and
  /// objects are rejected), and `params` must be an array, object, or omitted.
  /// Throws [FormatException] for any envelope violation.
  static RpcMessage fromJson(Object? json) {
    if (json is! Map) {
      throw FormatException('Not a JSON-RPC message: $json');
    }
    final map = asJsonObject(json);
    final version = map['jsonrpc'];
    if (version != kJsonRpcVersion) {
      throw FormatException(
          'JSON-RPC version must be "$kJsonRpcVersion": $json');
    }
    final hasId = map.containsKey('id');
    final hasMethod = map.containsKey('method');
    if (hasId) {
      _validateId(map['id']);
    }
    if (hasMethod) {
      final method = map['method'];
      if (method is! String) {
        throw FormatException('JSON-RPC method must be a string: $json');
      }
      if (map.containsKey('params')) {
        validateRpcParams(map['params']);
      }
    }
    if (hasMethod && hasId) {
      return RpcRequest.fromJson(map);
    } else if (hasMethod) {
      return RpcNotification.fromJson(map);
    } else if (hasId) {
      return RpcResponse.fromJson(map);
    }
    throw FormatException('Unrecognized JSON-RPC message shape: $json');
  }

  /// Serializes the message to a JSON map.
  Map<String, Object?> toJson();

  /// Serializes to a newline-delimited JSON string.
  String toLine() => '${jsonEncode(toJson())}\n';
}

/// Validates a JSON-RPC 2.0 request `id`.
///
/// Per the spec, an id must be a string, integer, or null. Booleans, fractional
/// numbers, arrays, and objects are invalid.
void _validateId(Object? id) {
  if (id == null || id is String || id is int) return;
  throw FormatException('JSON-RPC id must be a string, integer, or null: $id');
}

/// Validates a JSON-RPC 2.0 `params` member.
///
/// Params must be an array or object when present.
void validateRpcParams(Object? params) {
  if (params == null || params is List || params is Map) return;
  throw FormatException('JSON-RPC params must be an array or object: $params');
}
