// Every log file masks the server's address the same way, whatever the
// URL's scheme.
//
// cast_log.txt and crash_logs.json only masked secrets: a line that quoted
// the server's socket (wss://host/socket) kept the host in clear, while the
// lines that named an https address had masked it themselves.

import 'package:flutter_test/flutter_test.dart';

import 'package:logging/logging.dart';

import 'package:chudder/models/error_log_model.dart';
import 'package:chudder/providers/crash_log_provider.dart';
import 'package:chudder/util/redact_secrets.dart';

const _host = 'media.private-example.net';
const _token = '0123456789abcdef0123456789abcdef';

void main() {
  group('logSafeUrl', () {
    for (final scheme in ['ws', 'wss', 'http', 'https']) {
      test('masks a $scheme host and keeps scheme and port', () {
        final safe = logSafeUrl('$scheme://$_host:8920/socket', reveal: false);
        expect(safe, isNot(contains(_host)));
        expect(safe, matches(RegExp('^$scheme://server-[0-9a-f]{4}:8920\$')));
      });
    }

    test('masks a host the same way under every scheme', () {
      final masks = {
        for (final scheme in ['ws', 'wss', 'http', 'https'])
          RegExp(
            r'server-[0-9a-f]{4}',
          ).firstMatch(logSafeUrl('$scheme://$_host/', reveal: false))![0],
      };
      expect(masks, hasLength(1));
    });
  });

  group('logSafeText', () {
    for (final scheme in ['ws', 'wss', 'http', 'https']) {
      test('masks a $scheme host inside a line and keeps the path', () {
        final safe = logSafeText(
          'WebSocket: Connecting to $scheme://$_host/jf/socket now',
        );
        expect(safe, isNot(contains(_host)));
        expect(safe, contains('$scheme://server-'));
        expect(safe, contains('/jf/socket now'));
      });
    }

    test('masks the api key and token in a socket query string', () {
      final safe = logSafeText(
        'WebSocket connection failed: WebSocketException: Connection to '
        "'wss://$_host:443/socket?api_key=$_token&ApiKey=$_token&deviceId=d1#' was not upgraded "
        'and ws://$_host/socket?X-Emby-Token=$_token&token=$_token',
      );
      expect(safe, isNot(contains(_token)));
      expect(safe, isNot(contains(_host)));
      expect(safe, contains('api_key=***'));
      expect(safe, contains('ApiKey=***'));
      expect(safe, contains('deviceId=d1'));
    });
  });

  group('the log files', () {
    const message =
        'WebSocket: Connecting to wss://$_host/socket?api_key=$_token';

    test('cast_log.txt masks a socket URL', () {
      final line = CrashLogNotifier.castLogFileLine(
        LogRecord(Level.INFO, message, 'WebSocket'),
      );
      expect(line, isNot(contains(_host)));
      expect(line, isNot(contains(_token)));
      expect(line, contains('wss://server-'));
    });

    test('cast_log.txt masks a socket URL in an error', () {
      final line = CrashLogNotifier.castLogFileLine(
        LogRecord(
          Level.WARNING,
          'WebSocket connection failed',
          'WebSocket',
          Exception('ws://$_host:8096/socket'),
        ),
      );
      expect(line, isNot(contains(_host)));
    });

    test(
      'crash_logs.json masks a socket URL, also in records saved before',
      () {
        final record = ErrorLogModel.fromLogRecord(
          LogRecord(Level.WARNING, message, 'WebSocket'),
        );
        expect(record.message, isNot(contains(_host)));
        expect(record.message, isNot(contains(_token)));
        expect(record.toJson()['message'], isNot(contains(_host)));

        final saved = ErrorLogModel.fromJson({
          'time': DateTime(2026).toIso8601String(),
          'level': 'warning',
          'message': message,
        });
        expect(saved.message, isNot(contains(_host)));
        expect(saved.message, isNot(contains(_token)));
      },
    );
  });
}
