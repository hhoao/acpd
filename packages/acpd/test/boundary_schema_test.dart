import 'dart:convert';
import 'package:test/test.dart';
import 'package:acpd/acpd.dart';

void main() {
  group('schema boundary: empty/null/missing', () {
    test('TextContentBlock with empty text round-trips', () {
      const tc = TextContentBlock(text: '');
      final json = tc.toJson();
      expect(json['text'], '');
      expect(
          TextContentBlock.fromJson(
                  jsonDecode(jsonEncode(json)) as Map<String, Object?>)
              .text,
          '');
    });

    test('NewSessionRequest with empty cwd round-trips', () {
      const req = NewSessionRequest(cwd: '', mcpServers: []);
      final json = req.toJson();
      expect(json['cwd'], '');
      expect(
          NewSessionRequest.fromJson(
                  jsonDecode(jsonEncode(json)) as Map<String, Object?>)
              .cwd,
          '');
    });

    test('InitializeRequest without clientInfo parses', () {
      final req = InitializeRequest.fromJson({'protocolVersion': 1});
      expect(req.clientInfo, isNull);
      expect(req.clientCapabilities, isNull);
    });

    test('missing required field throws FormatException', () {
      expect(
          () => ToolCall.fromJson({'toolCallId': 't'}), throwsFormatException);
    });

    test('extra unknown keys are ignored', () {
      final tc = TextContentBlock.fromJson(
          {'type': 'text', 'text': 'hi', 'unknownKey': 42});
      expect(tc.text, 'hi');
    });

    test('null optional fields parse to null', () {
      final rl = ResourceLink.fromJson(
          {'type': 'resource_link', 'name': 'n', 'uri': 'u', 'title': null});
      expect(rl.title, isNull);
    });
  });

  group('schema boundary: oversized fields', () {
    test('large text content round-trips', () {
      final big = 'x' * 100000;
      final tc = TextContentBlock(text: big);
      final json = tc.toJson();
      expect(
          TextContentBlock.fromJson(
                  jsonDecode(jsonEncode(json)) as Map<String, Object?>)
              .text
              .length,
          100000);
    });

    test('large array of content blocks round-trips', () {
      final plan = Plan(
          entries: List.generate(
              500,
              (i) => PlanEntry(
                    content: 'task $i',
                    priority: PlanEntryPriority.low,
                    status: PlanEntryStatus.pending,
                  )));
      final json = plan.toJson();
      expect(
          Plan.fromJson(jsonDecode(jsonEncode(json)) as Map<String, Object?>)
              .entries
              .length,
          500);
    });

    test('deeply nested additionalDirectories round-trips', () {
      final dirs = List.generate(100, (i) => '/dir$i');
      final info =
          SessionInfo(sessionId: 's', cwd: '/', additionalDirectories: dirs);
      final json = info.toJson();
      expect(
          SessionInfo.fromJson(
                  jsonDecode(jsonEncode(json)) as Map<String, Object?>)
              .additionalDirectories
              .length,
          100);
    });
  });

  group('schema boundary: enum edge cases', () {
    test('ToolKind unknown const falls back to other', () {
      expect(ToolKind.fromJson('nonexistent'), ToolKind.other);
    });

    test('SessionConfigOptionCategory custom with special chars', () {
      final c = SessionConfigOptionCategory.custom('_my_category');
      expect(c.toJson(), '_my_category');
      expect(SessionConfigOptionCategory.fromJson('_my_category'), c);
    });

    test('StopReason all five values distinct', () {
      final values = StopReason.values.map((r) => r.toJson()).toSet();
      expect(values.length, 5);
    });
  });

  group('schema boundary: _meta edge cases', () {
    test('empty _meta map is omitted', () {
      const tc = TextContentBlock(text: 'x', meta: {});
      expect(tc.toJson().containsKey('_meta'), isFalse);
    });

    test('nested _meta round-trips', () {
      const tc = TextContentBlock(text: 'x', meta: {
        'nested': {'deep': true}
      });
      final json = tc.toJson();
      final restored = TextContentBlock.fromJson(
          jsonDecode(jsonEncode(json)) as Map<String, Object?>);
      expect(restored.meta['nested'], {'deep': true});
    });
  });
}
