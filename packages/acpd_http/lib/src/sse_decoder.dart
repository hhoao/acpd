import 'package:acpd/acpd.dart';

/// Incrementally decodes Server-Sent Events and returns complete `data`
/// payloads. Non-data fields and comments are intentionally ignored.
final class SseDecoder {
  final StringBuffer _buffer = StringBuffer();
  final List<String> _data = <String>[];

  List<String> add(String chunk) {
    _buffer.write(chunk);
    var remaining = _buffer.toString();
    final events = <String>[];
    var newline = remaining.indexOf('\n');
    while (newline >= 0) {
      var line = remaining.substring(0, newline);
      remaining = remaining.substring(newline + 1);
      if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
      _processLine(line, events);
      newline = remaining.indexOf('\n');
    }
    _buffer
      ..clear()
      ..write(remaining);
    return events;
  }

  List<String> close() {
    final events = <String>[];
    var line = _buffer.toString();
    _buffer.clear();
    if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
    if (line.isNotEmpty) _processLine(line, events);
    _dispatch(events);
    return events;
  }

  void _processLine(String line, List<String> events) {
    if (line.isEmpty) {
      _dispatch(events);
      return;
    }
    if (line.startsWith(':')) return;
    final separator = line.indexOf(':');
    final field = separator < 0 ? line : line.substring(0, separator);
    if (field != 'data') return;
    var value = separator < 0 ? '' : line.substring(separator + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    _data.add(value);
  }

  void _dispatch(List<String> events) {
    if (_data.isEmpty) return;
    final data = _data.join('\n');
    _data.clear();
    if (data.trim().isNotEmpty) events.add(data);
  }
}

/// Decodes one complete ACP JSON-RPC frame carried by an SSE data payload.
TransportFrame decodeSseFrame(String data) => decodeFrame(data);
