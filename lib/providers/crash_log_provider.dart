import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/legacy.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';

import 'package:chudder/util/diagnostic_log.dart';
import 'package:chudder/util/error_bursts.dart';
import 'package:chudder/util/instance_slot.dart';
import 'package:chudder/models/error_log_model.dart';
import 'package:chudder/util/process_exit_reasons.dart';
import 'package:chudder/util/redact_secrets.dart';

final crashLogProvider = StateNotifierProvider<CrashLogNotifier, List<ErrorLogModel>>((ref) => CrashLogNotifier());

List<dynamic> _decodeList(String content) => jsonDecode(content) as List<dynamic>;

class CrashLogNotifier extends StateNotifier<List<ErrorLogModel>> {
  CrashLogNotifier() : super([]) {
    init();
  }

  late final Logger logger;
  final maxLength = 50;
  String? logFilePath;
  Timer? _debounceTimer;
  static const _debounceDuration = Duration(milliseconds: 500);

  /// Every record from the `Cast*` loggers, appended to a rotating text file.
  /// The in-app ring buffer only keeps WARNING+ — useless for diagnosing a
  /// cast that died while the phone sat in a pocket, where the story is told
  /// by INFO-level session events (suspended/resumed/ended, PlayNow, stops).
  String? castLogPath;
  final List<String> _castBuffer = [];
  Timer? _castFlushTimer;
  // Raised from 512K/256K: this file is the only record of a SyncPlay or
  // websocket failure on a release build, and it has to still hold that
  // failure hours later when someone thinks to look.
  static const _castLogMaxBytes = 4 * 1024 * 1024;
  static const _castLogKeepBytes = 3 * 1024 * 1024;

  /// The log that survives a crash, a kill or a restart of the device (see
  /// [DiagnosticLog]); null until its folder is known, and on the web.
  DiagnosticLog? diagnosticLog;
  final List<LogRecord> _earlyDiagnostics = [];

  void init() async {
    logger = Logger.root;
    logger.level = Level.ALL;
    logger.onRecord.listen(logPrint);

    FlutterError.onError = (FlutterErrorDetails details) => logFile(details);

    PlatformDispatcher.instance.onError = (error, stack) {
      logFile(FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'Unhandled',
      ));
      return false;
    };

    if (!kIsWeb) {
      await _initializeLogFile();
      await _loadLogsFromFile();
    }
  }

  /// On Android the app's files folder, which the system leaves alone when
  /// it clears caches for space; elsewhere beside crash_logs.json.
  Future<void> _initializeDiagnosticLog(Directory cacheDirectory) async {
    final directory = Platform.isAndroid ? await getApplicationSupportDirectory() : cacheDirectory;
    final log = DiagnosticLog(RotatingLogFile('${directory.path}/diagnostics.log'));
    diagnosticLog = log;
    for (final rec in _earlyDiagnostics) {
      log.add(diagnosticLogLine(rec), urgent: rec.level >= Level.SEVERE);
    }
    _earlyDiagnostics.clear();
    await _recordStart(log, File('${directory.path}/diagnostics_state.json'));
  }

  /// A line for this start, and on Android why the earlier runs ended,
  /// each once (see [describeExitReport]).
  Future<void> _recordStart(DiagnosticLog log, File stateFile) async {
    final diagnostics = Logger('Diagnostics');
    diagnostics.info('Started: pid $pid, ${Platform.operatingSystem} ${Platform.operatingSystemVersion}');
    if (!Platform.isAndroid) return;
    try {
      final previous = DiagnosticsState.decode(await stateFile.exists() ? await stateFile.readAsString() : null);
      final report = await ProcessExitReasons.read(since: previous.lastExit);
      if (report == null) return;
      final described = describeExitReport(report, previous);
      for (final entry in described.lines) {
        final summary = entry.line.split('\n').first;
        if (entry.failure) {
          // In the error log as well; the trace only in the file.
          diagnostics.warning(summary);
        } else {
          diagnostics.info(summary);
        }
        if (entry.line.length > summary.length) log.add(entry.line.substring(summary.length + 1));
      }
      await stateFile.writeAsString(described.state.encode(), flush: true);
    } catch (e) {
      diagnostics.warning('Could not read why the last run ended: $e');
    }
  }

  /// One record as a line of the diagnostic log.
  static String diagnosticLogLine(LogRecord rec) => castLogLine(rec, instance: instanceLogTag);

  /// Writes the diagnostic log and why earlier runs ended into one text file
  /// to share: on Android in the app's folder on shared storage, which a
  /// computer reads over adb without root; elsewhere in the temp folder.
  /// Null where there is no log (the web).
  Future<File?> exportDiagnostics({String? header}) async {
    final log = diagnosticLog;
    if (log == null) return null;
    final directory = await _sessionLogDirectory() ?? await getTemporaryDirectory();
    final body = await log.read();
    final text = [
      'Chudder diagnostics, exported ${DateTime.now().toIso8601String()}',
      ?header,
      '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      '',
      body.isEmpty ? '(nothing logged yet)' : body,
    ].join('\n');
    final file = File('${directory.path}/chudder-diagnostics.txt');
    // Lines from before the masking reached this file get it here too.
    await file.writeAsString(await compute(logSafeText, text), flush: true);
    return file;
  }

  Future<void> _initializeLogFile() async {
    final directory = await getApplicationCacheDirectory();
    logFilePath = '${directory.path}/crash_logs.json';
    castLogPath = '${(await _sessionLogDirectory() ?? directory).path}/cast_log.txt';
    await _initializeDiagnosticLog(directory);
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) await _noteThisInstance(directory);
  }

  /// Which copy this is: a second one beside the first goes by a device id
  /// of its own (see [instanceSlot]), which a SyncPlay log has to show.
  Future<void> _noteThisInstance(Directory directory) async {
    Logger('SyncPlay').info('App: started, pid $pid, copy ${instanceSlot + 1}, ${Platform.resolvedExecutable}');
  }

  /// On Android the app's own folder on shared storage, which a computer can
  /// read over adb; the cache directory proper is closed to everything but
  /// the app in a release build. Other apps cannot read either.
  Future<Directory?> _sessionLogDirectory() async {
    if (!Platform.isAndroid) return null;
    try {
      return (await getExternalCacheDirectories())?.firstOrNull;
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadLogsFromFile() async {
    if (logFilePath == null) return;

    try {
      final file = File(logFilePath!);
      if (!await file.exists()) return;

      final content = await file.readAsString();
      if (content.isEmpty) return;

      // Off the UI isolate. Fifty entries with their stack traces is a few
      // hundred kilobytes of JSON, decoded during the first frames of every
      // launch; the splash used to wait on it.
      final List<dynamic> jsonData = await compute(_decodeList, content);
      state = jsonData.map((json) => ErrorLogModel.fromJson(json)).toList();
    } catch (e) {
      print('Failed to load crash logs: $e');
    }
  }

  Future<void> _saveLogsToFile() async {
    if (logFilePath == null) return;

    try {
      final file = File(logFilePath!);
      final jsonData = state.map((log) => log.toJson()).toList();
      await file.writeAsString(await compute(jsonEncode, jsonData));
    } catch (e) {
      print('Failed to save crash logs: $e');
    }
  }

  Future<void> clearLogs() async {
    state = [];
    if (!kIsWeb) {
      _debounceTimer?.cancel();
      await _saveLogsToFile();
    }
  }

  /// Appends the buffered cast records and trims the file to its tail when it
  /// outgrows the cap, so it survives weeks of sessions without growing
  /// unbounded but always holds the most recent failures.
  Future<void> _flushCastLog() async {
    _castFlushTimer = null;
    final path = castLogPath;
    if (path == null || _castBuffer.isEmpty) return;
    final lines = '${_castBuffer.join('\n')}\n';
    _castBuffer.clear();
    try {
      final file = File(path);
      await file.writeAsString(lines, mode: FileMode.append, flush: true);
      if (await file.length() > _castLogMaxBytes) {
        final content = await file.readAsString();
        final tail = content.substring(content.length - _castLogKeepBytes);
        // Cut at a line boundary so the file doesn't start mid-record.
        final firstNewline = tail.indexOf('\n');
        await file.writeAsString(firstNewline == -1 ? tail : tail.substring(firstNewline + 1), flush: true);
      }
    } catch (e) {
      if (kDebugMode) print('Failed to write cast log: $e');
    }
  }

  /// Flushes pending records and returns the cast log file for sharing, or
  /// null if nothing has been logged yet.
  Future<File?> castLogFile() async {
    await _flushCastLog();
    final path = castLogPath;
    if (path == null) return null;
    final file = File(path);
    if (!await file.exists()) return null;
    // Lines written by builds from before the masking can still hold tokens
    // and addresses; scrub the file before it leaves the device.
    try {
      final content = await file.readAsString();
      final scrubbed = await compute(logSafeText, content);
      if (scrubbed != content) await file.writeAsString(scrubbed, flush: true);
    } catch (e) {
      if (kDebugMode) print('Failed to scrub cast log: $e');
    }
    return file;
  }

  /// One record as a line of cast_log.txt. [instance] names the copy of the
  /// app that wrote it, where several share the file (see [instanceLogTag]).
  @visibleForTesting
  static String castLogLine(LogRecord rec, {String? instance}) =>
      '${rec.time.toIso8601String()} ${instance != null ? '[$instance] ' : ''}[${rec.level.name}] ${rec.loggerName}: '
      '${rec.message}'
      '${rec.error != null ? ' | ${rec.error}' : ''}'
      '${rec.stackTrace != null ? '\n${rec.stackTrace}' : ''}';

  /// [castLogLine] as cast_log.txt keeps it. Users share the file in bug
  /// reports, and library error text quotes token-bearing URLs and the
  /// server's address, whatever the scheme: the socket's wss:// as much as
  /// https:// (see logSafeText).
  @visibleForTesting
  static String castLogFileLine(LogRecord rec, {String? instance}) =>
      logSafeText(castLogLine(rec, instance: instance));

  void _scheduleSave() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_debounceDuration, () {
      _saveLogsToFile();
    });
  }

  void logPrint(LogRecord rec) {
    if (kDebugMode) {
      print('${rec.level.name}: ${rec.time}: ${rec.message}');
    } else if (rec.loggerName == 'Connectivity') {
      // Low-volume and diagnosis-critical: reachability behavior can only be
      // debugged on a release phone via logcat, and these are the lines that
      // tell the story.
      // ignore: avoid_print
      print('Connectivity: ${rec.message}');
    }
    if (!kIsWeb &&
        rec.level >= Level.INFO &&
        (rec.loggerName.startsWith('Cast') ||
            rec.loggerName == 'SyncPlay' ||
            rec.loggerName == 'WebSocket' ||
            rec.loggerName == 'Connectivity' ||
            rec.loggerName == 'Navigation' ||
            rec.loggerName == 'Home' ||
            rec.loggerName == 'CardPreview' ||
            rec.loggerName == 'Playback')) {
      _castBuffer.add(castLogFileLine(rec, instance: instanceLogTag));
      _castFlushTimer ??= Timer(_debounceDuration, _flushCastLog);
    }
    if (!kIsWeb && DiagnosticLog.wants(rec)) {
      final log = diagnosticLog;
      if (log == null) {
        // Before the folder is known: written once it is.
        if (_earlyDiagnostics.length < 200) _earlyDiagnostics.add(rec);
      } else {
        log.add(diagnosticLogLine(rec), urgent: rec.level >= Level.SEVERE);
      }
    }
    if (rec.level > Level.INFO) {
      state = [ErrorLogModel.fromLogRecord(rec), ...state];
      if (state.length >= maxLength) {
        state = state.sublist(0, maxLength);
      }
      if (!kIsWeb) {
        _scheduleSave();
      }
    }
  }

  /// Image fetches fail routinely and in bursts — a series with no chapter
  /// thumbnails emits one 404 per image, and a single browse can produce
  /// dozens. Persisting them fills the [maxLength] ring buffer and evicts the
  /// records worth keeping, so they are printed in debug but never stored.
  static bool _isImageLoadFailure(FlutterErrorDetails details, String description) {
    if (details.library == 'image resource service') return true;
    return description.contains('CachedNetworkImageProvider') ||
        description.contains('Failed to load network image') ||
        (description.contains('Invalid statusCode') && description.contains('/Images/'));
  }

  /// The same error over and over - every frame of a window being resized,
  /// say - is logged once and then counted (see [ErrorBursts]): each one
  /// logged was the list copied, the diagnostic log written and the file
  /// saved again.
  late final ErrorBursts _errorBursts = ErrorBursts(
    onRepeats: (message, repeats) => logger.warning('Repeated $repeats more times in the last '
        '${_errorBursts.window.inSeconds} s: $message'),
  );

  void logFile(FlutterErrorDetails details) {
    final description = details.exception.toString();
    if (_isImageLoadFailure(details, description)) {
      if (kDebugMode) {
        print('Image load failed: $description');
      }
      return;
    }
    final message = 'Flutter error: $description';
    final signature = ErrorBursts.signatureOf(details.exception, details.stack, description: description);
    if (!_errorBursts.admit(signature, message.split('\n').first)) return;
    logger.severe(message, details.exception, details.stack);
    if (details.stack != null && kDebugMode) {
      print('${details.stack}');
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _errorBursts.dispose();
    diagnosticLog?.dispose();
    super.dispose();
  }
}
