import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// Why an earlier run of the app ended, as Android's ActivityManager kept it
/// (`ApplicationExitInfo`, Android 11 and later).
class ProcessExitRecord {
  const ProcessExitRecord({
    required this.reason,
    required this.status,
    required this.importance,
    required this.timestamp,
    this.description,
    this.pid,
    this.processName,
    this.pssKb,
    this.rssKb,
    this.trace,
  });

  factory ProcessExitRecord.fromMap(Map<Object?, Object?> map) => ProcessExitRecord(
    reason: (map['reason'] as num?)?.toInt() ?? 0,
    status: (map['status'] as num?)?.toInt() ?? 0,
    importance: (map['importance'] as num?)?.toInt() ?? 0,
    timestamp: DateTime.fromMillisecondsSinceEpoch((map['timestamp'] as num?)?.toInt() ?? 0),
    description: map['description'] as String?,
    pid: (map['pid'] as num?)?.toInt(),
    processName: map['processName'] as String?,
    pssKb: (map['pssKb'] as num?)?.toInt(),
    rssKb: (map['rssKb'] as num?)?.toInt(),
    trace: map['trace'] as String?,
  );

  final int reason;
  final int status;
  final int importance;
  final DateTime timestamp;
  final String? description;
  final int? pid;
  final String? processName;
  final int? pssKb;
  final int? rssKb;

  /// For an ANR the first lines of the system's thread dump; for a native
  /// crash the readable strings of the tombstone.
  final String? trace;

  /// `ApplicationExitInfo.REASON_*`.
  static const reasonNames = {
    0: 'UNKNOWN',
    1: 'EXIT_SELF',
    2: 'SIGNALED',
    3: 'LOW_MEMORY',
    4: 'CRASH',
    5: 'CRASH_NATIVE',
    6: 'ANR',
    7: 'INITIALIZATION_FAILURE',
    8: 'PERMISSION_CHANGE',
    9: 'EXCESSIVE_RESOURCE_USAGE',
    10: 'USER_REQUESTED',
    11: 'USER_STOPPED',
    12: 'DEPENDENCY_DIED',
    13: 'OTHER',
    14: 'FREEZER',
    15: 'PACKAGE_STATE_CHANGE',
    16: 'PACKAGE_UPDATED',
  };

  /// `ActivityManager.RunningAppProcessInfo.IMPORTANCE_*`.
  static const importanceNames = {
    100: 'foreground',
    125: 'foreground service',
    150: 'top sleeping',
    200: 'visible',
    230: 'perceptible',
    300: 'service',
    325: 'top sleeping',
    350: 'cant save state',
    400: 'cached',
    1000: 'gone',
  };

  static const _signalNames = {6: 'SIGABRT', 7: 'SIGBUS', 9: 'SIGKILL', 11: 'SIGSEGV', 15: 'SIGTERM'};

  String get reasonName => reasonNames[reason] ?? 'REASON_$reason';

  String get importanceName => importanceNames[importance] ?? 'importance $importance';

  /// A crash, a native crash or an ANR: worth a warning, not just a line.
  bool get isFailure => reason == 4 || reason == 5 || reason == 6;

  String? get _statusLabel {
    if (reason == 2) return 'signal ${_signalNames[status] ?? status}';
    if (reason == 1) return 'exit code $status';
    return status == 0 ? null : 'status $status';
  }

  /// The record as one log line, without the trace.
  String get summary {
    final status = _statusLabel;
    return [
          'Previous run ended: $reasonName${status == null ? '' : ' ($status)'}',
          'at ${timestamp.toIso8601String()}',
          'while $importanceName',
          if (pid != null) 'pid $pid${processName == null ? '' : ' $processName'}',
          if (pssKb != null && pssKb! > 0) 'pss ${pssKb! ~/ 1024} MB',
          if (rssKb != null && rssKb! > 0) 'rss ${rssKb! ~/ 1024} MB',
        ].join(', ') +
        (description == null || description!.isEmpty ? '' : ' - $description');
  }
}

/// What the system reports at a start: the earlier runs that ended since
/// [since] (null below Android 11) and the device's boot count (null where
/// it cannot say).
class ProcessExitReport {
  const ProcessExitReport({required this.exits, this.bootCount, this.uptime});

  factory ProcessExitReport.fromMap(Map<Object?, Object?> map) => ProcessExitReport(
    exits: (map['exits'] as List<Object?>?)?.whereType<Map<Object?, Object?>>().map(ProcessExitRecord.fromMap).toList(),
    bootCount: (map['bootCount'] as num?)?.toInt(),
    uptime: map['uptimeMs'] == null ? null : Duration(milliseconds: (map['uptimeMs'] as num).toInt()),
  );

  final List<ProcessExitRecord>? exits;
  final int? bootCount;
  final Duration? uptime;
}

/// What the previous start already wrote down, kept beside the log so each
/// exit is logged once and a restart of the device shows.
class DiagnosticsState {
  const DiagnosticsState({this.lastExit = 0, this.bootCount});

  factory DiagnosticsState.decode(String? text) {
    if (text == null || text.isEmpty) return const DiagnosticsState();
    try {
      final map = jsonDecode(text) as Map<String, dynamic>;
      return DiagnosticsState(
        lastExit: (map['lastExit'] as num?)?.toInt() ?? 0,
        bootCount: (map['bootCount'] as num?)?.toInt(),
      );
    } catch (_) {
      return const DiagnosticsState();
    }
  }

  /// Milliseconds since the epoch of the newest exit already logged.
  final int lastExit;
  final int? bootCount;

  String encode() => jsonEncode({'lastExit': lastExit, 'bootCount': bootCount});
}

/// The lines a start writes for [report], and the state to keep for the
/// next start. [previous] is what the last start kept.
({List<({String line, bool failure})> lines, DiagnosticsState state}) describeExitReport(
  ProcessExitReport report,
  DiagnosticsState previous,
) {
  final lines = <({String line, bool failure})>[];
  final boot = report.bootCount;
  if (boot != null && previous.bootCount != null && boot != previous.bootCount) {
    lines.add((
      line:
          'The device restarted since the last start (boot ${previous.bootCount} -> $boot, '
          'up ${report.uptime?.inMinutes ?? '?'} min)',
      failure: false,
    ));
  }
  var lastExit = previous.lastExit;
  // Oldest first, as a log reads.
  final exits = [...?report.exits]..sort((a, b) => a.timestamp.compareTo(b.timestamp));
  for (final exit in exits) {
    final millis = exit.timestamp.millisecondsSinceEpoch;
    if (millis <= previous.lastExit) continue;
    final trace = exit.trace;
    lines.add((line: exit.summary + (trace == null || trace.isEmpty ? '' : '\n$trace'), failure: exit.isFailure));
    if (millis > lastExit) lastExit = millis;
  }
  return (lines: lines, state: DiagnosticsState(lastExit: lastExit, bootCount: boot ?? previous.bootCount));
}

/// Asks Android why the earlier runs ended (see ProcessExitReasons.kt).
class ProcessExitReasons {
  static const _channel = MethodChannel('uk.jentejan.chudder/diagnostics');

  /// Null off Android or when the system cannot be asked.
  static Future<ProcessExitReport?> read({required int since}) async {
    if (!Platform.isAndroid) return null;
    try {
      final map = await _channel.invokeMapMethod<Object?, Object?>('exitReasons', since);
      return map == null ? null : ProcessExitReport.fromMap(map);
    } catch (_) {
      return null;
    }
  }
}
