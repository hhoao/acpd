/// [ClientContext] — methods a client calls on the agent during a connection.
///
/// A client initializes the connection, creates or loads a session, sends
/// prompts, and manages session lifecycle. This context wraps a [Connection]
/// to expose those agent-side methods as typed Dart functions.
library;

import 'dart:async';
import '../json_codec.dart';
import '../jsonrpc/connection.dart';
import '../schema/requests.dart';
import '../schema/prompt_fs.dart';

/// The client's view of the agent, for issuing agent-side ACP requests.
class ClientContext {
  ClientContext(this._conn);

  final Connection _conn;

  /// Sends an `initialize` request.
  Future<InitializeResponse> initialize(
    InitializeRequest request, {
    Duration? timeout,
  }) {
    return _conn.sendRequest(
      'initialize',
      params: request.toJson(),
      mapResult: (r) => InitializeResponse.fromJson(asJsonObject(r)),
      timeout: timeout,
    );
  }

  /// Sends an `authenticate` request.
  Future<void> authenticate(
    AuthenticateRequest request, {
    Duration? timeout,
  }) {
    return _conn.sendRequest(
      'authenticate',
      params: request.toJson(),
      mapResult: (_) {},
      timeout: timeout,
    );
  }

  /// Sends a `logout` request.
  Future<void> logout({Duration? timeout}) {
    return _conn.sendRequest(
      'logout',
      params: const LogoutRequest().toJson(),
      mapResult: (_) {},
      timeout: timeout,
    );
  }

  /// Sends a `session/new` request.
  Future<NewSessionResponse> newSession(
    NewSessionRequest request, {
    Duration? timeout,
  }) {
    return _conn.sendRequest(
      'session/new',
      params: request.toJson(),
      mapResult: (r) => NewSessionResponse.fromJson(asJsonObject(r)),
      timeout: timeout,
    );
  }

  /// Sends a `session/load` request.
  Future<LoadSessionResponse> loadSession(
    LoadSessionRequest request, {
    Duration? timeout,
  }) {
    return _conn.sendRequest(
      'session/load',
      params: request.toJson(),
      mapResult: (r) => LoadSessionResponse.fromJson(asJsonObject(r)),
      timeout: timeout,
    );
  }

  /// Sends a `session/list` request.
  Future<ListSessionsResponse> listSessions(
    ListSessionsRequest request, {
    Duration? timeout,
  }) {
    return _conn.sendRequest(
      'session/list',
      params: request.toJson(),
      mapResult: (r) => ListSessionsResponse.fromJson(asJsonObject(r)),
      timeout: timeout,
    );
  }

  /// Sends a `session/delete` request.
  Future<void> deleteSession(
    DeleteSessionRequest request, {
    Duration? timeout,
  }) {
    return _conn.sendRequest(
      'session/delete',
      params: request.toJson(),
      mapResult: (_) {},
      timeout: timeout,
    );
  }

  /// Sends a `session/resume` request.
  Future<ResumeSessionResponse> resumeSession(
    ResumeSessionRequest request, {
    Duration? timeout,
  }) {
    return _conn.sendRequest(
      'session/resume',
      params: request.toJson(),
      mapResult: (r) => ResumeSessionResponse.fromJson(asJsonObject(r)),
      timeout: timeout,
    );
  }

  /// Sends a `session/close` request.
  Future<void> closeSession(
    CloseSessionRequest request, {
    Duration? timeout,
  }) {
    return _conn.sendRequest(
      'session/close',
      params: request.toJson(),
      mapResult: (_) {},
      timeout: timeout,
    );
  }

  /// Sends a `session/set_mode` request.
  Future<void> setSessionMode(
    SetSessionModeRequest request, {
    Duration? timeout,
  }) {
    return _conn.sendRequest(
      'session/set_mode',
      params: request.toJson(),
      mapResult: (_) {},
      timeout: timeout,
    );
  }

  /// Sends a `session/set_config_option` request.
  Future<SetSessionConfigOptionResponse> setSessionConfigOption(
    SetSessionConfigOptionRequest request, {
    Duration? timeout,
  }) {
    return _conn.sendRequest(
      'session/set_config_option',
      params: request.toJson(),
      mapResult: (r) =>
          SetSessionConfigOptionResponse.fromJson(asJsonObject(r)),
      timeout: timeout,
    );
  }

  /// Sends a `session/prompt` request. The [PromptResponse] arrives when the
  /// turn ends; intermediate updates arrive via `session/update` notifications
  /// (subscribe through the [Connection] or a higher-level [Session]).
  Future<PromptResponse> prompt(
    PromptRequest request, {
    Duration? timeout,
  }) {
    return _conn.sendRequest(
      'session/prompt',
      params: request.toJson(),
      mapResult: (r) => PromptResponse.fromJson(asJsonObject(r)),
      timeout: timeout,
    );
  }

  /// Sends a `session/cancel` notification.
  void cancel(String sessionId) {
    _conn.notify('session/cancel', params: {'sessionId': sessionId});
  }
}
