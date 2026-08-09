/// dart:io transport implementations for acpd.
///
/// Provides:
/// - [StdioTransport] — wraps a process's stdin/stdout (or the current
///   process's) as a newline-delimited JSON [Transport].
/// - [AcpAgent] — spawns an agent subprocess, connects its stdio, and manages
///   the process lifecycle.
/// - [LineBufferedCodec] — frames raw byte streams as newline-delimited JSON
///   messages.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io' as io;

import 'package:acpd/acpd.dart';

/// The direction of a line on the wire, for tracing/debugging.
enum LineDirection {
  /// Client → agent.
  outbound,

  /// Agent → client.
  inbound,
}

/// Frames a byte stream into newline-delimited JSON-RPC messages.
///
/// Bytes are accumulated in a bounded buffer and split on `\n`. Each complete
/// line is strict-decoded as UTF-8 (malformed byte sequences deterministically
/// produce a parse error — never replacement-character corruption) and then
/// decoded as one complete [TransportFrame].
///
/// The buffer is bounded by [maxLineBytes] (default 16 MiB, aligned with the
/// console ACP write ceiling and large document/session payloads). A line that
/// exceeds the ceiling emits exactly one [ErrorCode.parseError] outcome and the
/// codec discards bytes through the next newline, after which framing recovers
/// — a single runaway line never tears down the connection.
///
/// Incomplete trailing data is held until more bytes arrive or [close] flushes
/// it. Malformed values remain frames rather than becoming stream errors, so
/// the protocol layer can answer them without tearing down unrelated traffic.
class LineBufferedCodec {
  /// Constructs a codec with an optional [maxLineBytes] line ceiling.
  LineBufferedCodec({this.maxLineBytes = 16 * 1024 * 1024})
      : _byteBuffer = Uint8List(_initialCapacity(maxLineBytes));

  static int _initialCapacity(int maximum) {
    if (maximum <= 0) {
      throw ArgumentError.value(maximum, 'maxLineBytes', 'Must be positive.');
    }
    return maximum < 8192 ? maximum : 8192;
  }

  /// Maximum number of bytes allowed in a single line (excluding the newline).
  ///
  /// A line that exceeds this ceiling produces one parse-error outcome and is
  /// discarded through its terminating newline, after which framing resumes.
  final int maxLineBytes;

  Uint8List _byteBuffer;
  int _byteLength = 0;
  final _frameController =
      StreamController<TransportFrame>.broadcast(sync: true);

  /// The stream of per-line decode outcomes, including recoverable failures.
  ///
  /// Emits one complete frame per line. Framing overflows and malformed UTF-8
  /// become [MalformedTransportFrame] values with [ErrorCode.parseError].
  Stream<TransportFrame> get frames => _frameController.stream;

  /// Feeds raw bytes into the codec.
  ///
  /// Bytes are accumulated in [_byteBuffer] until a newline. A line that
  /// exceeds [maxLineBytes] emits exactly one parse-error and enters a
  /// discarding state: every subsequent byte up to and including the next
  /// newline is dropped, so a single runaway line produces exactly one error
  /// and framing recovers cleanly at the next line boundary.
  void add(List<int> bytes) {
    if (_closed) throw StateError('LineBufferedCodec is closed');
    for (final byte in bytes) {
      if (byte == 0x0A) {
        if (_discarding) {
          _discarding = false;
          _byteLength = 0;
          continue; // end of the discarded oversized line
        }
        _flushLine();
        continue;
      }
      if (_discarding) continue; // drop bytes from the oversized line
      if (_byteLength == maxLineBytes) {
        _emitOverLimit();
        continue;
      }
      _ensureCapacity(_byteLength + 1);
      _byteBuffer[_byteLength++] = byte;
    }
  }

  void _ensureCapacity(int required) {
    if (required <= _byteBuffer.length) return;
    var capacity = _byteBuffer.length * 2;
    if (capacity < required) capacity = required;
    if (capacity > maxLineBytes) capacity = maxLineBytes;
    final grown = Uint8List(capacity)..setRange(0, _byteLength, _byteBuffer);
    _byteBuffer = grown;
  }

  /// Whether bytes are being discarded following an over-limit line.
  bool _discarding = false;
  bool _closed = false;

  /// Signals end-of-stream, flushing any unterminated trailing line.
  ///
  /// A partial line held in the buffer when the stream ends is decoded and
  /// emitted (after CR stripping). If the codec was discarding an oversized
  /// line when the stream ended, the partial bytes are dropped.
  void close() {
    if (_closed) return;
    _closed = true;
    if (!_discarding && _byteLength > 0) {
      var end = _byteLength;
      if (_byteBuffer[end - 1] == 0x0D) end--;
      if (end > 0) {
        _decodeAndEmit(Uint8List.sublistView(_byteBuffer, 0, end));
      }
    }
    _byteLength = 0;
    _discarding = false;
    _frameController.close();
  }

  void _flushLine() {
    // The LF that triggered this flush was NOT added to [_byteBuffer] (see
    // [add]); the buffer holds exactly the line's bytes. Strip a trailing CR
    // if present, then decode synchronously before reusing the buffer.
    var end = _byteLength;
    if (end > 0 && _byteBuffer[end - 1] == 0x0D) end--;
    if (end > 0) {
      _decodeAndEmit(Uint8List.sublistView(_byteBuffer, 0, end));
    }
    _byteLength = 0;
  }

  /// Emits a single parse-error for an over-limit line and enters the
  /// discarding state. The bytes accumulated so far (the oversized run) are
  /// dropped here; subsequent bytes are dropped in [add] until the LF resets
  /// the codec via the `_discarding` branch.
  void _emitOverLimit() {
    _discarding = true;
    final error = RpcError.fromCode(ErrorCode.parseError,
        data: {'reason': 'line exceeded $maxLineBytes bytes'});
    _frameController.add(
      MalformedTransportFrame(raw: '', error: error),
    );
    _byteLength = 0;
  }

  void _decodeAndEmit(List<int> lineBytes) {
    String line;
    try {
      // Strict decode: no allowMalformed. A split multibyte sequence cannot
      // reach here because we only decode at newline boundaries, so every
      // code point is complete; a genuinely malformed sequence throws and
      // becomes a deterministic parse-error.
      line = utf8.decode(lineBytes);
    } catch (_) {
      final failure = RpcError.fromCode(
        ErrorCode.parseError,
        data: const {'reason': 'line is not valid UTF-8'},
      );
      _frameController.add(
        MalformedTransportFrame(raw: '', error: failure),
      );
      return;
    }
    _frameController.add(decodeFrame(line));
  }
}

/// A [Transport] backed by a [LineBufferedCodec] reading from an input stream
/// and writing lines to an output sink.
class StdioTransport implements Transport {
  StdioTransport({
    required Stream<List<int>> input,
    required void Function(List<int>) writeOutput,
    required Future<void> Function() onClose,
    String name = 'stdio',
    this.onSend,
    this.onReceive,
  })  : _writeOutput = writeOutput,
        _onClose = onClose,
        _name = name {
    _codec = LineBufferedCodec();
    _incoming = StreamController<TransportFrame>.broadcast();
    _sub = input.listen(
      (bytes) {
        _codec.add(bytes);
      },
      onError: _incoming.addError,
      onDone: () {
        _codec.close();
      },
    );
    _codecSub = _codec.frames.listen(
      (frame) {
        onReceive?.call(frame.toWire());
        _incoming.add(frame);
      },
      onError: _incoming.addError,
      onDone: () {
        _incoming.close();
      },
    );
  }

  /// Wraps the current process's stdin/stdout as a [Transport].
  ///
  /// Convenience for building an agent that runs in the current process.
  static StdioTransport stdio({
    void Function(String line)? onSend,
    void Function(String line)? onReceive,
  }) {
    return StdioTransport(
      name: 'stdio',
      input: io.stdin,
      writeOutput: io.stdout.add,
      onClose: () async {
        await io.stdout.flush();
      },
      onSend: onSend,
      onReceive: onReceive,
    );
  }

  final void Function(List<int>) _writeOutput;
  final Future<void> Function() _onClose;
  final String _name;
  late final LineBufferedCodec _codec;
  late final StreamController<TransportFrame> _incoming;
  late final StreamSubscription<List<int>> _sub;
  late final StreamSubscription<TransportFrame> _codecSub;
  bool _closed = false;

  /// Optional trace callback invoked with each line sent to the peer.
  final void Function(String line)? onSend;

  /// Optional trace callback invoked with each line received from the peer.
  final void Function(String line)? onReceive;

  @override
  Stream<TransportFrame> get incoming => _incoming.stream;

  @override
  void send(TransportFrame frame) {
    if (_closed) {
      throw StateError('Transport "$_name" is closed');
    }
    final line = frame.toLine();
    onSend?.call(line.trim());
    _writeOutput(utf8.encode(line));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _sub.cancel();
    _codec.close();
    await _codecSub.cancel();
    await _incoming.close();
    await _onClose();
  }
}

/// Configuration for spawning an ACP agent subprocess.
///
/// Mirrors the rust-sdk `AcpAgentConfig`: an executable plus args and env,
/// with a fluent builder API ([arg]/[args]/[env]/[envs]) and accessors
/// ([command]/[arguments]/[environment]).
class AcpAgentConfig {
  const AcpAgentConfig({
    required this.command,
    this.args = const [],
    this.env = const {},
    this.workingDirectory,
  });

  /// Creates a config for the given executable, ready for fluent chaining.
  factory AcpAgentConfig.forCommand(String command) =>
      AcpAgentConfig(command: command);

  /// The agent executable (absolute path or resolvable name).
  final String command;

  /// Command-line arguments.
  final List<String> args;

  /// Environment variables (merged with the parent environment).
  final Map<String, String> env;

  /// Working directory for the subprocess.
  final String? workingDirectory;

  /// Appends one argument, returning a new config.
  AcpAgentConfig withArg(String arg) => copyWith(args: [...args, arg]);

  /// Appends multiple arguments, returning a new config.
  AcpAgentConfig withArgs(Iterable<String> values) =>
      copyWith(args: [...args, ...values]);

  /// Sets one environment variable, returning a new config.
  AcpAgentConfig withEnv(String name, String value) =>
      copyWith(env: {...env, name: value});

  /// Sets multiple environment variables, returning a new config.
  AcpAgentConfig withEnvs(Map<String, String> values) =>
      copyWith(env: {...env, ...values});

  /// Returns a copy with the given fields overridden.
  AcpAgentConfig copyWith({
    String? command,
    List<String>? args,
    Map<String, String>? env,
    String? workingDirectory,
  }) =>
      AcpAgentConfig(
        command: command ?? this.command,
        args: args ?? this.args,
        env: env ?? this.env,
        workingDirectory: workingDirectory ?? this.workingDirectory,
      );

  /// Serializes to the JSON form used by [AcpAgent.fromJson].
  Map<String, Object?> toJson() => {
        'command': command,
        if (args.isNotEmpty) 'args': args,
        if (env.isNotEmpty) 'env': env,
        if (workingDirectory != null) 'workingDirectory': workingDirectory,
      };

  /// Parses a config from its JSON form.
  factory AcpAgentConfig.fromJson(Map<String, Object?> json) {
    return AcpAgentConfig(
      command: json['command'] as String,
      args: (json['args'] as List?)?.cast<String>() ?? const [],
      env: (json['env'] as Map?)?.cast<String, String>() ?? const {},
      workingDirectory: json['workingDirectory'] as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpAgentConfig &&
          command == other.command &&
          _listEq(args, other.args) &&
          _mapEq(env, other.env) &&
          workingDirectory == other.workingDirectory;

  @override
  int get hashCode => Object.hash(
        command,
        Object.hashAll(args),
        Object.hashAllUnordered(
          env.entries.map((entry) => Object.hash(entry.key, entry.value)),
        ),
        workingDirectory,
      );
}

bool _listEq(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _mapEq(Map<String, String> a, Map<String, String> b) {
  if (a.length != b.length) return false;
  for (final key in a.keys) {
    if (a[key] != b[key]) return false;
  }
  return true;
}

/// A running ACP agent subprocess connected over stdio.
///
/// Spawns the agent with [AcpAgentConfig], exposes a [StdioTransport] for
/// communication, captures stderr, and manages the process lifecycle. Use
/// [transport] to feed a [Connection]/role. Call [close] to terminate the
/// subprocess.
///
/// Mirrors the rust-sdk `AcpAgent`: supports spawning from a config, a command
/// string, or JSON; captures stderr into a bounded tail available via
/// [stderrTail]; and invokes an optional [onLine] trace callback for every
/// line sent or received.
class AcpAgent {
  AcpAgent._(this._process, this._transport, this._stderrCapture, this._onLine);

  final io.Process _process;
  final StdioTransport _transport;
  final _StderrCapture _stderrCapture;
  final void Function(String line, LineDirection direction)? _onLine;
  Future<int>? _closeFuture;

  /// The transport for this agent.
  Transport get transport => _transport;

  /// The OS process id.
  int get pid => _process.pid;

  /// A future that completes with the agent's exit code when it terminates.
  Future<int> get exitCode => _process.exitCode;

  /// The trace callback registered at [AcpAgent.start], if any.
  void Function(String line, LineDirection direction)? get onLine => _onLine;

  /// A stream of captured stderr lines.
  ///
  /// Bounded to a tail (default 64 KiB) to avoid unbounded memory growth for
  /// noisy agents.
  Stream<String> get stderr => _stderrCapture.lines;

  /// The latest bounded stderr text, up to 64 KiB.
  String get stderrTail => _stderrCapture.tail;

  /// Spawns an agent subprocess from an [AcpAgentConfig].
  ///
  /// [onLine], if given, is invoked for every line sent to or received from
  /// the agent, with its [LineDirection].
  static Future<AcpAgent> start(
    AcpAgentConfig config, {
    void Function(String line, LineDirection direction)? onLine,
  }) async {
    final process = await io.Process.start(
      config.command,
      config.args,
      workingDirectory: config.workingDirectory,
      environment: config.env,
      runInShell: false,
    );
    final stderrCapture = _StderrCapture(process.stderr);
    final transport = StdioTransport(
      name: 'acp-agent:${process.pid}',
      input: process.stdout,
      writeOutput: process.stdin.add,
      onClose: () async {
        await process.stdin.flush().catchError((_) {});
        await process.stdin.close().catchError((_) {});
      },
      onSend: onLine == null
          ? null
          : (line) => onLine(line, LineDirection.outbound),
      onReceive:
          onLine == null ? null : (line) => onLine(line, LineDirection.inbound),
    );
    return AcpAgent._(process, transport, stderrCapture, onLine);
  }

  /// Parses a command string like `"python agent.py --flag"` and spawns it.
  ///
  /// Shell-words are split respecting quotes. Environment assignments
  /// (`NAME=value`) appearing before the command are extracted into the env.
  static Future<AcpAgent> fromCommandString(
    String input, {
    void Function(String line, LineDirection direction)? onLine,
  }) {
    return start(_parseCommandString(input), onLine: onLine);
  }

  /// Parses a JSON config object and spawns the agent.
  ///
  /// Accepts `{"command": "...", "args": [...], "env": {...}}`.
  static Future<AcpAgent> fromJson(
    Map<String, Object?> json, {
    void Function(String line, LineDirection direction)? onLine,
  }) {
    return start(AcpAgentConfig.fromJson(json), onLine: onLine);
  }

  /// Terminates the subprocess gracefully (SIGTERM then SIGKILL after a grace
  /// period), returning the exit code.
  Future<int> close() => _closeFuture ??= _close();

  Future<int> _close() async {
    await _transport.close();
    await _signalProcessTree(_process, io.ProcessSignal.sigterm);
    int code;
    try {
      code = await _process.exitCode.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      await _signalProcessTree(_process, io.ProcessSignal.sigkill);
      code = await _process.exitCode;
    }
    await _stderrCapture.close();
    return code;
  }

  /// Signals the subprocess and every descendant currently in its process tree.
  Future<bool> kill([io.ProcessSignal signal = io.ProcessSignal.sigkill]) =>
      _signalProcessTree(_process, signal);
}

/// Parses a command string into an [AcpAgentConfig].
///
/// Leading `NAME=value` tokens are treated as environment variables; the first
/// remaining token is the command, the rest are args.
AcpAgentConfig _parseCommandString(String input) {
  final tokens = _shellSplit(input);
  final env = <String, String>{};
  var i = 0;
  while (i < tokens.length) {
    final eq = _parseEnvVar(tokens[i]);
    if (eq != null) {
      env[eq.$1] = eq.$2;
      i++;
    } else {
      break;
    }
  }
  if (i >= tokens.length) {
    throw FormatException('No command found in: $input');
  }
  return AcpAgentConfig(
    command: tokens[i],
    args: tokens.sublist(i + 1),
    env: env,
  );
}

/// Minimal shell-like word splitting that respects single/double quotes.
List<String> _shellSplit(String input) {
  final result = <String>[];
  final buf = StringBuffer();
  var inSingle = false;
  var inDouble = false;
  var escape = false;
  var hasContent = false;
  for (final ch in input.codeUnits) {
    if (escape) {
      buf.writeCharCode(ch);
      escape = false;
      hasContent = true;
      continue;
    }
    if (ch == 0x5C /* \ */ && !inSingle) {
      escape = true;
      continue;
    }
    if (ch == 0x27 /* ' */ && !inDouble) {
      inSingle = !inSingle;
      hasContent = true;
      continue;
    }
    if (ch == 0x22 /* " */ && !inSingle) {
      inDouble = !inDouble;
      hasContent = true;
      continue;
    }
    if ((ch == 0x20 /* space */ || ch == 0x09 /* tab */) &&
        !inSingle &&
        !inDouble) {
      if (hasContent) {
        result.add(buf.toString());
        buf.clear();
        hasContent = false;
      }
      continue;
    }
    buf.writeCharCode(ch);
    hasContent = true;
  }
  if (escape) {
    throw const FormatException('Command string ends with an escape.');
  }
  if (inSingle || inDouble) {
    throw const FormatException('Command string contains an unclosed quote.');
  }
  if (hasContent) result.add(buf.toString());
  return result;
}

/// Parses a `NAME=value` env-var assignment, or null if not one.
(String, String)? _parseEnvVar(String s) {
  final eq = s.indexOf('=');
  if (eq <= 0) return null;
  final name = s.substring(0, eq);
  // Env-var names must be valid identifiers-ish (alnum + underscore).
  if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(name)) return null;
  return (name, s.substring(eq + 1));
}

/// Bounded stderr capture with both live lines and a queryable tail.
class _StderrCapture {
  _StderrCapture(Stream<List<int>> input) {
    _subscription = input
        .transform(
          StreamTransformer<List<int>, List<int>>.fromHandlers(
            handleData: (bytes, sink) {
              _retainTail(bytes);
              sink.add(bytes);
            },
          ),
        )
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(
          _addDecoded,
          onError: _controller.addError,
          onDone: _finish,
          cancelOnError: false,
        );
  }

  static const _maxBytes = 64 * 1024;
  final StreamController<String> _controller =
      StreamController<String>.broadcast();
  final Completer<void> _done = Completer<void>();
  final StringBuffer _lineBuffer = StringBuffer();
  final List<int> _tailBytes = <int>[];
  late final StreamSubscription<String> _subscription;
  bool _closed = false;

  Stream<String> get lines => _controller.stream;

  String get tail => utf8.decode(_tailBytes, allowMalformed: true);

  void _retainTail(List<int> bytes) {
    if (bytes.isEmpty) return;
    var truncated = false;
    if (bytes.length >= _maxBytes) {
      truncated = _tailBytes.isNotEmpty || bytes.length > _maxBytes;
      _tailBytes
        ..clear()
        ..addAll(bytes.getRange(bytes.length - _maxBytes, bytes.length));
    } else {
      _tailBytes.addAll(bytes);
      final overflow = _tailBytes.length - _maxBytes;
      if (overflow > 0) {
        _tailBytes.removeRange(0, overflow);
        truncated = true;
      }
    }
    if (truncated) {
      while (_tailBytes.isNotEmpty && (_tailBytes.first & 0xC0) == 0x80) {
        _tailBytes.removeAt(0);
      }
    }
  }

  void _addDecoded(String text) {
    _lineBuffer.write(text);
    var pending = _lineBuffer.toString();
    var newline = pending.indexOf('\n');
    while (newline >= 0) {
      var line = pending.substring(0, newline);
      if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
      if (line.isNotEmpty) _controller.add(line);
      pending = pending.substring(newline + 1);
      newline = pending.indexOf('\n');
    }
    _lineBuffer
      ..clear()
      ..write(pending);
  }

  void _finish() {
    final remaining = _lineBuffer.toString();
    _lineBuffer.clear();
    if (remaining.isNotEmpty) _controller.add(remaining);
    if (!_done.isCompleted) _done.complete();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _done.future.timeout(const Duration(seconds: 1));
    } on TimeoutException {
      await _subscription.cancel();
    }
    await _controller.close();
  }
}

Future<bool> _signalProcessTree(
  io.Process process,
  io.ProcessSignal signal,
) async {
  if (io.Platform.isWindows) {
    final arguments = <String>['/PID', '${process.pid}', '/T'];
    if (signal == io.ProcessSignal.sigkill) arguments.add('/F');
    final result =
        await io.Process.run('taskkill', arguments, runInShell: false);
    return result.exitCode == 0;
  }

  var signalled = false;
  final descendants = await _descendantProcessIds(process.pid);
  for (final pid in descendants.reversed) {
    signalled = io.Process.killPid(pid, signal) || signalled;
  }
  return process.kill(signal) || signalled;
}

Future<List<int>> _descendantProcessIds(int rootPid) async {
  final result = await io.Process.run(
    'ps',
    const <String>['-axo', 'pid=,ppid='],
    runInShell: false,
  );
  if (result.exitCode != 0) return const <int>[];
  final children = <int, List<int>>{};
  for (final line in '${result.stdout}'.split('\n')) {
    final fields = line.trim().split(RegExp(r'\s+'));
    if (fields.length != 2) continue;
    final pid = int.tryParse(fields[0]);
    final parent = int.tryParse(fields[1]);
    if (pid == null || parent == null) continue;
    children.putIfAbsent(parent, () => <int>[]).add(pid);
  }
  final resultIds = <int>[];
  final seen = <int>{rootPid};

  void collect(int parent) {
    for (final child in children[parent] ?? const <int>[]) {
      if (!seen.add(child)) continue;
      resultIds.add(child);
      collect(child);
    }
  }

  collect(rootPid);
  return resultIds;
}
