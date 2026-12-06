import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/util/redact_secrets.dart';

/// A release build wrote "Connectivity: Probe `https://<host>` -> reachable" to
/// logcat and cast_log.txt at every heartbeat, all night, with the server's
/// address in it. A probe is now written when its outcome changes, and a
/// release names the server by a fingerprint.
void main() {
  late bool serverAnswers;
  late StreamController<List<ConnectivityResult>> osEvents;
  late List<String> lines;
  late StreamSubscription<LogRecord> logs;

  setUp(() {
    serverAnswers = true;
    osEvents = StreamController<List<ConnectivityResult>>.broadcast();
    ConnectivityStatus.readOsConnectivity = () async => [ConnectivityResult.wifi];
    ConnectivityStatus.osConnectivityEvents = () => osEvents.stream;
    ConnectivityStatus.probeServer = (_) async => serverAnswers;
    ConnectivityStatus.recycleConnections = () {};
    ConnectivityStatus.retireConnections = () {};
    lines = [];
    logs = Logger.root.onRecord
        .where((record) => record.loggerName == 'Connectivity' && record.message.startsWith('Probe '))
        .listen((record) => lines.add(record.message));
  });

  tearDown(() async {
    await logs.cancel();
    await osEvents.close();
  });

  testWidgets('the heartbeat writes a probe line only when the outcome changes', (tester) async {
    final container = ProviderContainer(
      overrides: [serverUrlProvider.overrideWith((ref) => 'https://jellyfin.example')],
    );
    container.listen(connectivityStatusProvider, (_, _) {});

    final notifier = container.read(connectivityStatusProvider.notifier);
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    // A night of heartbeats against a server that keeps answering (the
    // heartbeat's own clock is the wall clock, so the probes are asked for
    // here as it asks for them).
    await notifier.checkConnectivity();
    expect(lines.last, contains('-> reachable'));
    lines.clear();
    for (var i = 0; i < 10; i++) {
      await notifier.checkConnectivity();
    }
    expect(lines, isEmpty);

    // The server goes away: the strike is news, and so is the way back.
    serverAnswers = false;
    await notifier.checkConnectivity();
    expect(lines.last, contains('UNREACHABLE'));
    serverAnswers = true;
    await notifier.checkConnectivity();
    expect(lines.last, contains('-> reachable'));
    expect(lines, hasLength(2));

    container.dispose();
    await tester.pump(const Duration(seconds: 1));
  });

  group('logSafeUrl', () {
    test('a debug build keeps the address', () {
      expect(logSafeUrl('https://jellyfin.example:8920', reveal: true), 'https://jellyfin.example:8920');
    });

    test('a release masks the host and keeps scheme and port', () {
      final masked = logSafeUrl('https://jellyfin.example:8920/base', reveal: false);
      expect(masked, isNot(contains('jellyfin.example')));
      expect(masked, startsWith('https://server-'));
      expect(masked, endsWith(':8920'));
      expect(logSafeUrl('http://192.168.1.20', reveal: false), isNot(contains('192.168')));
    });

    test('the same host gets the same mask, another host another', () {
      final a = logSafeUrl('https://jellyfin.example', reveal: false);
      expect(logSafeUrl('https://JELLYFIN.example', reveal: false), a);
      expect(logSafeUrl('https://media.example', reveal: false), isNot(a));
    });

    test('something that is no URL names no server', () {
      expect(logSafeUrl('not a url', reveal: false), '<server>');
    });
  });
}
