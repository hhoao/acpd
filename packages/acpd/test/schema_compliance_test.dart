import 'package:test/test.dart';
import 'package:acpd/acpd.dart';

void main() {
  group('schema compliance: x-deserialize-skip-invalid-items', () {
    test('ToolCall.content skips invalid items', () {
      final tc = ToolCall.fromJson({
        'toolCallId': 'tc1',
        'title': 'Run',
        'content': [
          {
            'type': 'content',
            'content': {'type': 'text', 'text': 'ok'}
          },
          'INVALID_ITEM',
          42,
          null,
          {'type': 'diff', 'path': '/f', 'newText': 'n'},
        ],
      });
      expect(tc.content.length, 2);
    });

    test('Plan.entries skips invalid items', () {
      final plan = Plan.fromJson({
        'entries': [
          {
            'content': 'A',
            'priority': 'high',
            'status': 'pending',
          },
          'GARBAGE',
          {
            'content': 'B',
            'priority': 'low',
            'status': 'completed',
          },
        ],
      });
      expect(plan.entries.length, 2);
    });

    test('ListSessionsResponse.sessions skips invalid items', () {
      final resp = ListSessionsResponse.fromJson({
        'sessions': [
          {'sessionId': 's1', 'cwd': '/'},
          null,
          'not-a-map',
          {'sessionId': 's2', 'cwd': '/home'},
        ],
      });
      expect(resp.sessions.length, 2);
    });

    test('InitializeResponse.authMethods skips invalid items', () {
      final resp = InitializeResponse.fromJson({
        'protocolVersion': 1,
        'authMethods': [
          {'id': 'm1', 'name': 'API'},
          42,
          null,
          {'id': 'm2', 'name': 'OAuth'},
        ],
      });
      expect(resp.authMethods.length, 2);
    });

    test('NewSessionResponse.configOptions skips invalid items', () {
      final resp = NewSessionResponse.fromJson({
        'sessionId': 's1',
        'configOptions': [
          {'type': 'boolean', 'id': 'b', 'name': 'B', 'currentValue': true},
          'junk',
          null,
        ],
      });
      expect(resp.configOptions.length, 1);
    });
  });

  group('schema compliance: x-deserialize-default-on-error', () {
    test('ToolKind unknown value defaults to other (not throw)', () {
      expect(ToolKind.fromJson('nonexistent'), ToolKind.other);
    });

    test('ToolCallStatus unknown value defaults to pending (not throw)', () {
      expect(ToolCallStatus.fromJson('nonexistent'), ToolCallStatus.pending);
    });

    test('Annotations.audience filters non-string items', () {
      final a = Annotations.fromJson({
        'audience': ['user', 42, null, 'assistant'],
      });
      expect(a.audience, ['user', 'assistant']);
    });

    test('Annotations.priority accepts numeric', () {
      final a = Annotations.fromJson({'priority': 0.5});
      expect(a.priority, 0.5);
    });

    test('SessionConfigOptionCategory handles null gracefully', () {
      final c = SessionConfigOptionCategory.fromJson(null);
      expect(c.toJson(), '');
    });
  });

  group('schema compliance: required field validation', () {
    test('PromptRequest requires sessionId', () {
      expect(() => PromptRequest.fromJson({}), throwsFormatException);
    });

    test('PromptRequest prompt array round-trips', () {
      final req = PromptRequest.fromJson({
        'sessionId': 's',
        'prompt': [
          {'type': 'text', 'text': 'hello'}
        ],
      });
      expect(req.prompt.length, 1);
      expect(req.prompt.first, isA<TextContentBlock>());
    });

    test('ToolCall requires toolCallId and title', () {
      expect(
          () => ToolCall.fromJson({'toolCallId': 't'}), throwsFormatException);
      expect(() => ToolCall.fromJson({'title': 'T'}), throwsFormatException);
    });

    test('InitializeResponse requires protocolVersion', () {
      expect(() => InitializeResponse.fromJson({}), throwsFormatException);
    });

    test('PermissionOption requires all fields', () {
      expect(() => PermissionOption.fromJson({'optionId': 'a', 'name': 'A'}),
          throwsFormatException);
    });
  });

  group('schema compliance: extra unknown keys ignored', () {
    test('TextContentBlock ignores unknown keys', () {
      final tc = TextContentBlock.fromJson(
          {'type': 'text', 'text': 'hi', 'futureField': 42, 'another': {}});
      expect(tc.text, 'hi');
    });

    test('InitializeRequest ignores unknown keys', () {
      final req = InitializeRequest.fromJson({
        'protocolVersion': 1,
        'futureCapability': true,
      });
      expect(req.protocolVersion, ProtocolVersion.v1);
    });
  });

  group('schema compliance: _meta omission', () {
    test('all types with empty _meta omit the field', () {
      const tc = TextContentBlock(text: 'x');
      expect(tc.toJson().containsKey('_meta'), isFalse);

      const plan = Plan(entries: []);
      expect(plan.toJson().containsKey('_meta'), isFalse);

      const tc2 = ToolCall(toolCallId: 't', title: 'T');
      expect(tc2.toJson().containsKey('_meta'), isFalse);
    });
  });

  group('schema compliance: discriminator dispatch', () {
    test('ContentBlock dispatches all 5 types', () {
      for (final entry in [
        ['text', isA<TextContentBlock>()],
        ['image', isA<ImageContent>()],
        ['audio', isA<AudioContent>()],
        ['resource_link', isA<ResourceLink>()],
        ['embedded_resource', isA<EmbeddedResource>()],
      ]) {
        final type = entry[0] as String;
        final matcher = entry[1];
        final json = <String, Object?>{'type': type};
        // Add minimum required fields per type
        switch (type) {
          case 'text':
            json['text'] = 'x';
          case 'image':
            json['data'] = 'd';
            json['mimeType'] = 'image/png';
          case 'audio':
            json['data'] = 'd';
            json['mimeType'] = 'audio/wav';
          case 'resource_link':
            json['name'] = 'n';
            json['uri'] = 'u';
          case 'embedded_resource':
            json['resource'] = {'text': 't', 'uri': 'u'};
        }
        expect(ContentBlock.fromJson(json), matcher);
      }
    });

    test('SessionUpdate dispatches all 11 variants', () {
      final cases = [
        ['user_message_chunk', isA<UserMessageChunk>()],
        ['agent_message_chunk', isA<AgentMessageChunk>()],
        ['agent_thought_chunk', isA<AgentThoughtChunk>()],
        ['tool_call', isA<ToolCallUpdateSession>()],
        ['tool_call_update', isA<ToolCallStatusUpdate>()],
        ['plan', isA<PlanUpdate>()],
        ['available_commands_update', isA<AvailableCommandsSessionUpdate>()],
        ['current_mode_update', isA<CurrentModeSessionUpdate>()],
        ['config_option_update', isA<ConfigOptionSessionUpdate>()],
        ['session_info_update', isA<SessionInfoSessionUpdate>()],
        ['usage_update', isA<UsageSessionUpdate>()],
      ];
      for (final entry in cases) {
        final kind = entry[0] as String;
        final matcher = entry[1];
        final json = <String, Object?>{'sessionUpdate': kind};
        // Add minimum required fields
        switch (kind) {
          case 'user_message_chunk':
          case 'agent_message_chunk':
          case 'agent_thought_chunk':
            json['content'] = {'type': 'text', 'text': 'x'};
          case 'tool_call':
            json['toolCallId'] = 't';
            json['title'] = 'T';
          case 'tool_call_update':
            json['toolCallId'] = 't';
          case 'plan':
            json['entries'] = [];
          case 'available_commands_update':
            json['availableCommands'] = [];
          case 'current_mode_update':
            json['currentModeId'] = 'm';
          case 'config_option_update':
            json['configOptions'] = [];
          case 'usage_update':
            json['used'] = 1;
        }
        expect(SessionUpdate.fromJson(json), matcher, reason: 'variant: $kind');
      }
    });
  });
}
