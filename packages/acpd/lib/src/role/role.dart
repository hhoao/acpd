/// Role layer: typed [AgentRole] and [ClientRole] builders over [Connection].
///
/// The role layer binds the generic JSON-RPC [Connection] to the typed ACP
/// schema. An [AgentRole] registers agent-side request handlers
/// (initialize, session/new, session/prompt, …) and exposes an [AgentContext]
/// for calling client-side methods. A [ClientRole] is the mirror image, with a
/// [ClientContext] for calling agent-side methods.
///
/// Handlers receive typed parameter objects plus the matching context, so they
/// can both answer the request and call back into the peer.
library;

import 'dart:async';
import '../json_codec.dart';
import '../jsonrpc/connection.dart';
import '../schema/prompt_fs.dart';
import '../schema/requests.dart';
import '../schema/session_update.dart';
import '../schema/terminal_permission.dart';
import '../transport/transport.dart';
import 'agent_context.dart';
import 'client_context.dart';

export 'agent_context.dart';
export 'client_context.dart';

/// A connection that stays open independently of a single prompt turn.
abstract interface class AcpConnection {
  /// Completes when the connection closes.
  Future<void> get closed;

  /// The underlying JSON-RPC connection.
  Connection get connection;

  /// Closes the connection.
  Future<void> close();
}

/// A running agent connection — use [agent] to call client-side methods.
class AgentConnection implements AcpConnection {
  AgentConnection(this._conn);
  final Connection _conn;

  /// Context for calling client-side ACP methods.
  late final AgentContext agent = AgentContext(_conn);

  @override
  Connection get connection => _conn;

  @override
  Future<void> get closed =>
      _conn.isClosed ? Future<void>.value() : _conn.onClose.first;

  @override
  Future<void> close() => _conn.close();
}

/// A running client connection — use [client] to call agent-side methods.
class ClientConnection implements AcpConnection {
  ClientConnection(this._conn);
  final Connection _conn;

  /// Context for calling agent-side ACP methods.
  late final ClientContext client = ClientContext(_conn);

  @override
  Connection get connection => _conn;

  @override
  Future<void> get closed =>
      _conn.isClosed ? Future<void>.value() : _conn.onClose.first;

  @override
  Future<void> close() => _conn.close();
}

/// Handler signature for agent-side requests.
typedef AgentRequestHandler<P, R> = FutureOr<R> Function(
  AgentContext context,
  P params,
  RequestCancellation cancellation,
);

/// Handler signature for client-to-agent notifications.
typedef AgentNotificationHandler<P> = FutureOr<void> Function(
    AgentContext context, P params);

/// Handler signature for client-side notifications.
typedef ClientNotificationHandler<P> = FutureOr<void> Function(
    ClientContext context, P params);

/// Handler signature for client-side requests.
typedef ClientRequestHandler<P, R> = FutureOr<R> Function(
  ClientContext context,
  P params,
  RequestCancellation cancellation,
);

typedef _ParamsDecoder<P> = P Function(Map<String, Object?> params);
typedef _ResultEncoder<R> = Map<String, Object?> Function(R result);

/// Builds an agent role: registers agent-side handlers and connects.
///
/// Use the `on…` methods for stable ACP requests and notifications. Each
/// receives a typed schema object, an [AgentContext] for callbacks, and request
/// cancellation where applicable. Use [handle] only for extension methods.
class AgentRole {
  final Map<
      String,
      FutureOr<Object?> Function(
        AgentContext,
        Object?,
        RequestCancellation,
      )> _handlers = {};
  final Map<String, FutureOr<void> Function(AgentContext, Object?)>
      _notificationHandlers = {};

  /// Registers a handler for a method, receiving raw params and context.
  AgentRole handle(
    String method,
    FutureOr<Object?> Function(Map<String, Object?> params, AgentContext ctx)
        handler,
  ) {
    _handlers[method] = (ctx, params, _) =>
        handler(params is Map<String, Object?> ? params : {}, ctx);
    return this;
  }

  /// Registers a handler that can observe peer cancellation.
  AgentRole handleCancellable(
    String method,
    FutureOr<Object?> Function(
      Map<String, Object?> params,
      AgentContext ctx,
      RequestCancellation cancellation,
    ) handler,
  ) {
    _handlers[method] = (ctx, params, cancellation) => handler(
          params is Map<String, Object?> ? params : {},
          ctx,
          cancellation,
        );
    return this;
  }

  /// Registers a handler for a client-to-agent notification.
  AgentRole handleNotification(
    String method,
    FutureOr<void> Function(Map<String, Object?> params, AgentContext ctx)
        handler,
  ) {
    _notificationHandlers[method] = (ctx, params) =>
        handler(params is Map<String, Object?> ? params : {}, ctx);
    return this;
  }

  /// Registers a typed `initialize` request handler.
  AgentRole onInitialize(
    AgentRequestHandler<InitializeRequest, InitializeResponse> handler,
  ) =>
      _registerRequest(
        InitializeRequest.methodName,
        InitializeRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `authenticate` request handler.
  AgentRole onAuthenticate(
    AgentRequestHandler<AuthenticateRequest, AuthenticateResponse> handler,
  ) =>
      _registerRequest(
        AuthenticateRequest.methodName,
        AuthenticateRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `logout` request handler.
  AgentRole onLogout(
    AgentRequestHandler<LogoutRequest, LogoutResponse> handler,
  ) =>
      _registerRequest(
        LogoutRequest.methodName,
        LogoutRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `session/new` request handler.
  AgentRole onNewSession(
    AgentRequestHandler<NewSessionRequest, NewSessionResponse> handler,
  ) =>
      _registerRequest(
        NewSessionRequest.methodName,
        NewSessionRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `session/load` request handler.
  AgentRole onLoadSession(
    AgentRequestHandler<LoadSessionRequest, LoadSessionResponse> handler,
  ) =>
      _registerRequest(
        LoadSessionRequest.methodName,
        LoadSessionRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `session/list` request handler.
  AgentRole onListSessions(
    AgentRequestHandler<ListSessionsRequest, ListSessionsResponse> handler,
  ) =>
      _registerRequest(
        ListSessionsRequest.methodName,
        ListSessionsRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `session/delete` request handler.
  AgentRole onDeleteSession(
    AgentRequestHandler<DeleteSessionRequest, DeleteSessionResponse> handler,
  ) =>
      _registerRequest(
        DeleteSessionRequest.methodName,
        DeleteSessionRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `session/resume` request handler.
  AgentRole onResumeSession(
    AgentRequestHandler<ResumeSessionRequest, ResumeSessionResponse> handler,
  ) =>
      _registerRequest(
        ResumeSessionRequest.methodName,
        ResumeSessionRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `session/close` request handler.
  AgentRole onCloseSession(
    AgentRequestHandler<CloseSessionRequest, CloseSessionResponse> handler,
  ) =>
      _registerRequest(
        CloseSessionRequest.methodName,
        CloseSessionRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `session/set_mode` request handler.
  AgentRole onSetSessionMode(
    AgentRequestHandler<SetSessionModeRequest, SetSessionModeResponse> handler,
  ) =>
      _registerRequest(
        SetSessionModeRequest.methodName,
        SetSessionModeRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `session/set_config_option` request handler.
  AgentRole onSetSessionConfigOption(
    AgentRequestHandler<SetSessionConfigOptionRequest,
            SetSessionConfigOptionResponse>
        handler,
  ) =>
      _registerRequest(
        SetSessionConfigOptionRequest.methodName,
        SetSessionConfigOptionRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `session/prompt` request handler.
  AgentRole onPrompt(
    AgentRequestHandler<PromptRequest, PromptResponse> handler,
  ) =>
      _registerRequest(
        PromptRequest.methodName,
        PromptRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `session/cancel` notification handler.
  AgentRole onSessionCancel(
    AgentNotificationHandler<CancelNotification> handler,
  ) =>
      _registerNotification(
        CancelNotification.methodName,
        CancelNotification.fromJson,
        handler,
      );

  AgentRole _registerRequest<P, R>(
    String method,
    _ParamsDecoder<P> decode,
    _ResultEncoder<R> encode,
    AgentRequestHandler<P, R> handler,
  ) {
    _handlers[method] = (context, params, cancellation) async {
      final request = decode(asJsonObject(params));
      final response = await handler(context, request, cancellation);
      return encode(response);
    };
    return this;
  }

  AgentRole _registerNotification<P>(
    String method,
    _ParamsDecoder<P> decode,
    AgentNotificationHandler<P> handler,
  ) {
    _notificationHandlers[method] =
        (context, params) => handler(context, decode(asJsonObject(params)));
    return this;
  }

  /// Connects to a [Transport], returning an [AgentConnection].
  AgentConnection connect(Transport transport) {
    final conn = Connection(transport);
    final ctx = AgentContext(conn);
    for (final entry in _handlers.entries) {
      conn.onCancellableRequest(
        entry.key,
        (params, cancellation) => entry.value(ctx, params, cancellation),
      );
    }
    for (final entry in _notificationHandlers.entries) {
      conn.onNotification(entry.key, (params) => entry.value(ctx, params));
    }
    return AgentConnection(conn);
  }
}

/// Builds a client role: registers client-side handlers and connects.
///
/// Use the `on…` methods for stable ACP callbacks. Use [handleRequest] and
/// [handleNotification] only for extension methods.
class ClientRole {
  final Map<
      String,
      FutureOr<Object?> Function(
        ClientContext,
        Object?,
        RequestCancellation,
      )> _requestHandlers = {};
  final Map<String, FutureOr<void> Function(ClientContext, Object?)>
      _notifHandlers = {};

  /// Registers a request handler by method.
  ClientRole handleRequest(
    String method,
    FutureOr<Object?> Function(Map<String, Object?> params, ClientContext ctx)
        handler,
  ) {
    _requestHandlers[method] = (ctx, params, _) =>
        handler(params is Map<String, Object?> ? params : {}, ctx);
    return this;
  }

  /// Registers a request handler that can observe peer cancellation.
  ClientRole handleCancellableRequest(
    String method,
    FutureOr<Object?> Function(
      Map<String, Object?> params,
      ClientContext ctx,
      RequestCancellation cancellation,
    ) handler,
  ) {
    _requestHandlers[method] = (ctx, params, cancellation) => handler(
          params is Map<String, Object?> ? params : {},
          ctx,
          cancellation,
        );
    return this;
  }

  /// Registers a notification handler by method.
  ClientRole handleNotification(
    String method,
    FutureOr<void> Function(Map<String, Object?> params, ClientContext ctx)
        handler,
  ) {
    _notifHandlers[method] = (ctx, params) =>
        handler(params is Map<String, Object?> ? params : {}, ctx);
    return this;
  }

  /// Registers a typed `session/request_permission` request handler.
  ClientRole onRequestPermission(
    ClientRequestHandler<RequestPermissionRequest, RequestPermissionResponse>
        handler,
  ) =>
      _registerRequest(
        RequestPermissionRequest.methodName,
        RequestPermissionRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `fs/read_text_file` request handler.
  ClientRole onReadTextFile(
    ClientRequestHandler<ReadTextFileRequest, ReadTextFileResponse> handler,
  ) =>
      _registerRequest(
        ReadTextFileRequest.methodName,
        ReadTextFileRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `fs/write_text_file` request handler.
  ClientRole onWriteTextFile(
    ClientRequestHandler<WriteTextFileRequest, WriteTextFileResponse> handler,
  ) =>
      _registerRequest(
        WriteTextFileRequest.methodName,
        WriteTextFileRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `terminal/create` request handler.
  ClientRole onCreateTerminal(
    ClientRequestHandler<CreateTerminalRequest, CreateTerminalResponse> handler,
  ) =>
      _registerRequest(
        CreateTerminalRequest.methodName,
        CreateTerminalRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `terminal/output` request handler.
  ClientRole onTerminalOutput(
    ClientRequestHandler<TerminalOutputRequest, TerminalOutputResponse> handler,
  ) =>
      _registerRequest(
        TerminalOutputRequest.methodName,
        TerminalOutputRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `terminal/release` request handler.
  ClientRole onReleaseTerminal(
    ClientRequestHandler<ReleaseTerminalRequest, ReleaseTerminalResponse>
        handler,
  ) =>
      _registerRequest(
        ReleaseTerminalRequest.methodName,
        ReleaseTerminalRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `terminal/wait_for_exit` request handler.
  ClientRole onWaitForTerminalExit(
    ClientRequestHandler<WaitForTerminalExitRequest,
            WaitForTerminalExitResponse>
        handler,
  ) =>
      _registerRequest(
        WaitForTerminalExitRequest.methodName,
        WaitForTerminalExitRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `terminal/kill` request handler.
  ClientRole onKillTerminal(
    ClientRequestHandler<KillTerminalRequest, KillTerminalResponse> handler,
  ) =>
      _registerRequest(
        KillTerminalRequest.methodName,
        KillTerminalRequest.fromJson,
        (response) => response.toJson(),
        handler,
      );

  /// Registers a typed `session/update` notification handler.
  ClientRole onSessionUpdate(
    ClientNotificationHandler<SessionUpdateNotification> handler,
  ) =>
      _registerNotification(
        SessionUpdateNotification.methodName,
        SessionUpdateNotification.fromJson,
        handler,
      );

  ClientRole _registerRequest<P, R>(
    String method,
    _ParamsDecoder<P> decode,
    _ResultEncoder<R> encode,
    ClientRequestHandler<P, R> handler,
  ) {
    _requestHandlers[method] = (context, params, cancellation) async {
      final request = decode(asJsonObject(params));
      final response = await handler(context, request, cancellation);
      return encode(response);
    };
    return this;
  }

  ClientRole _registerNotification<P>(
    String method,
    _ParamsDecoder<P> decode,
    ClientNotificationHandler<P> handler,
  ) {
    _notifHandlers[method] =
        (context, params) => handler(context, decode(asJsonObject(params)));
    return this;
  }

  /// Connects to a [Transport], returning a [ClientConnection].
  ClientConnection connect(Transport transport) {
    final conn = Connection(transport);
    final ctx = ClientContext(conn);
    for (final entry in _requestHandlers.entries) {
      conn.onCancellableRequest(
        entry.key,
        (params, cancellation) => entry.value(ctx, params, cancellation),
      );
    }
    for (final entry in _notifHandlers.entries) {
      conn.onNotification(entry.key, (params) => entry.value(ctx, params));
    }
    return ClientConnection(conn);
  }
}
