/// High-level session helper for the client-side prompt-turn lifecycle.
///
/// A [Session] wraps a [ClientConnection] and a session id, collecting
/// `session/update` notifications into a buffer while a prompt turn runs.
/// [sendPrompt] returns once the turn ends (the `session/prompt` response
/// arrives), yielding the [StopReason] plus all updates observed during the
/// turn. This mirrors the Rust SDK's `Session::send_prompt` + `read_to_string`
/// pattern.
library;

import 'dart:async';
import '../jsonrpc/connection.dart';
import '../role/role.dart';
import '../schema/enums.dart';
import '../schema/content.dart';
import '../schema/session_update.dart';
import '../schema/requests.dart';
import '../schema/session_modes.dart';
import '../schema/session_config.dart';
import '../schema/prompt_fs.dart';

/// The result of a prompt turn: the terminal [stopReason] and every
/// [SessionUpdate] observed during the turn, in arrival order.
class PromptTurnResult {
  const PromptTurnResult({required this.stopReason, required this.updates});

  /// Why the turn ended.
  final StopReason stopReason;

  /// All updates streamed during the turn.
  final List<SessionUpdate> updates;

  /// Concatenated text from agent message chunks.
  String get agentText => updates
      .whereType<AgentMessageChunk>()
      .map((c) => _chunkText(c.chunk.content))
      .join();

  /// Concatenated text from user message chunks.
  String get userText => updates
      .whereType<UserMessageChunk>()
      .map((c) => _chunkText(c.chunk.content))
      .join();

  /// Tool calls initiated during the turn.
  List<ToolCallUpdateSession> get toolCalls =>
      updates.whereType<ToolCallUpdateSession>().toList();

  /// Tool-call status updates during the turn.
  List<ToolCallStatusUpdate> get toolCallUpdates =>
      updates.whereType<ToolCallStatusUpdate>().toList();
}

String _chunkText(ContentBlock block) {
  if (block is TextContentBlock) return block.text;
  return '';
}

/// A high-level client session bound to a [ClientConnection].
///
/// Create via [Session.create] (`session/new`) or [Session.load]
/// (`session/load`).
class Session {
  Session._(this._conn, this.sessionId);

  final ClientConnection _conn;

  /// The session identifier.
  final String sessionId;

  /// Modes advertised by the agent for this session (from session/new or
  /// session/load). Null if the agent did not report modes.
  SessionModeState? modes;

  /// Configuration options advertised for this session.
  List<SessionConfigOption> configOptions = const [];

  /// The `_meta` from the session response.
  Map<String, Object?> meta = const {};

  /// Updates received outside a turn (cleared at each [sendPrompt]).
  final List<SessionUpdate> _backgroundUpdates = [];

  HandlerRegistration? _backgroundSub;

  /// Creates a new session via `session/new`.
  static Future<Session> create(
    ClientConnection conn,
    NewSessionRequest request, {
    Duration? timeout,
  }) async {
    // Register the background listener before sending session/new, so any
    // updates the agent emits during setup are not lost. The sessionId is
    // unknown until the response arrives, so we buffer unconditionally and
    // rebind to the real id once known.
    final early = <SessionUpdateNotification>[];
    final earlySub = conn.connection.onNotification('session/update', (params) {
      final notif = _parseUpdate(params);
      if (notif != null) early.add(notif);
    });
    late final NewSessionResponse resp;
    try {
      resp = await conn.client.newSession(request, timeout: timeout);
    } finally {
      earlySub.dispose();
    }
    final session = Session._(conn, resp.sessionId);
    session.modes = resp.modes.isNotEmpty
        ? SessionModeState(
            currentModeId: resp.modes.first.id,
            availableModes: resp.modes,
          )
        : null;
    session.configOptions = resp.configOptions;
    session.meta = resp.meta;
    for (final notification in early) {
      if (notification.sessionId == resp.sessionId) {
        session._recordBackgroundUpdate(notification.update);
      }
    }
    session._startBackgroundListener();
    return session;
  }

  /// Loads an existing session via `session/load`.
  static Future<Session> load(
    ClientConnection conn,
    LoadSessionRequest request, {
    Duration? timeout,
  }) async {
    final session = Session._(conn, request.sessionId);
    session._startBackgroundListener();
    try {
      final resp = await conn.client.loadSession(request, timeout: timeout);
      session._applySetupResponse(resp);
      return session;
    } on Object {
      session.dispose();
      rethrow;
    }
  }

  /// Resumes an existing session via `session/resume`.
  static Future<Session> resume(
    ClientConnection conn,
    ResumeSessionRequest request, {
    Duration? timeout,
  }) async {
    final session = Session._(conn, request.sessionId);
    session._startBackgroundListener();
    try {
      final resp = await conn.client.resumeSession(request, timeout: timeout);
      session._applySetupResponse(resp);
      return session;
    } on Object {
      session.dispose();
      rethrow;
    }
  }

  void _applySetupResponse(LoadSessionResponse resp) {
    modes = resp.modes.isNotEmpty
        ? SessionModeState(
            currentModeId: resp.modes.first.id,
            availableModes: resp.modes,
          )
        : null;
    configOptions = resp.configOptions;
    meta = resp.meta;
  }

  void _startBackgroundListener() {
    _backgroundSub =
        _conn.connection.onNotification('session/update', (params) {
      final notif = _parseUpdate(params);
      if (notif != null && notif.sessionId == sessionId) {
        _recordBackgroundUpdate(notif.update);
      }
    });
  }

  void _recordBackgroundUpdate(SessionUpdate update) {
    _applyUpdate(update);
    _backgroundUpdates.add(update);
  }

  void _applyUpdate(SessionUpdate update) {
    switch (update) {
      case CurrentModeSessionUpdate(:final currentModeId):
        modes = SessionModeState(
          currentModeId: currentModeId,
          availableModes: modes?.availableModes ?? const [],
          meta: modes?.meta,
        );
      case ConfigOptionSessionUpdate(:final configOptions):
        this.configOptions = List.unmodifiable(configOptions);
      default:
        break;
    }
  }

  /// Sends a prompt and collects all `session/update` notifications until the
  /// turn ends.
  Future<PromptTurnResult> sendPrompt(
    List<ContentBlock> prompt, {
    Duration? timeout,
  }) async {
    final updates = <SessionUpdate>[];
    updates.addAll(_backgroundUpdates);
    _backgroundUpdates.clear();

    final reg = _conn.connection.onNotification('session/update', (params) {
      final notif = _parseUpdate(params);
      if (notif != null && notif.sessionId == sessionId) {
        _applyUpdate(notif.update);
        updates.add(notif.update);
      }
    });

    try {
      final response = await _conn.client.prompt(
        PromptRequest(sessionId: sessionId, prompt: prompt),
        timeout: timeout,
      );
      // Flush queued notifications before returning.
      await Future<void>.delayed(Duration.zero);
      return PromptTurnResult(
        stopReason: response.stopReason,
        updates: updates,
      );
    } finally {
      reg.dispose();
      // The background listener also captured turn updates; drop them so the
      // next turn starts clean.
      _backgroundUpdates.clear();
    }
  }

  /// Cancels the ongoing turn via `session/cancel`.
  void cancel() => _conn.client.cancel(sessionId);

  /// Changes the current session mode and updates [modes] after success.
  Future<void> setMode(String modeId, {Duration? timeout}) async {
    await _conn.client.setSessionMode(
      SetSessionModeRequest(sessionId: sessionId, modeId: modeId),
      timeout: timeout,
    );
    modes = SessionModeState(
      currentModeId: modeId,
      availableModes: modes?.availableModes ?? const [],
      meta: modes?.meta,
    );
  }

  /// Changes one session configuration option and stores the authoritative
  /// option list returned by the agent.
  Future<List<SessionConfigOption>> setConfigOption(
    SetSessionConfigOptionRequest request, {
    Duration? timeout,
  }) async {
    if (request.sessionId != sessionId) {
      throw ArgumentError.value(
        request.sessionId,
        'request.sessionId',
        'must match the active session $sessionId',
      );
    }
    final response = await _conn.client.setSessionConfigOption(
      request,
      timeout: timeout,
    );
    configOptions = List.unmodifiable(response.configOptions);
    return configOptions;
  }

  /// Closes the remote session and releases local notification listening.
  Future<void> close({Duration? timeout}) async {
    await _conn.client.closeSession(
      CloseSessionRequest(sessionId: sessionId),
      timeout: timeout,
    );
    dispose();
  }

  /// Releases background notification listening.
  void dispose() => _backgroundSub?.dispose();
}

SessionUpdateNotification? _parseUpdate(Object? params) {
  if (params is Map<String, Object?>) {
    return SessionUpdateNotification.fromJson(params);
  }
  return null;
}
