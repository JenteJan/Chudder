import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:logging/logging.dart';

import 'package:chudder/util/redact_secrets.dart';

/// A text log of at most two files of [maxBytes]: [path], being written, and
/// [previousPath], the one before it. When a write would take [path] past
/// [maxBytes] it becomes [previousPath] (the older one goes) and a new [path]
/// starts.
class RotatingLogFile {
  RotatingLogFile(this.path, {this.maxBytes = 1024 * 1024});

  final String path;
  final int maxBytes;

  String get previousPath => '$path.1';

  Future<void> _queue = Future.value();

  /// Appends [text]. Writes run one after another, in the order asked for.
  Future<void> append(String text) => _enqueue(() => _append(text));

  /// The text of both files, oldest first, once every write asked for so
  /// far has landed.
  Future<String> readAll() => _enqueue(() async {
    final parts = <String>[];
    for (final name in [previousPath, path]) {
      final file = File(name);
      if (await file.exists()) parts.add(await file.readAsString());
    }
    return parts.join();
  });

  Future<T> _enqueue<T>(Future<T> Function() task) {
    final next = _queue.then((_) => task());
    _queue = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  Future<void> _append(String text) async {
    final bytes = utf8.encode(text);
    final file = File(path);
    if (await file.exists() && await file.length() + bytes.length > maxBytes) {
      final previous = File(previousPath);
      if (await previous.exists()) await previous.delete();
      await file.rename(previousPath);
    }
    await File(path).writeAsBytes(bytes, mode: FileMode.append, flush: true);
  }
}

/// The log that outlives the app: uncaught errors, player errors and
/// playback starts and stops, plus why the previous run ended where the
/// system says (see process_exit_reasons.dart). Lines are gathered in memory
/// and written together after [flushDelay], off the frame; an error is
/// written at the next turn of the event loop, before a crash can take it.
/// Every line goes through [logSafeText] before it is written, so no server
/// address or token reaches the file.
class DiagnosticLog {
  DiagnosticLog(this.file, {this.flushDelay = const Duration(milliseconds: 500)});

  final RotatingLogFile file;
  final Duration flushDelay;

  final List<String> _pending = [];
  Timer? _timer;

  /// Loggers whose INFO lines tell what playback was doing.
  static const infoLoggers = {
    'Playback',
    'VideoSurface',
    'LowMemory',
    'Diagnostics',
    'MediaControls',
    'PgsSubtitles',
    'FormatTest',
  };

  /// Whether [rec] belongs in the file: every warning and error, and the
  /// INFO lines of [infoLoggers].
  static bool wants(LogRecord rec) =>
      rec.level >= Level.WARNING || (rec.level >= Level.INFO && infoLoggers.contains(rec.loggerName));

  /// Queues [line]; [urgent] writes it at the next turn of the event loop
  /// rather than after [flushDelay].
  void add(String line, {bool urgent = false}) {
    _pending.add(line);
    if (urgent) {
      _timer?.cancel();
      _timer = Timer(Duration.zero, flush);
    } else {
      _timer ??= Timer(flushDelay, flush);
    }
  }

  /// Writes what is queued.
  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    if (_pending.isEmpty) return;
    final text = logSafeText('${_pending.join('\n')}\n');
    _pending.clear();
    try {
      await file.append(text);
    } catch (e) {
      if (kDebugMode) print('Failed to write the diagnostic log: $e');
    }
  }

  /// Both files' text, oldest first, with anything queued written first.
  Future<String> read() async {
    await flush();
    return file.readAll();
  }

  void dispose() => _timer?.cancel();
}
