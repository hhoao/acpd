import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  final bytes = utf8.encode(List<String>.filled(20000, '🙂').join());
  const chunkSize = 4093;
  for (var offset = 0; offset < bytes.length; offset += chunkSize) {
    final end =
        offset + chunkSize < bytes.length ? offset + chunkSize : bytes.length;
    stderr.add(bytes.sublist(offset, end));
  }
  await stderr.flush();
}
