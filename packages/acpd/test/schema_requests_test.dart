import 'dart:convert';
import 'package:test/test.dart';
import 'package:acpd/acpd.dart';

void roundTrip<T>(T value, Map<String, Object?> Function(T) toJson,
    T Function(Map<String, Object?>) fromJson) {
  final original = toJson(value);
  final reparsed =
      fromJson(jsonDecode(jsonEncode(original)) as Map<String, Object?>);
  expect(toJson(reparsed), equals(original), reason: 'round-trip: $original');
}

void main() {
  group('TerminalExitStatus', () {
    test('round-trips with exit code', () {
      roundTrip(
        const TerminalExitStatus(exitCode: 0),
        (v) => v.toJson(),
        TerminalExitStatus.fromJson,
      );
    });

    test('round-trips with signal', () {
      roundTrip(
        const TerminalExitStatus(signal: 'SIGTERM'),
        (v) => v.toJson(),
        TerminalExitStatus.fromJson,
      );
    });
  });

  group('terminal requests/responses', () {
    test('CreateTerminalRequest full round-trips', () {
      roundTrip(
        const CreateTerminalRequest(
          sessionId: 's1',
          command: 'ls',
          args: ['-la'],
          env: [EnvVariable(name: 'PATH', value: '/bin')],
          cwd: '/tmp',
          outputByteLimit: 4096,
        ),
        (v) => v.toJson(),
        CreateTerminalRequest.fromJson,
      );
    });

    test('CreateTerminalResponse round-trips', () {
      roundTrip(
        const CreateTerminalResponse(terminalId: 't1'),
        (v) => v.toJson(),
        CreateTerminalResponse.fromJson,
      );
    });

    test('TerminalOutputResponse with exitStatus round-trips', () {
      roundTrip(
        const TerminalOutputResponse(
          output: 'hello\n',
          truncated: false,
          exitStatus: TerminalExitStatus(exitCode: 0),
        ),
        (v) => v.toJson(),
        TerminalOutputResponse.fromJson,
      );
    });

    test('TerminalOutputRequest round-trips', () {
      roundTrip(
        const TerminalOutputRequest(sessionId: 's', terminalId: 't'),
        (v) => v.toJson(),
        TerminalOutputRequest.fromJson,
      );
    });

    test('ReleaseTerminalRequest/Response round-trip', () {
      roundTrip(
        const ReleaseTerminalRequest(sessionId: 's', terminalId: 't'),
        (v) => v.toJson(),
        ReleaseTerminalRequest.fromJson,
      );
      roundTrip(
        const ReleaseTerminalResponse(),
        (v) => v.toJson(),
        ReleaseTerminalResponse.fromJson,
      );
    });

    test('WaitForTerminalExitRequest/Response round-trip', () {
      roundTrip(
        const WaitForTerminalExitRequest(sessionId: 's', terminalId: 't'),
        (v) => v.toJson(),
        WaitForTerminalExitRequest.fromJson,
      );
      roundTrip(
        const WaitForTerminalExitResponse(exitCode: 1, signal: 'SIGKILL'),
        (v) => v.toJson(),
        WaitForTerminalExitResponse.fromJson,
      );
    });

    test('KillTerminalRequest/Response round-trip', () {
      roundTrip(
        const KillTerminalRequest(sessionId: 's', terminalId: 't'),
        (v) => v.toJson(),
        KillTerminalRequest.fromJson,
      );
      roundTrip(
        const KillTerminalResponse(),
        (v) => v.toJson(),
        KillTerminalResponse.fromJson,
      );
    });
  });

  group('auth types', () {
    test('Implementation round-trips', () {
      roundTrip(
        const Implementation(name: 'app', version: '1.0', title: 'App'),
        (v) => v.toJson(),
        Implementation.fromJson,
      );
    });

    test('AuthMethodAgent round-trips', () {
      roundTrip(
        const AuthMethodAgent(id: 'm1', name: 'API Key', description: 'desc'),
        (v) => v.toJson(),
        AuthMethodAgent.fromJson,
      );
    });

    test('AuthMethod.fromJson returns AgentAuthMethod', () {
      final m = AuthMethod.fromJson({'id': 'x', 'name': 'y'});
      expect(m, isA<AgentAuthMethod>());
      expect(m.id, 'x');
      expect((m as AgentAuthMethod).agent.name, 'y');
    });

    test('AuthenticateRequest/Response round-trip', () {
      roundTrip(
        const AuthenticateRequest(methodId: 'm1'),
        (v) => v.toJson(),
        AuthenticateRequest.fromJson,
      );
      roundTrip(
        const AuthenticateResponse(),
        (v) => v.toJson(),
        AuthenticateResponse.fromJson,
      );
    });

    test('LogoutRequest/Response round-trip', () {
      roundTrip(
        const LogoutRequest(),
        (v) => v.toJson(),
        LogoutRequest.fromJson,
      );
      roundTrip(
        const LogoutResponse(),
        (v) => v.toJson(),
        LogoutResponse.fromJson,
      );
    });
  });

  group('capabilities sub-types', () {
    test('PromptCapabilities round-trips', () {
      roundTrip(
        const PromptCapabilities(
            image: true, audio: true, embeddedContext: true),
        (v) => v.toJson(),
        PromptCapabilities.fromJson,
      );
    });

    test('McpCapabilities round-trips', () {
      roundTrip(
        const McpCapabilities(http: true, sse: false),
        (v) => v.toJson(),
        McpCapabilities.fromJson,
      );
    });

    test('FileSystemCapabilities round-trips', () {
      roundTrip(
        const FileSystemCapabilities(readTextFile: true, writeTextFile: true),
        (v) => v.toJson(),
        FileSystemCapabilities.fromJson,
      );
    });

    test('CapabilityFlag round-trips', () {
      roundTrip(
        const CapabilityFlag(meta: {'x': 1}),
        (v) => v.toJson(),
        CapabilityFlag.fromJson,
      );
    });

    test('SessionCapabilities full round-trips', () {
      roundTrip(
        const SessionCapabilities(
          list: CapabilityFlag(),
          delete: CapabilityFlag(),
          additionalDirectories: CapabilityFlag(),
          resume: CapabilityFlag(),
          close: CapabilityFlag(),
        ),
        (v) => v.toJson(),
        SessionCapabilities.fromJson,
      );
    });

    test('AgentAuthCapabilities round-trips', () {
      roundTrip(
        const AgentAuthCapabilities(logout: LogoutCapabilities()),
        (v) => v.toJson(),
        AgentAuthCapabilities.fromJson,
      );
    });

    test('BooleanConfigOptionCapabilities round-trips', () {
      roundTrip(
        const BooleanConfigOptionCapabilities(),
        (v) => v.toJson(),
        BooleanConfigOptionCapabilities.fromJson,
      );
    });

    test('SessionConfigOptionsCapabilities round-trips', () {
      roundTrip(
        const SessionConfigOptionsCapabilities(
          boolean: BooleanConfigOptionCapabilities(),
        ),
        (v) => v.toJson(),
        SessionConfigOptionsCapabilities.fromJson,
      );
    });

    test('ClientSessionCapabilities round-trips', () {
      roundTrip(
        const ClientSessionCapabilities(
          configOptions: SessionConfigOptionsCapabilities(
            boolean: BooleanConfigOptionCapabilities(),
          ),
        ),
        (v) => v.toJson(),
        ClientSessionCapabilities.fromJson,
      );
    });

    test('AgentCapabilities full round-trips', () {
      roundTrip(
        const AgentCapabilities(
          loadSession: true,
          promptCapabilities: PromptCapabilities(image: true),
          mcpCapabilities: McpCapabilities(http: true, sse: true),
          sessionCapabilities: SessionCapabilities(close: CapabilityFlag()),
          auth: AgentAuthCapabilities(logout: LogoutCapabilities()),
        ),
        (v) => v.toJson(),
        AgentCapabilities.fromJson,
      );
    });

    test('defaults are false when fields absent', () {
      final caps = AgentCapabilities.fromJson({});
      expect(caps.loadSession, false);
    });
  });

  group('session lifecycle requests', () {
    test('LoadSessionRequest round-trips', () {
      roundTrip(
        const LoadSessionRequest(
          sessionId: 'old',
          cwd: '/home',
          additionalDirectories: ['/x'],
          mcpServers: [McpServerStdio(name: 's', command: '/c', args: [])],
        ),
        (v) => v.toJson(),
        LoadSessionRequest.fromJson,
      );
    });

    test('LoadSessionResponse round-trips with modes + config', () {
      roundTrip(
        const LoadSessionResponse(
          modes: SessionModeState(
            currentModeId: 'm',
            availableModes: [SessionMode(id: 'm', name: 'M')],
          ),
          configOptions: [
            SessionConfigBooleanOption(id: 'b', name: 'B', currentValue: false),
          ],
        ),
        (v) => v.toJson(),
        LoadSessionResponse.fromJson,
      );
    });

    test('ListSessionsRequest/Response round-trip', () {
      roundTrip(
        const ListSessionsRequest(cwd: '/home', cursor: 'abc'),
        (v) => v.toJson(),
        ListSessionsRequest.fromJson,
      );
      roundTrip(
        const ListSessionsResponse(
          sessions: [SessionInfo(sessionId: 's', cwd: '/')],
          nextCursor: 'next',
        ),
        (v) => v.toJson(),
        ListSessionsResponse.fromJson,
      );
    });

    test('DeleteSessionRequest/Response round-trip', () {
      roundTrip(
        const DeleteSessionRequest(sessionId: 's'),
        (v) => v.toJson(),
        DeleteSessionRequest.fromJson,
      );
      roundTrip(
        const DeleteSessionResponse(),
        (v) => v.toJson(),
        DeleteSessionResponse.fromJson,
      );
    });

    test('ResumeSessionRequest round-trips', () {
      roundTrip(
        const ResumeSessionRequest(
          sessionId: 'r',
          cwd: '/w',
          mcpServers: [McpServerHttp(name: 'h', url: 'http://x')],
        ),
        (v) => v.toJson(),
        ResumeSessionRequest.fromJson,
      );
    });

    test('CloseSessionRequest/Response round-trip', () {
      roundTrip(
        const CloseSessionRequest(sessionId: 'c'),
        (v) => v.toJson(),
        CloseSessionRequest.fromJson,
      );
      roundTrip(
        const CloseSessionResponse(),
        (v) => v.toJson(),
        CloseSessionResponse.fromJson,
      );
    });

    test('SetSessionModeRequest/Response round-trip', () {
      roundTrip(
        const SetSessionModeRequest(sessionId: 's', modeId: 'plan'),
        (v) => v.toJson(),
        SetSessionModeRequest.fromJson,
      );
      roundTrip(
        const SetSessionModeResponse(),
        (v) => v.toJson(),
        SetSessionModeResponse.fromJson,
      );
    });
  });

  group('set config option', () {
    test('SetBooleanConfigOption round-trips', () {
      final req = const SetBooleanConfigOption(
        sessionId: 's',
        configId: 'c',
        value: true,
      );
      expect(req.type, 'boolean');
      final parsed = SetSessionConfigOptionRequest.fromJson(
          jsonDecode(jsonEncode(req.toJson())) as Map<String, Object?>);
      expect(parsed, isA<SetBooleanConfigOption>());
    });

    test('SetValueIdConfigOption round-trips', () {
      final req = const SetValueIdConfigOption(
        sessionId: 's',
        configId: 'c',
        value: 'v1',
      );
      expect(req.type, 'value_id');
      final parsed = SetSessionConfigOptionRequest.fromJson(
          jsonDecode(jsonEncode(req.toJson())) as Map<String, Object?>);
      expect(parsed, isA<SetValueIdConfigOption>());
    });

    test('SetSessionConfigOptionResponse round-trips', () {
      roundTrip(
        const SetSessionConfigOptionResponse(configOptions: [
          SessionConfigSelectOptionValue(
            id: 'm',
            name: 'Model',
            currentValue: 'gpt4',
            options: SessionConfigUngroupedOptions([]),
          ),
        ]),
        (v) => v.toJson(),
        SetSessionConfigOptionResponse.fromJson,
      );
    });
  });

  group('file system requests', () {
    test('ReadTextFileRequest full round-trips', () {
      roundTrip(
        const ReadTextFileRequest(
            sessionId: 's', path: '/f', line: 10, limit: 100),
        (v) => v.toJson(),
        ReadTextFileRequest.fromJson,
      );
    });

    test('ReadTextFileResponse round-trips', () {
      roundTrip(
        const ReadTextFileResponse(content: 'file body'),
        (v) => v.toJson(),
        ReadTextFileResponse.fromJson,
      );
    });

    test('WriteTextFileRequest/Response round-trip', () {
      roundTrip(
        const WriteTextFileRequest(sessionId: 's', path: '/f', content: 'body'),
        (v) => v.toJson(),
        WriteTextFileRequest.fromJson,
      );
      roundTrip(
        const WriteTextFileResponse(),
        (v) => v.toJson(),
        WriteTextFileResponse.fromJson,
      );
    });
  });

  group('permission types', () {
    test('PermissionOption round-trips', () {
      roundTrip(
        const PermissionOption(
          optionId: 'allow_once',
          name: 'Allow',
          kind: PermissionOptionKind.allowOnce,
        ),
        (v) => v.toJson(),
        PermissionOption.fromJson,
      );
    });

    test('PermissionOptionKind invalid throws', () {
      expect(
          () => PermissionOptionKind.fromJson('bogus'), throwsFormatException);
    });

    test('RequestPermissionRequest full round-trips', () {
      roundTrip(
        const RequestPermissionRequest(
          sessionId: 's',
          toolCall: ToolCallUpdate(
            toolCallId: 'tc',
            title: 'Read',
            kind: ToolKind.read,
            status: ToolCallStatus.pending,
            locations: [ToolCallLocation(path: '/f', line: 5)],
          ),
          options: [
            PermissionOption(
                optionId: 'a',
                name: 'A',
                kind: PermissionOptionKind.allowAlways),
          ],
        ),
        (v) => v.toJson(),
        RequestPermissionRequest.fromJson,
      );
    });

    test('PermissionSelected equality', () {
      expect(const PermissionSelected(optionId: 'x'),
          const PermissionSelected(optionId: 'x'));
    });

    test('RequestPermissionOutcome unknown throws', () {
      expect(() => RequestPermissionOutcome.fromJson({'outcome': 'maybe'}),
          throwsFormatException);
    });
  });

  group('ToolKind defaulting', () {
    test('null becomes other', () {
      expect(ToolKind.fromJson(null), ToolKind.other);
    });
  });

  group('ToolCallStatus defaulting', () {
    test('null becomes pending', () {
      expect(ToolCallStatus.fromJson(null), ToolCallStatus.pending);
    });
    test('unknown becomes pending', () {
      expect(ToolCallStatus.fromJson('xyz'), ToolCallStatus.pending);
    });
  });

  group('StopReason all values', () {
    test('each value round-trips', () {
      for (final r in StopReason.values) {
        expect(StopReason.fromJson(r.toJson()), r);
      }
    });
  });

  group('Role all values', () {
    test('each value round-trips', () {
      for (final r in Role.values) {
        expect(Role.fromJson(r.toJson()), r);
      }
    });
    test('invalid throws', () {
      expect(() => Role.fromJson('system'), throwsFormatException);
    });
  });

  group('ProtocolVersion', () {
    test('invalid throws', () {
      expect(() => ProtocolVersion.fromJson(2), throwsFormatException);
    });
  });

  group('_meta serialization', () {
    test('null _meta is omitted from JSON', () {
      const tc = TextContentBlock(text: 'hi');
      final json = tc.toJson();
      expect(json.containsKey('_meta'), isFalse,
          reason: '_meta should be omitted when empty');
    });

    test('non-empty _meta is included', () {
      const tc = TextContentBlock(text: 'hi', meta: {'custom': true});
      final json = tc.toJson();
      expect(json['_meta'], {'custom': true});
    });

    test('round-trip preserves _meta', () {
      final tc = const TextContentBlock(text: 'x', meta: {'a': 'b'});
      final reparsed = TextContentBlock.fromJson(
          jsonDecode(jsonEncode(tc.toJson())) as Map<String, Object?>);
      expect(reparsed.meta, {'a': 'b'});
    });
  });
}
