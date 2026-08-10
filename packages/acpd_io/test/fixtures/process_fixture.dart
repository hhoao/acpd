import 'dart:io';

Future<void> main(List<String> arguments) async {
  if (arguments.isEmpty) {
    stderr.writeln('A process fixture mode is required.');
    exitCode = 64;
    return;
  }

  switch (arguments.first) {
    case 'sleep':
      final seconds = int.parse(arguments[1]);
      await Future<void>.delayed(Duration(seconds: seconds));
    case 'stdout':
      stdout.writeln(arguments.skip(1).join(' '));
      await stdout.flush();
    case 'stderr':
      stderr.writeln(arguments.skip(1).join(' '));
      await stderr.flush();
    case 'stderr-env':
      stderr.writeln(Platform.environment[arguments[1]] ?? '');
      await stderr.flush();
    case 'echo':
      await stdin.pipe(stdout);
    case 'exit':
      return;
    default:
      stderr.writeln('Unknown process fixture mode: ${arguments.first}');
      exitCode = 64;
  }
}
