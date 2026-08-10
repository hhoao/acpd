import 'package:test/test.dart';
import 'package:acpd/acpd.dart';
import 'support/acpd_test_support.dart';

void main() {
  group('audit: Session response data capture', () {
    test('create captures modes and configOptions from response', () async {
      final pair = MemoryTransportPair();
      final agent = AgentRole().handle('session/new', (p, ctx) {
        return const NewSessionResponse(
          sessionId: 's1',
          modes: SessionModeState(
            currentModeId: 'normal',
            availableModes: [
              SessionMode(id: 'plan', name: 'Plan'),
              SessionMode(id: 'normal', name: 'Normal'),
            ],
          ),
          configOptions: [
            SessionConfigBooleanOption(id: 'b', name: 'B', currentValue: true),
          ],
        ).toJson();
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);
      final session = await Session.create(
          client, const NewSessionRequest(cwd: '.', mcpServers: []));

      expect(session.modes, isNotNull);
      expect(session.modes!.availableModes.length, 2);
      expect(session.modes!.currentModeId, 'normal');
      expect(session.configOptions.length, 1);
      expect(session.configOptions.first, isA<SessionConfigBooleanOption>());

      session.dispose();
      await client.close();
      await agent.close();
      await pair.close();
    });

    test('load captures modes from response', () async {
      final pair = MemoryTransportPair();
      final agent = AgentRole().handle('session/load', (p, ctx) {
        return const LoadSessionResponse(
          modes: SessionModeState(
            currentModeId: 'm',
            availableModes: [SessionMode(id: 'm', name: 'M')],
          ),
        ).toJson();
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);
      final session = await Session.load(
          client, const LoadSessionRequest(sessionId: 'x', cwd: '.'));

      expect(session.modes?.availableModes.first.id, 'm');

      session.dispose();
      await client.close();
      await agent.close();
      await pair.close();
    });

    test('create with no modes leaves modes null', () async {
      final pair = MemoryTransportPair();
      final agent = AgentRole().handle('session/new', (p, ctx) {
        return const NewSessionResponse(sessionId: 's').toJson();
      }).connect(pair.right);

      final client = ClientRole().connect(pair.left);
      final session = await Session.create(
          client, const NewSessionRequest(cwd: '.', mcpServers: []));

      expect(session.modes, isNull);
      expect(session.configOptions, isEmpty);

      session.dispose();
      await client.close();
      await agent.close();
      await pair.close();
    });
  });

  group('audit: CancelRequestNotification', () {
    test('round-trips', () {
      const n = CancelRequestNotification(requestId: 42);
      final json = n.toJson();
      expect(json['requestId'], 42);
      expect(CancelRequestNotification.methodName, r'$/cancel_request');
      final restored =
          CancelRequestNotification.fromJson(Map<String, Object?>.from(json));
      expect(restored.requestId, 42);
    });

    test('with string requestId', () {
      final n = const CancelRequestNotification(requestId: 'req-1');
      expect(n.toJson()['requestId'], 'req-1');
    });
  });

  test('SessionUpdateNotification exposes its wire method', () {
    expect(SessionUpdateNotification.methodName, 'session/update');
  });

  group('audit: CancelNotification', () {
    test('round-trips', () {
      final n = const CancelNotification(sessionId: 's1');
      expect(n.toJson()['sessionId'], 's1');
      expect(CancelNotification.methodName, 'session/cancel');
      final restored = CancelNotification.fromJson({'sessionId': 's1'});
      expect(restored.sessionId, 's1');
    });
  });

  group('audit: TextContent alias', () {
    test('TextContent is TextContentBlock', () {
      const tc = TextContent(text: 'hi');
      expect(tc, isA<TextContentBlock>());
      expect(tc.type, 'text');
      expect(tc.text, 'hi');
    });
  });

  group('audit: SessionConfigSelect/Boolean schema aliases', () {
    test('SessionConfigSelectOptionValue maps to schema SessionConfigSelect',
        () {
      const opt = SessionConfigSelectOptionValue(
        id: 'm',
        name: 'Model',
        currentValue: 'gpt4',
        options: SessionConfigUngroupedOptions([]),
      );
      expect(opt.type, 'select');
      expect(opt.currentValue, 'gpt4');
    });

    test('SessionConfigBooleanOption maps to schema SessionConfigBoolean', () {
      const opt =
          SessionConfigBooleanOption(id: 'b', name: 'B', currentValue: false);
      expect(opt.type, 'boolean');
      expect(opt.currentValue, isFalse);
    });
  });

  group('audit: SelectedPermissionOutcome', () {
    test('PermissionSelected is the selected outcome', () {
      const s = PermissionSelected(optionId: 'allow');
      expect(s.optionId, 'allow');
      expect(s.toJson()['outcome'], 'selected');
    });
  });
}
