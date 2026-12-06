import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:chudder/util/diagnostic_log.dart';
import 'package:chudder/util/process_exit_reasons.dart';
import 'package:chudder/util/redact_secrets.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('diagnostic_log_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  group('RotatingLogFile', () {
    test('keeps two files of at most the cap, the newest lines last', () async {
      final log = RotatingLogFile('${dir.path}/d.log', maxBytes: 100);
      for (var i = 0; i < 30; i++) {
        await log.append('line ${i.toString().padLeft(2, '0')} ........\n'); // 20 bytes
      }
      final current = File(log.path);
      final previous = File(log.previousPath);
      expect(current.lengthSync(), lessThanOrEqualTo(100));
      expect(previous.lengthSync(), lessThanOrEqualTo(100));
      expect(dir.listSync(), hasLength(2));
      final all = await log.readAll();
      expect(all, endsWith('line 29 ........\n'));
      expect(all, isNot(contains('line 00')));
      // Oldest first, no gaps between the two files.
      final numbers = RegExp(r'line (\d+)').allMatches(all).map((m) => int.parse(m[1]!)).toList();
      expect(numbers, List.generate(numbers.length, (i) => numbers.first + i));
    });

    test('writes asked for together land in order', () async {
      final log = RotatingLogFile('${dir.path}/d.log', maxBytes: 1 << 20);
      await Future.wait([for (var i = 0; i < 50; i++) log.append('$i\n')]);
      expect(await log.readAll(), [for (var i = 0; i < 50; i++) '$i\n'].join());
    });
  });

  group('DiagnosticLog', () {
    test('masks hosts and tokens before they reach the file', () async {
      final log = DiagnosticLog(RotatingLogFile('${dir.path}/d.log'));
      log.add('open https://media.example.com:8096/Videos/abc/stream?api_key=secret123&Static=true');
      log.add("SocketException: Failed host lookup: 'media.example.com' (OS Error, errno = 7)");
      log.add('cast to 192.168.1.40 failed');
      final text = await log.read();
      expect(text, isNot(contains('media.example.com')));
      expect(text, isNot(contains('secret123')));
      expect(text, isNot(contains('192.168.1.40')));
      expect(text, contains('/Videos/abc/stream'));
      expect(text, contains('https://server-'));
    });

    test('takes warnings from anyone and INFO only from the playback loggers', () {
      expect(DiagnosticLog.wants(LogRecord(Level.SEVERE, 'x', '')), isTrue);
      expect(DiagnosticLog.wants(LogRecord(Level.WARNING, 'x', 'Cast')), isTrue);
      expect(DiagnosticLog.wants(LogRecord(Level.INFO, 'x', 'Playback')), isTrue);
      expect(DiagnosticLog.wants(LogRecord(Level.INFO, 'x', 'Navigation')), isFalse);
      expect(DiagnosticLog.wants(LogRecord(Level.FINE, 'x', 'Playback')), isFalse);
    });
  });

  group('logSafeText', () {
    test('keeps ordinary text and stack frames as they are', () {
      const text = 'Flutter error: Null check\n#0 main (package:chudder/main.dart:12:3)\nversion 3.47.9';
      expect(logSafeText(text), text);
    });

    test('masks the same host the same way each time', () {
      final a = logSafeText('http://10.0.0.2:8096/a');
      final b = logSafeText('address = 10.0.0.2, port = 8096');
      final mask = RegExp(r'server-[0-9a-f]{4}').firstMatch(a)![0]!;
      expect(a, 'http://$mask:8096/a');
      expect(b, contains(mask));
    });
  });

  group('process exit reasons', () {
    final anr = {
      'reason': 6,
      'status': 0,
      'importance': 100,
      'timestamp': 2000,
      'description': 'user request after error: Input dispatching timed out',
      'pid': 4242,
      'processName': 'uk.jentejan.chudder',
      'pssKb': 300 * 1024,
      'rssKb': 400 * 1024,
      'trace': '----- pid 4242 -----\n"main" prio=5',
    };
    final kill = {'reason': 2, 'status': 9, 'importance': 400, 'timestamp': 1000};

    test('a record reads as one line with its names', () {
      final record = ProcessExitRecord.fromMap(anr);
      expect(record.reasonName, 'ANR');
      expect(record.isFailure, isTrue);
      expect(record.summary, contains('Previous run ended: ANR'));
      expect(record.summary, contains('while foreground'));
      expect(record.summary, contains('pid 4242 uk.jentejan.chudder'));
      expect(record.summary, contains('pss 300 MB'));
      expect(record.summary, endsWith('- user request after error: Input dispatching timed out'));
      expect(ProcessExitRecord.fromMap(kill).summary, startsWith('Previous run ended: SIGNALED (signal SIGKILL)'));
      expect(ProcessExitRecord.fromMap({'reason': 99}).reasonName, 'REASON_99');
    });

    test('each exit is described once, oldest first, with its trace', () {
      final report = ProcessExitReport.fromMap({
        'bootCount': 12,
        'uptimeMs': 120000,
        'exits': [anr, kill],
      });
      final first = describeExitReport(report, const DiagnosticsState());
      expect(first.lines.map((e) => e.line.split('\n').first), [
        startsWith('Previous run ended: SIGNALED'),
        startsWith('Previous run ended: ANR'),
      ]);
      expect(first.lines.last.failure, isTrue);
      expect(first.lines.last.line, contains('"main" prio=5'));
      expect(first.state.lastExit, 2000);

      final again = describeExitReport(report, DiagnosticsState.decode(first.state.encode()));
      expect(again.lines, isEmpty);
    });

    test('a changed boot count says the device restarted', () {
      final report = ProcessExitReport.fromMap({'bootCount': 13, 'uptimeMs': 300000, 'exits': null});
      final described = describeExitReport(report, const DiagnosticsState(bootCount: 12));
      expect(
        described.lines.single.line,
        contains('The device restarted since the last start (boot 12 -> 13, up 5 min)'),
      );
      expect(described.state.bootCount, 13);
      expect(describeExitReport(report, described.state).lines, isEmpty);
    });

    test('a broken state file starts over', () {
      expect(DiagnosticsState.decode('{not json').lastExit, 0);
      expect(DiagnosticsState.decode(null).bootCount, isNull);
    });
  });
}
