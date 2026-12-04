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
  group('Plan / PlanEntry', () {
    test('PlanEntry round-trips', () {
      roundTrip(
        const PlanEntry(
          content: 'Task A',
          priority: PlanEntryPriority.high,
          status: PlanEntryStatus.inProgress,
        ),
        (v) => v.toJson(),
        PlanEntry.fromJson,
      );
    });

    test('Plan round-trips with multiple entries', () {
      roundTrip(
        const Plan(entries: [
          PlanEntry(
              content: 'A',
              priority: PlanEntryPriority.low,
              status: PlanEntryStatus.pending),
          PlanEntry(
              content: 'B',
              priority: PlanEntryPriority.medium,
              status: PlanEntryStatus.completed),
        ]),
        (v) => v.toJson(),
        Plan.fromJson,
      );
    });

    test('PlanEntryPriority invalid throws', () {
      expect(() => PlanEntryPriority.fromJson('urgent'), throwsFormatException);
    });

    test('PlanEntryStatus invalid throws', () {
      expect(() => PlanEntryStatus.fromJson('done'), throwsFormatException);
    });
  });

  group('Cost / UsageUpdate', () {
    test('Cost round-trips', () {
      roundTrip(
        const Cost(amount: 1.5, currency: 'USD'),
        (v) => v.toJson(),
        Cost.fromJson,
      );
    });

    test('UsageUpdate round-trips with cost', () {
      roundTrip(
        const UsageUpdate(
            used: 100, size: 8000, cost: Cost(amount: 2.0, currency: 'USD')),
        (v) => v.toJson(),
        UsageUpdate.fromJson,
      );
    });

    test('UsageUpdate round-trips without cost', () {
      roundTrip(
        const UsageUpdate(used: 50, size: 4096),
        (v) => v.toJson(),
        UsageUpdate.fromJson,
      );
    });
  });

  group('SessionInfo / SessionInfoUpdate', () {
    test('SessionInfo round-trips with all fields', () {
      roundTrip(
        const SessionInfo(
          sessionId: 's1',
          cwd: '/home',
          additionalDirectories: ['/a', '/b'],
          title: 'My Session',
          updatedAt: '2026-01-01',
        ),
        (v) => v.toJson(),
        SessionInfo.fromJson,
      );
    });

    test('SessionInfo minimal round-trips', () {
      roundTrip(
        const SessionInfo(sessionId: 's', cwd: '/'),
        (v) => v.toJson(),
        SessionInfo.fromJson,
      );
    });

    test('SessionInfoUpdate round-trips', () {
      roundTrip(
        const SessionInfoUpdate(title: 'New Title', updatedAt: '2026-02-01'),
        (v) => v.toJson(),
        SessionInfoUpdate.fromJson,
      );
    });
  });

  group('AvailableCommand / AvailableCommandsUpdate', () {
    test('AvailableCommand without input round-trips', () {
      roundTrip(
        const AvailableCommand(name: 'run', description: 'Run something'),
        (v) => v.toJson(),
        AvailableCommand.fromJson,
      );
    });

    test('AvailableCommand with unstructured input round-trips', () {
      roundTrip(
        const AvailableCommand(
          name: 'search',
          description: 'Search code',
          input: UnstructuredCommandInput(hint: 'query'),
        ),
        (v) => v.toJson(),
        AvailableCommand.fromJson,
      );
    });

    test('AvailableCommandsUpdate round-trips', () {
      roundTrip(
        const AvailableCommandsUpdate(availableCommands: [
          AvailableCommand(name: 'a', description: 'A'),
        ]),
        (v) => v.toJson(),
        AvailableCommandsUpdate.fromJson,
      );
    });
  });

  group('CurrentModeUpdate / ConfigOptionUpdate', () {
    test('CurrentModeUpdate round-trips', () {
      roundTrip(
        const CurrentModeUpdate(currentModeId: 'plan'),
        (v) => v.toJson(),
        CurrentModeUpdate.fromJson,
      );
    });

    test('ConfigOptionUpdate round-trips', () {
      roundTrip(
        const ConfigOptionUpdate(configOptions: [
          SessionConfigBooleanOption(id: 'b', name: 'B', currentValue: true),
        ]),
        (v) => v.toJson(),
        ConfigOptionUpdate.fromJson,
      );
    });
  });

  group('SessionMode / SessionModeState', () {
    test('SessionMode round-trips', () {
      roundTrip(
        const SessionMode(
            id: 'plan', name: 'Plan', description: 'Planning mode'),
        (v) => v.toJson(),
        SessionMode.fromJson,
      );
    });

    test('SessionModeState round-trips', () {
      roundTrip(
        const SessionModeState(
          currentModeId: 'normal',
          availableModes: [
            SessionMode(id: 'normal', name: 'Normal'),
            SessionMode(id: 'plan', name: 'Plan'),
          ],
        ),
        (v) => v.toJson(),
        SessionModeState.fromJson,
      );
    });
  });

  group('SessionConfigOptionCategory edge cases', () {
    test('null parses to custom empty', () {
      final c = SessionConfigOptionCategory.fromJson(null);
      expect(c.toJson(), '');
    });

    test('equality and hashCode', () {
      expect(
          SessionConfigOptionCategory.mode, SessionConfigOptionCategory.mode);
      expect(SessionConfigOptionCategory.mode.hashCode,
          SessionConfigOptionCategory.mode.hashCode);
      expect(
          SessionConfigOptionCategory.mode != SessionConfigOptionCategory.model,
          true);
    });
  });

  group('SessionConfigSelectOptions parsing', () {
    test('ungrouped round-trips', () {
      const opts = SessionConfigUngroupedOptions([
        SessionConfigSelectOption(value: 'v1', name: 'V1'),
      ]);
      final json = opts.toJson();
      expect(json.first, isA<Map<String, Object?>>());
      expect(SessionConfigSelectOptions.fromJson(json),
          isA<SessionConfigUngroupedOptions>());
    });

    test('grouped round-trips', () {
      const opts = SessionConfigGroupedOptions([
        SessionConfigSelectGroup(
          group: 'g1',
          name: 'Group 1',
          options: [SessionConfigSelectOption(value: 'v', name: 'V')],
        ),
      ]);
      final json = opts.toJson();
      expect(SessionConfigSelectOptions.fromJson(json),
          isA<SessionConfigGroupedOptions>());
    });

    test('empty list returns null', () {
      expect(SessionConfigSelectOptions.fromJson([]), isNull);
    });
  });

  group('Compaction', () {
    test('compaction_update parses and round-trips', () {
      final json = <String, Object?>{
        'sessionUpdate': 'compaction_update',
        'compactionId': 'cmp-1',
        'status': 'completed',
        'summary': [
          {'type': 'text', 'text': 'kept history'},
        ],
      };

      final update = SessionUpdate.fromJson(json);
      expect(update, isA<CompactionUpdateSession>());
      final compaction = update as CompactionUpdateSession;
      expect(compaction.compactionId, 'cmp-1');
      expect(compaction.status, CompactionStatus.completed);
      expect(
        compaction.summary,
        [const TextContentBlock(text: 'kept history')],
      );
      expect(compaction.toJson(), equals(json));
    });

    test('unknown compaction status degrades to other', () {
      final update = SessionUpdate.fromJson(<String, Object?>{
        'sessionUpdate': 'compaction_update',
        'compactionId': 'cmp-1',
        'status': 'paused',
      }) as CompactionUpdateSession;
      expect(update.status, CompactionStatus.other);
    });

    test('compaction_summary_chunk round-trips', () {
      final json = <String, Object?>{
        'sessionUpdate': 'compaction_summary_chunk',
        'compactionId': 'cmp-1',
        'content': {'type': 'text', 'text': 'part'},
      };

      final chunk =
          SessionUpdate.fromJson(json) as CompactionSummaryChunkSession;
      expect(chunk.compactionId, 'cmp-1');
      expect(chunk.content, const TextContentBlock(text: 'part'));
      expect(chunk.toJson(), equals(json));
    });

    test('client session capabilities advertise compaction', () {
      const capabilities = ClientSessionCapabilities(
        compaction: CompactionCapabilities(),
      );
      final json = capabilities.toJson();
      expect(json['compaction'], isEmpty);
      expect(
        ClientSessionCapabilities.fromJson(json).compaction,
        isA<CompactionCapabilities>(),
      );
    });
  });
}
