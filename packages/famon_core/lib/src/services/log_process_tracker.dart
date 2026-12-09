import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

/// How a log process ended when nobody stopped it.
class LogProcessExit {
  /// Creates a record of a log process that ended on its own.
  const LogProcessExit({required this.exitCode, required this.errorOutput});

  /// The exit code of the log process. Never `0`.
  final int exitCode;

  /// The last lines the log process wrote to stderr, oldest first.
  final List<String> errorOutput;
}

/// Watches a log process such as `adb logcat`, `xcrun simctl ... log stream`
/// or `idevicesyslog`, so a host can tell a stop it asked for from the
/// process ending on its own with an error.
///
/// The tracker reads the process's stderr to the end, so the host must not
/// listen to [Process.stderr] itself. It keeps only the last
/// [maxErrorLines] lines, so a long session does not grow memory.
class LogProcessTracker {
  /// Starts reading the stderr of the given process.
  LogProcessTracker(this._process, {this.maxErrorLines = 20}) {
    _stderrDone = _process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(_recordErrorLine)
        .asFuture<void>()
        .catchError((Object _) {});
  }

  final Process _process;
  late final Future<void> _stderrDone;
  final Queue<String> _errorLines = ListQueue<String>();
  bool _stopRequested = false;

  /// How many stderr lines the tracker keeps.
  final int maxErrorLines;

  /// Whether [stop] was called.
  bool get stopRequested => _stopRequested;

  /// The last stderr lines of the process, oldest first.
  List<String> get errorOutput => List.unmodifiable(_errorLines);

  void _recordErrorLine(String line) {
    if (line.trim().isEmpty) return;
    if (_errorLines.length >= maxErrorLines) _errorLines.removeFirst();
    _errorLines.add(line);
  }

  /// Stops the process on purpose, as for Q, Ctrl+C, a closed output pipe or
  /// a reached `--limit`. [unexpectedExit] then returns `null`.
  void stop() {
    _stopRequested = true;
    _process.kill();
  }

  /// Waits for the process to end and returns how it ended, or `null` when
  /// [stop] was called or it exited with code `0`.
  ///
  /// Call it once the process's stdout has closed. When the process is still
  /// running after [timeout], this returns `null` and leaves it to the
  /// caller to stop it.
  Future<LogProcessExit?> unexpectedExit({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (_stopRequested) return null;
    final int exitCode;
    try {
      exitCode = await _process.exitCode.timeout(timeout);
    } on TimeoutException {
      return null;
    }
    if (_stopRequested || exitCode == 0) return null;
    // stderr can still hold the error message after the exit code arrives.
    await _stderrDone.timeout(timeout, onTimeout: () {});
    return LogProcessExit(exitCode: exitCode, errorOutput: errorOutput);
  }
}
