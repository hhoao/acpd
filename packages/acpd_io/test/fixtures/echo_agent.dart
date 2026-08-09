// ignore_for_file: avoid_print
//
// A minimal ACP echo agent used by integration tests. Reads newline-delimited
// JSON-RPC from stdin, handles initialize/session/new/session/prompt, writes
// JSON-RPC to stdout. Spawned as a subprocess by echo_integration_test.dart.

import 'dart:convert';
import 'dart:io';

void main() async {
  final stdinLines =
      stdin.transform(utf8.decoder).transform(const LineSplitter());
  await for (final line in stdinLines) {
    if (line.trim().isEmpty) continue;
    final msg = jsonDecode(line) as Map<String, dynamic>;
    final id = msg['id'];
    final method = msg['method'] as String;
    final result = _handle(method, msg['params']);
    if (id != null) {
      stdout.writeln(jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'result': result,
      }));
    }
  }
}

Object? _handle(String method, dynamic params) {
  switch (method) {
    case 'initialize':
      return {
        'protocolVersion': 1,
        'agentInfo': {'name': 'echo-agent', 'version': '1.0.0'},
      };
    case 'session/new':
      return {'sessionId': 'echo-1'};
    case 'session/prompt':
      final p = params as Map<String, dynamic>;
      final promptList = p['prompt'] as List;
      final firstBlock = promptList.first as Map<String, dynamic>;
      final text = firstBlock['text'] as String? ?? '';
      // Send a session/update notification.
      stdout.writeln(jsonEncode({
        'jsonrpc': '2.0',
        'method': 'session/update',
        'params': {
          'sessionId': p['sessionId'],
          'update': {
            'sessionUpdate': 'agent_message_chunk',
            'content': {'type': 'text', 'text': 'echo: $text'},
          },
        },
      }));
      return {'stopReason': 'end_turn'};
    default:
      return <String, dynamic>{};
  }
}
