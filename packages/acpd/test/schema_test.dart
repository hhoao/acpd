import 'package:test/test.dart';
import 'package:acpd/acpd.dart';
import 'dart:convert';

/// Round-trips a value through JSON and asserts the re-serialized JSON
/// matches the original serialization.
///
/// We compare JSON rather than Dart `==` because not every schema type
/// overrides equality — but every type must round-trip its own wire form.
void roundTrip<T>(T value, Map<String, Object?> Function(T) toJson,
    T Function(Map<String, Object?>) fromJson) {
  final original = toJson(value);
  final encoded = jsonEncode(original);
  final decoded = jsonDecode(encoded) as Map<String, Object?>;
  final reparsed = fromJson(decoded);
  final reserialized = toJson(reparsed);
  expect(reserialized, equals(original),
      reason: 'round-trip failed for $encoded');
}

void main() {
  group('enums', () {
    test('ProtocolVersion', () {
      expect(ProtocolVersion.fromJson(1), ProtocolVersion.v1);
      expect(ProtocolVersion.v1.toJson(), 1);
      expect(() => ProtocolVersion.fromJson(99), throwsFormatException);
    });

    test('Role', () {
      for (final r in Role.values) {
        expect(Role.fromJson(r.toJson()), r);
      }
    });

    test('ToolKind defaults to other on unknown', () {
      expect(ToolKind.fromJson('bogus'), ToolKind.other);
      expect(ToolKind.fromJson('execute'), ToolKind.execute);
      expect(ToolKind.execute.toJson(), 'execute');
    });

    test('StopReason round-trips', () {
      for (final r in StopReason.values) {
        expect(StopReason.fromJson(r.toJson()), r);
      }
      expect(() => StopReason.fromJson('nope'), throwsFormatException);
    });

    test('PermissionOptionKind round-trips', () {
      for (final k in PermissionOptionKind.values) {
        expect(PermissionOptionKind.fromJson(k.toJson()), k);
      }
    });

    test('PlanEntryPriority/Status round-trip', () {
      for (final p in PlanEntryPriority.values) {
        expect(PlanEntryPriority.fromJson(p.toJson()), p);
      }
      for (final s in PlanEntryStatus.values) {
        expect(PlanEntryStatus.fromJson(s.toJson()), s);
      }
    });

    test('ErrorCode lookup', () {
      expect(ErrorCode.fromCode(-32700), ErrorCode.parseError);
      expect(ErrorCode.fromCode(-32000), ErrorCode.authRequired);
      expect(ErrorCode.fromCode(999), isNull);
      expect(ErrorCode.methodNotFound.message, contains('Method not found'));
    });

    test('SessionConfigOptionCategory', () {
      expect(SessionConfigOptionCategory.mode.toJson(), 'mode');
      expect(SessionConfigOptionCategory.fromJson('model'),
          SessionConfigOptionCategory.model);
      final custom = SessionConfigOptionCategory.fromJson('_custom');
      expect(custom.toJson(), '_custom');
    });
  });

  group('content blocks', () {
    test('text round-trips', () {
      roundTrip(
        const TextContentBlock(text: 'hello'),
        (v) => v.toJson(),
        TextContentBlock.fromJson,
      );
    });

    test('image round-trips', () {
      roundTrip(
        const ImageContent(data: 'base64==', mimeType: 'image/png'),
        (v) => v.toJson(),
        ImageContent.fromJson,
      );
    });

    test('resource_link round-trips', () {
      roundTrip(
        const ResourceLink(name: 'file', uri: 'file:///x'),
        (v) => v.toJson(),
        ResourceLink.fromJson,
      );
    });

    test('resource text round-trips', () {
      final er = const EmbeddedResource(
        resource: TextResourceContents(text: 'hi', uri: 'file:///x'),
      );
      roundTrip(er, (v) => v.toJson(), EmbeddedResource.fromJson);
    });

    test('ContentBlock discriminator dispatches', () {
      final text = ContentBlock.fromJson({'type': 'text', 'text': 'x'});
      expect(text, isA<TextContentBlock>());
      final img = ContentBlock.fromJson(
          {'type': 'image', 'data': 'd', 'mimeType': 'image/png'});
      expect(img, isA<ImageContent>());
      expect(
          () => ContentBlock.fromJson({'type': 'nope'}), throwsFormatException);
    });
  });

  group('tool calls', () {
    test('ToolCall round-trips', () {
      final tc = const ToolCall(
        toolCallId: 'tc1',
        title: 'Read file',
        kind: ToolKind.read,
        status: ToolCallStatus.completed,
      );
      roundTrip(tc, (v) => v.toJson(), ToolCall.fromJson);
    });

    test('ToolCall preserves omitted optional enum fields', () {
      final call = ToolCall.fromJson({
        'toolCallId': 'tc1',
        'title': 'Read file',
      });

      expect(call.kind, isNull);
      expect(call.status, isNull);
      expect(call.toJson(), isNot(contains('kind')));
      expect(call.toJson(), isNot(contains('status')));
    });

    test('ToolCallUpdate round-trips', () {
      final u = const ToolCallUpdate(
        toolCallId: 'tc1',
        status: ToolCallStatus.failed,
        rawInput: <String, Object?>{
          'command': 'dart',
          'args': <String>['test'],
        },
        rawOutput: <Object?>[true, 0, 'passed'],
      );
      final json = jsonEncode(u.toJson());
      final decoded =
          ToolCallUpdate.fromJson(jsonDecode(json) as Map<String, Object?>);
      expect(decoded.toolCallId, 'tc1');
      expect(decoded.status, ToolCallStatus.failed);
      expect(decoded.rawInput, {
        'command': 'dart',
        'args': ['test'],
      });
      expect(decoded.rawOutput, [true, 0, 'passed']);
    });

    test('ToolCallUpdate preserves omitted versus cleared collections', () {
      final omitted = ToolCallUpdate.fromJson({'toolCallId': 'tc1'});
      expect(omitted.kind, isNull);
      expect(omitted.status, isNull);
      expect(omitted.content, isNull);
      expect(omitted.locations, isNull);
      expect(omitted.toJson(), isNot(contains('kind')));
      expect(omitted.toJson(), isNot(contains('status')));
      expect(omitted.toJson(), isNot(contains('content')));
      expect(omitted.toJson(), isNot(contains('locations')));

      final cleared = ToolCallUpdate.fromJson({
        'toolCallId': 'tc1',
        'content': <Object?>[],
        'locations': <Object?>[],
      });
      expect(cleared.content, isEmpty);
      expect(cleared.locations, isEmpty);
      expect(cleared.toJson()['content'], isEmpty);
      expect(cleared.toJson()['locations'], isEmpty);
    });

    test('ToolCall optional enum fields default only for unknown strings', () {
      final call = ToolCall.fromJson({
        'toolCallId': 'tc1',
        'title': 'Read file',
        'kind': 'future_kind',
        'status': 'future_status',
      });
      final update = ToolCallUpdate.fromJson({
        'toolCallId': 'tc1',
        'kind': 'future_kind',
        'status': 'future_status',
      });

      expect(call.kind, ToolKind.other);
      expect(call.status, ToolCallStatus.pending);
      expect(update.kind, ToolKind.other);
      expect(update.status, ToolCallStatus.pending);
    });
  });

  group('session updates', () {
    test('agent_message_chunk round-trips', () {
      final u = AgentMessageChunk(
        chunk: const ContentChunk(
          content: TextContentBlock(text: 'hi'),
          messageId: 'm1',
        ),
      );
      final json = u.toJson();
      expect(json['sessionUpdate'], 'agent_message_chunk');
      final parsed = SessionUpdate.fromJson(
          jsonDecode(jsonEncode(json)) as Map<String, Object?>);
      expect(parsed, isA<AgentMessageChunk>());
    });

    test('tool_call update round-trips', () {
      final u = ToolCallUpdateSession(
        toolCall: const ToolCall(toolCallId: 'tc1', title: 'Run'),
      );
      final json = u.toJson();
      expect(json['sessionUpdate'], 'tool_call');
      final parsed = SessionUpdate.fromJson(
          jsonDecode(jsonEncode(json)) as Map<String, Object?>);
      expect(parsed, isA<ToolCallUpdateSession>());
    });

    test('usage_update round-trips', () {
      final u = UsageSessionUpdate(used: 100, size: 8000);
      roundTrip(u, (v) => v.toJson(),
          (j) => SessionUpdate.fromJson(j) as UsageSessionUpdate);
    });

    test('plan round-trips', () {
      final u = PlanUpdate(
        plan: const Plan(entries: [
          PlanEntry(
            content: 'Do thing',
            priority: PlanEntryPriority.high,
            status: PlanEntryStatus.pending,
          ),
        ]),
      );
      final json = u.toJson();
      final parsed = SessionUpdate.fromJson(
          jsonDecode(jsonEncode(json)) as Map<String, Object?>);
      expect(parsed, isA<PlanUpdate>());
    });
  });

  group('session config', () {
    test('select option round-trips', () {
      final opt = const SessionConfigSelectOptionValue(
        id: 'model',
        name: 'Model',
        currentValue: 'gpt-4',
        options: SessionConfigUngroupedOptions([
          SessionConfigSelectOption(value: 'gpt-4', name: 'GPT-4'),
        ]),
      );
      final json = opt.toJson();
      expect(json['type'], 'select');
      final parsed = SessionConfigOption.fromJson(
          jsonDecode(jsonEncode(json)) as Map<String, Object?>);
      expect(parsed, isA<SessionConfigSelectOptionValue>());
    });

    test('boolean option round-trips', () {
      final opt = const SessionConfigBooleanOption(
        id: 'verbose',
        name: 'Verbose',
        currentValue: true,
      );
      roundTrip(opt, (v) => v.toJson(), SessionConfigOption.fromJson);
    });
  });

  group('mcp server', () {
    test('stdio round-trips (no type field)', () {
      final s = const McpServerStdio(
        name: 'srv',
        command: '/bin/x',
        args: ['--flag'],
      );
      final json = s.toJson();
      expect(json.containsKey('type'), isFalse);
      final parsed = McpServer.fromJson(
          jsonDecode(jsonEncode(json)) as Map<String, Object?>);
      expect(parsed, isA<McpServerStdio>());
    });

    test('http round-trips', () {
      final s = const McpServerHttp(name: 'srv', url: 'http://x');
      final json = s.toJson();
      expect(json['type'], 'http');
      expect(McpServer.fromJson(json), isA<McpServerHttp>());
    });
  });

  group('capabilities', () {
    test('AgentCapabilities round-trips', () {
      final caps = const AgentCapabilities(
        loadSession: true,
        promptCapabilities: PromptCapabilities(image: true),
      );
      roundTrip(caps, (v) => v.toJson(), AgentCapabilities.fromJson);
    });

    test('ClientCapabilities round-trips', () {
      final caps = const ClientCapabilities(
        fs: FileSystemCapabilities(readTextFile: true),
        terminal: true,
      );
      roundTrip(caps, (v) => v.toJson(), ClientCapabilities.fromJson);
    });
  });

  group('requests', () {
    test('Initialize round-trips', () {
      final req = const InitializeRequest(
        protocolVersion: ProtocolVersion.v1,
        clientInfo: Implementation(name: 'test', version: '1.0'),
      );
      roundTrip(req, (v) => v.toJson(), InitializeRequest.fromJson);

      final resp = const InitializeResponse(
        protocolVersion: ProtocolVersion.v1,
        agentCapabilities: AgentCapabilities(),
        agentInfo: Implementation(name: 'agent', version: '2.0'),
      );
      roundTrip(resp, (v) => v.toJson(), InitializeResponse.fromJson);
    });

    test('NewSession round-trips', () {
      final req = const NewSessionRequest(
        cwd: '/home',
        mcpServers: [McpServerStdio(name: 's', command: '/x', args: [])],
      );
      roundTrip(req, (v) => v.toJson(), NewSessionRequest.fromJson);
    });

    test('Prompt round-trips', () {
      final req = const PromptRequest(
        sessionId: 's1',
        prompt: [TextContentBlock(text: 'hello')],
      );
      roundTrip(req, (v) => v.toJson(), PromptRequest.fromJson);

      final resp = const PromptResponse(stopReason: StopReason.endTurn);
      roundTrip(resp, (v) => v.toJson(), PromptResponse.fromJson);
    });
  });

  group('permission', () {
    test('selected outcome round-trips', () {
      final resp = const RequestPermissionResponse(
        outcome: PermissionSelected(optionId: 'allow'),
      );
      final json = resp.toJson();
      expect(json['outcome'], 'selected');
      final parsed = RequestPermissionResponse.fromJson(
          jsonDecode(jsonEncode(json)) as Map<String, Object?>);
      expect(parsed.outcome, isA<PermissionSelected>());
    });

    test('cancelled outcome round-trips', () {
      final resp =
          const RequestPermissionResponse(outcome: PermissionCancelled());
      final json = resp.toJson();
      expect(json['outcome'], 'cancelled');
    });
  });
}
