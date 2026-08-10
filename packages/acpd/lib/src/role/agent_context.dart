/// [AgentContext] — methods an agent calls on the client during a connection.
///
/// An agent receives requests (initialize, session/new, session/prompt) and,
/// while handling them, calls back into the client for permissions, session
/// updates, file access, and terminal control. This context wraps a
/// [Connection] to expose those client-side methods as typed Dart functions.
library;

import 'dart:async';
import '../json_codec.dart';
import '../jsonrpc/connection.dart';
import '../schema/session_update.dart';
import '../schema/prompt_fs.dart';
import '../schema/terminal_permission.dart';

/// The agent's view of the client, for issuing client-side ACP requests.
class AgentContext {
  AgentContext(this._conn);

  final Connection _conn;

  /// Sends a `session/update` notification.
  void sessionUpdate(
      {required String sessionId, required SessionUpdate update}) {
    _conn.notify(
      SessionUpdateNotification.methodName,
      params: SessionUpdateNotification(
        sessionId: sessionId,
        update: update,
      ).toJson(),
    );
  }

  /// Sends a `session/request_permission` request.
  Future<RequestPermissionOutcome> requestPermission(
    RequestPermissionRequest request, {
    Duration? timeout,
  }) {
    return _conn.sendRequest(
      RequestPermissionRequest.methodName,
      params: request.toJson(),
      mapResult: (r) =>
          RequestPermissionResponse.fromJson(asJsonObject(r)).outcome,
      timeout: timeout,
    );
  }

  /// Sends a `fs/read_text_file` request.
  Future<ReadTextFileResponse> readTextFile(
    ReadTextFileRequest request, {
    Duration? timeout,
  }) {
    return _conn.sendRequest(
      ReadTextFileRequest.methodName,
      params: request.toJson(),
      mapResult: (r) => ReadTextFileResponse.fromJson(asJsonObject(r)),
      timeout: timeout,
    );
  }

  /// Sends a `fs/write_text_file` request.
  Future<WriteTextFileResponse> writeTextFile(
    WriteTextFileRequest request, {
    Duration? timeout,
  }) {
    return _conn.sendRequest(
      WriteTextFileRequest.methodName,
      params: request.toJson(),
      mapResult: (r) => WriteTextFileResponse.fromJson(asJsonObject(r)),
      timeout: timeout,
    );
  }

  /// Sends a `terminal/create` request.
  Future<CreateTerminalResponse> createTerminal(
    CreateTerminalRequest request, {
    Duration? timeout,
  }) {
    return _conn.sendRequest(
      CreateTerminalRequest.methodName,
      params: request.toJson(),
      mapResult: (r) => CreateTerminalResponse.fromJson(asJsonObject(r)),
      timeout: timeout,
    );
  }

  /// Sends a `terminal/output` request.
  Future<TerminalOutputResponse> terminalOutput(
    TerminalOutputRequest request, {
    Duration? timeout,
  }) {
    return _conn.sendRequest(
      TerminalOutputRequest.methodName,
      params: request.toJson(),
      mapResult: (r) => TerminalOutputResponse.fromJson(asJsonObject(r)),
      timeout: timeout,
    );
  }

  /// Sends a `terminal/release` request.
  Future<void> releaseTerminal(
    ReleaseTerminalRequest request, {
    Duration? timeout,
  }) {
    return _conn.sendRequest(
      ReleaseTerminalRequest.methodName,
      params: request.toJson(),
      mapResult: (_) {},
      timeout: timeout,
    );
  }

  /// Sends a `terminal/wait_for_exit` request.
  Future<WaitForTerminalExitResponse> waitForTerminalExit(
    WaitForTerminalExitRequest request, {
    Duration? timeout,
  }) {
    return _conn.sendRequest(
      WaitForTerminalExitRequest.methodName,
      params: request.toJson(),
      mapResult: (r) => WaitForTerminalExitResponse.fromJson(asJsonObject(r)),
      timeout: timeout,
    );
  }

  /// Sends a `terminal/kill` request.
  Future<void> killTerminal(
    KillTerminalRequest request, {
    Duration? timeout,
  }) {
    return _conn.sendRequest(
      KillTerminalRequest.methodName,
      params: request.toJson(),
      mapResult: (_) {},
      timeout: timeout,
    );
  }
}
