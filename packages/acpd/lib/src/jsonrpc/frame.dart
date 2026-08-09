/// Transport-level JSON-RPC framing.
///
/// A physical ACP transport exchanges complete JSON values. Each value is
/// either one JSON-RPC message, one non-empty JSON-RPC batch, or malformed
/// input retained long enough for the protocol layer to decide whether it
/// needs an error response. Keeping this boundary explicit prevents adapters,
/// relays, and tracing from accidentally flattening batches.
library;

import 'dart:convert';

import '../json_codec.dart';
import 'message.dart';

/// One complete JSON-RPC value exchanged by a [Transport].
sealed class TransportFrame {
  const TransportFrame();

  /// Creates a frame carrying one valid JSON-RPC [message].
  const factory TransportFrame.single(RpcMessage message) =
      SingleTransportFrame;

  /// Creates a frame carrying one non-empty JSON-RPC [batch].
  const factory TransportFrame.batch(TransportBatch batch) =
      BatchTransportFrame;

  /// Parses one complete JSON value without losing batch boundaries.
  factory TransportFrame.decode(String source) {
    Object? value;
    try {
      value = jsonDecode(source);
    } on FormatException {
      return MalformedTransportFrame(
        raw: source,
        error: RpcError.fromCode(
          ErrorCode.parseError,
          data: const <String, Object?>{'reason': 'invalid JSON'},
        ),
      );
    }

    if (value is List) {
      if (value.isEmpty) {
        return MalformedTransportFrame(
          raw: source,
          error: RpcError.fromCode(
            ErrorCode.invalidRequest,
            data: const <String, Object?>{
              'reason': 'JSON-RPC batches must not be empty',
            },
          ),
        );
      }
      return BatchTransportFrame(
        TransportBatch(
          value.map(TransportBatchEntry.decode),
        ),
      );
    }

    try {
      return SingleTransportFrame(RpcMessage.fromJson(value));
    } on FormatException {
      final invalid = _classifyInvalidValue(value);
      return MalformedTransportFrame(
        raw: source,
        error: invalid.error,
        recoverableId: invalid.recoverableId,
        responseOnlyShape: invalid.responseOnlyShape,
      );
    }
  }

  /// Every valid message in this frame, in source order.
  Iterable<RpcMessage> get messages;

  /// Serializes the complete frame without flattening a batch.
  String toWire();

  /// Serializes the complete frame as one newline-delimited JSON value.
  String toLine() => '${toWire()}\n';
}

/// A frame carrying one valid JSON-RPC message.
final class SingleTransportFrame extends TransportFrame {
  const SingleTransportFrame(this.message);

  /// The message carried by this frame.
  final RpcMessage message;

  @override
  Iterable<RpcMessage> get messages => <RpcMessage>[message];

  @override
  String toWire() => jsonEncode(message.toJson());
}

/// A frame carrying one non-empty JSON-RPC batch.
final class BatchTransportFrame extends TransportFrame {
  const BatchTransportFrame(this.batch);

  /// The batch carried by this frame.
  final TransportBatch batch;

  @override
  Iterable<RpcMessage> get messages sync* {
    for (final entry in batch.entries) {
      if (entry case MessageBatchEntry(:final message)) yield message;
    }
  }

  @override
  String toWire() => jsonEncode(batch.toJson());
}

/// A malformed standalone wire value.
///
/// [raw] is retained exactly so a relay can preserve the original value. The
/// protocol layer uses [responseOnlyShape] and [recoverableId] to decide
/// whether an error response is legal and which request id it should echo.
final class MalformedTransportFrame extends TransportFrame {
  const MalformedTransportFrame({
    required this.raw,
    required this.error,
    this.recoverableId,
    this.responseOnlyShape = false,
  });

  /// The original complete wire value.
  final String raw;

  /// The parse or invalid-request error associated with [raw].
  final RpcError error;

  /// A valid request id recovered from a malformed call-shaped value.
  final Object? recoverableId;

  /// Whether the malformed value only resembles a response.
  final bool responseOnlyShape;

  @override
  Iterable<RpcMessage> get messages => const <RpcMessage>[];

  @override
  String toWire() => raw;
}

/// A structurally non-empty JSON-RPC batch.
final class TransportBatch {
  /// Creates a batch from [entries].
  ///
  /// Throws when [entries] is empty because JSON-RPC forbids empty batches.
  TransportBatch(Iterable<TransportBatchEntry> entries)
      : entries = List<TransportBatchEntry>.unmodifiable(entries) {
    if (this.entries.isEmpty) {
      throw ArgumentError.value(entries, 'entries', 'Must not be empty.');
    }
  }

  /// Creates a non-empty batch from valid [messages].
  factory TransportBatch.fromMessages(Iterable<RpcMessage> messages) =>
      TransportBatch(messages.map(MessageBatchEntry.new));

  /// Entries retained in source order.
  final List<TransportBatchEntry> entries;

  /// The number of entries in the batch.
  int get length => entries.length;

  /// Serializes every entry while preserving malformed JSON values.
  List<Object?> toJson() => entries.map((entry) => entry.toJson()).toList();
}

/// One entry in a [TransportBatch].
sealed class TransportBatchEntry {
  const TransportBatchEntry();

  /// Decodes one already-parsed JSON array entry independently.
  factory TransportBatchEntry.decode(Object? value) {
    try {
      return MessageBatchEntry(RpcMessage.fromJson(value));
    } on FormatException {
      final invalid = _classifyInvalidValue(value);
      return MalformedBatchEntry(
        raw: value,
        error: invalid.error,
        recoverableId: invalid.recoverableId,
        responseOnlyShape: invalid.responseOnlyShape,
      );
    }
  }

  /// The JSON value emitted for this entry.
  Object? toJson();
}

/// A valid message inside a JSON-RPC batch.
final class MessageBatchEntry extends TransportBatchEntry {
  const MessageBatchEntry(this.message);

  /// The valid message.
  final RpcMessage message;

  @override
  Object? toJson() => message.toJson();
}

/// A malformed value retained inside a JSON-RPC batch.
final class MalformedBatchEntry extends TransportBatchEntry {
  const MalformedBatchEntry({
    required this.raw,
    required this.error,
    this.recoverableId,
    this.responseOnlyShape = false,
  });

  /// The already-parsed JSON value from the source array.
  final Object? raw;

  /// The invalid-request error associated with [raw].
  final RpcError error;

  /// A valid request id recovered from a malformed call-shaped value.
  final Object? recoverableId;

  /// Whether the malformed value only resembles a response.
  final bool responseOnlyShape;

  @override
  Object? toJson() => raw;
}

final class _InvalidValue {
  const _InvalidValue({
    required this.error,
    required this.recoverableId,
    required this.responseOnlyShape,
  });

  final RpcError error;
  final Object? recoverableId;
  final bool responseOnlyShape;
}

_InvalidValue _classifyInvalidValue(Object? value) {
  final object = value is Map ? asJsonObject(value) : null;
  final responseOnlyShape = object != null &&
      !object.containsKey('method') &&
      (object.containsKey('result') || object.containsKey('error'));
  Object? recoverableId;
  if (object != null && object.containsKey('id')) {
    final id = object['id'];
    if (id == null || id is String || id is int) recoverableId = id;
  }
  return _InvalidValue(
    error: RpcError.fromCode(ErrorCode.invalidRequest),
    recoverableId: recoverableId,
    responseOnlyShape: responseOnlyShape,
  );
}

/// Decodes one complete JSON-RPC transport value.
TransportFrame decodeFrame(String source) => TransportFrame.decode(source);

/// Encodes one complete JSON-RPC transport value.
String encodeFrame(TransportFrame frame) => frame.toLine();
