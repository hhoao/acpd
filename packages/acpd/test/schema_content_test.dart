import 'dart:convert';
import 'package:test/test.dart';
import 'package:acpd/acpd.dart';

/// Re-serializes a value and asserts the JSON matches the original output.
void roundTrip<T>(T value, Map<String, Object?> Function(T) toJson,
    T Function(Map<String, Object?>) fromJson) {
  final original = toJson(value);
  final encoded = jsonEncode(original);
  final reparsed = fromJson(jsonDecode(encoded) as Map<String, Object?>);
  expect(toJson(reparsed), equals(original), reason: 'round-trip: $encoded');
}

void main() {
  group('Annotations', () {
    test('round-trips with all fields', () {
      roundTrip(
        const Annotations(
          audience: ['user'],
          lastModified: '2026-01-01T00:00:00Z',
          priority: 0.5,
          meta: {'k': 'v'},
        ),
        (v) => v.toJson(),
        Annotations.fromJson,
      );
    });

    test('round-trips empty', () {
      roundTrip(const Annotations(), (v) => v.toJson(), Annotations.fromJson);
    });

    test('drops malformed audience gracefully', () {
      final a = Annotations.fromJson({
        'audience': [1, 2, 'user'],
      });
      expect(a.audience, ['user']);
    });
  });

  group('AudioContent', () {
    test('round-trips', () {
      roundTrip(
        const AudioContent(data: 'UklGRg==', mimeType: 'audio/wav'),
        (v) => v.toJson(),
        AudioContent.fromJson,
      );
    });

    test('parses as ContentBlock via discriminator', () {
      final b = ContentBlock.fromJson(
          {'type': 'audio', 'data': 'x', 'mimeType': 'audio/mpeg'});
      expect(b, isA<AudioContent>());
      expect((b as AudioContent).mimeType, 'audio/mpeg');
    });
  });

  group('ResourceContents', () {
    test('TextResourceContents round-trips via ResourceContents.fromJson', () {
      final rc = const TextResourceContents(
        text: 'hello',
        uri: 'file:///a',
        mimeType: 'text/plain',
      );
      roundTrip(rc, (v) => v.toJson(), ResourceContents.fromJson);
    });

    test('BlobResourceContents round-trips via ResourceContents.fromJson', () {
      final rc = const BlobResourceContents(
        blob: 'AAAA',
        uri: 'file:///b',
        mimeType: 'application/octet-stream',
      );
      roundTrip(rc, (v) => v.toJson(), ResourceContents.fromJson);
    });

    test('throws when neither text nor blob present', () {
      expect(
          () => ResourceContents.fromJson({'uri': 'x'}), throwsFormatException);
    });

    test('EmbeddedResource with blob round-trips', () {
      final er = const EmbeddedResource(
        resource: BlobResourceContents(blob: 'QkM=', uri: 'file:///c'),
      );
      roundTrip(er, (v) => v.toJson(), EmbeddedResource.fromJson);
    });
  });

  group('ImageContent edge cases', () {
    test('with uri and annotations round-trips', () {
      roundTrip(
        const ImageContent(
          data: 'iVBOR==',
          mimeType: 'image/png',
          uri: 'file:///img.png',
          annotations: Annotations(priority: 1.0),
        ),
        (v) => v.toJson(),
        ImageContent.fromJson,
      );
    });
  });

  group('ResourceLink full fields', () {
    test('round-trips with all optional fields', () {
      roundTrip(
        const ResourceLink(
          name: 'doc',
          uri: 'file:///doc.md',
          title: 'Documentation',
          description: 'The docs',
          mimeType: 'text/markdown',
          size: 1234,
        ),
        (v) => v.toJson(),
        ResourceLink.fromJson,
      );
    });
  });

  group('ToolCallContent sealed union', () {
    test('ToolCallContentBlock round-trips', () {
      final tcc = const ToolCallContentBlock(
        content: TextContentBlock(text: 'output'),
      );
      roundTrip(tcc, (v) => v.toJson(), ToolCallContent.fromJson);
    });

    test('ToolCallDiff round-trips', () {
      final tcd = const ToolCallDiff(
        path: '/tmp/f.txt',
        newText: 'new',
        oldText: 'old',
      );
      final json = tcd.toJson();
      expect(json['type'], 'diff');
      final parsed = ToolCallContent.fromJson(
          jsonDecode(jsonEncode(json)) as Map<String, Object?>);
      expect(parsed, isA<ToolCallDiff>());
    });

    test('ToolCallTerminal round-trips', () {
      final tct = const ToolCallTerminal(terminalId: 't1');
      final json = tct.toJson();
      expect(json['type'], 'terminal');
      final parsed = ToolCallContent.fromJson(
          jsonDecode(jsonEncode(json)) as Map<String, Object?>);
      expect(parsed, isA<ToolCallTerminal>());
    });

    test('unknown type throws', () {
      expect(() => ToolCallContent.fromJson({'type': 'nope'}),
          throwsFormatException);
    });
  });

  group('Content / Diff / Terminal / ContentChunk', () {
    test('Content wrapper round-trips', () {
      final c = const Content(content: TextContentBlock(text: 'x'));
      roundTrip(c, (v) => v.toJson(), Content.fromJson);
    });

    test('Diff round-trips (with and without oldText)', () {
      roundTrip(
        const Diff(path: '/a', newText: 'n', oldText: 'o'),
        (v) => v.toJson(),
        Diff.fromJson,
      );
      roundTrip(
        const Diff(path: '/a', newText: 'n'),
        (v) => v.toJson(),
        Diff.fromJson,
      );
    });

    test('Terminal round-trips', () {
      roundTrip(
        const Terminal(terminalId: 't9'),
        (v) => v.toJson(),
        Terminal.fromJson,
      );
    });

    test('ContentChunk round-trips with messageId', () {
      roundTrip(
        const ContentChunk(
          content: TextContentBlock(text: 'chunk'),
          messageId: 'm-1',
        ),
        (v) => v.toJson(),
        ContentChunk.fromJson,
      );
    });
  });

  group('ContentBlock error case', () {
    test('unknown type throws FormatException', () {
      expect(() => ContentBlock.fromJson({'type': 'mystery'}),
          throwsFormatException);
    });
  });
}
