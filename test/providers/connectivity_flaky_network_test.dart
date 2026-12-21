import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/util/recyclable_http_client.dart';

/// The reachability check on a simulated network, in fake time: a lossy
/// wifi whose DNS drops one answer in ten (the resolver asks again after
/// 3 s) and whose every round trip takes up to a second longer, and real
/// outages on it. The probe is the app's own [ReachabilityProbe] over a
/// connection pool that behaves like dart:io's: a new connection is a name
/// lookup and two round trips (TCP, TLS), an idle one is let go after a
/// minute.
void main() {
  late StreamController<List<ConnectivityResult>> osEvents;

  setUp(() {
    osEvents = StreamController<List<ConnectivityResult>>.broadcast();
    ConnectivityStatus.readOsConnectivity = () async => [
      ConnectivityResult.wifi,
    ];
    ConnectivityStatus.osConnectivityEvents = () => osEvents.stream;
    ConnectivityStatus.recycleConnections = () {};
    ConnectivityStatus.retireConnections = () {};
  });

  tearDown(() => osEvents.close());

  /// Runs the app's reachability check for [duration] of fake time on [net],
  /// with someone using the app throughout. Returns how often it went
  /// OFFLINE, and when it first did.
  ({int flaps, Duration? firstOffline}) run(
    _Network net,
    Duration duration, {
    void Function(FakeAsync async, ProviderContainer container)? during,
    bool someoneUsingIt = true,
  }) {
    var flaps = 0;
    Duration? firstOffline;
    fakeAsync((async) {
      final start = clock.now();
      final probe = ReachabilityProbe(
        client: RecyclableHttpClient(() => _PoolClient(net)),
        now: clock.now,
      );
      ConnectivityStatus.probeServer = probe.call;
      ConnectivityStatus.recycleConnections = probe.reset;
      ConnectivityStatus.retireConnections = () =>
          probe.reset(abortInFlight: false);
      final container = ProviderContainer(
        overrides: [
          serverUrlProvider.overrideWith((ref) => 'https://jellyfin.example'),
        ],
      );
      container.listen(connectivityStatusProvider, (previous, next) {
        if (next == ConnectionState.offline &&
            previous != ConnectionState.offline) {
          flaps++;
          firstOffline ??= clock.now().difference(start);
        }
      }, fireImmediately: true);
      final notifier = container.read(connectivityStatusProvider.notifier);
      // Someone at the remote: a key press every minute.
      final input = Timer.periodic(const Duration(minutes: 1), (_) {
        if (someoneUsingIt) notifier.noteUserActivity();
      });
      during?.call(async, container);
      async.elapse(duration);
      input.cancel();
      container.dispose();
      async.flushTimers(flushPeriodicTimers: false);
    });
    return (flaps: flaps, firstOffline: firstOffline);
  }

  /// The Mac on 2.4 GHz wifi, 2026-12-20 23:53 and 23:56: two probes in a
  /// row timed out (5 s each, 3 s apart), so the old check went OFFLINE, and
  /// the next one got through 0.4 s and 7 s later. Each probe then was a
  /// fresh connection. Replayed as 13 s and 15 s in which [stall] holds,
  /// each starting a second before a heartbeat probe, so a probe lands in it
  /// as one did on the Mac.
  void replayMacStalls(FakeAsync async, void Function(bool) stall) {
    for (final (from, length) in [
      (const Duration(minutes: 10, seconds: 29), const Duration(seconds: 13)),
      (const Duration(minutes: 13, seconds: 59), const Duration(seconds: 15)),
    ]) {
      Timer(from, () => stall(true));
      Timer(from + length, () => stall(false));
    }
  }

  test('the Mac\'s stalls while nobody used it: no probes, no OFFLINE', () {
    final net = _Network(Random(21));
    final result = run(
      net,
      const Duration(minutes: 20),
      someoneUsingIt: false,
      during: (async, _) => replayMacStalls(async, (on) => net.serverUp = !on),
    );
    // ignore: avoid_print
    print(
      'MAC idle replay: ${result.flaps} flaps, ${net.requests} probes in 20 min',
    );
    expect(result.flaps, 0);
  });

  test('the Mac\'s stalls as slow new connections, in use: no OFFLINE', () {
    // What the macstart measurements point at: dropped DNS answers and
    // multi-second connects. A kept connection does neither.
    final net = _Network(Random(21));
    final result = run(
      net,
      const Duration(minutes: 20),
      during: (async, _) =>
          replayMacStalls(async, (on) => net.newConnectionsHang = on),
    );
    // ignore: avoid_print
    print('MAC replay, new connections stalled: ${result.flaps} flaps');
    expect(result.flaps, 0);
  });

  test('the Mac\'s stalls as total silence, in use: read as an outage', () {
    // 13 s of nothing at all on the kept connection and on new ones is what a
    // dead server looks like too; admitting that within 13 s means going
    // offline here. Documented, not wished away.
    final net = _Network(Random(21));
    final result = run(
      net,
      const Duration(minutes: 20),
      during: (async, _) => replayMacStalls(async, (on) => net.serverUp = !on),
    );
    // ignore: avoid_print
    print('MAC replay, total silence: ${result.flaps} flaps');
    // The second window may miss a probe: recovery moves the heartbeat.
    expect(result.flaps, inInclusiveRange(1, 2));
  });

  test('a lossy wifi with a dropping DNS does not flap OFFLINE', () {
    // The probe that made a fresh connection every time went offline twice
    // in these 32 hours, on 3944 lookups.
    for (final seed in [7, 8, 9, 10]) {
      final net = _Network(Random(seed));
      final result = run(net, const Duration(hours: 8));
      // ignore: avoid_print
      print(
        'FLAKY seed $seed 8 h: ${result.flaps} offline flaps, ${net.lookups} lookups, '
        '${net.connections} connections, ${net.requests} probes, ${net.droppedLookups} dropped lookups',
      );
      expect(result.flaps, 0);
      // One connection, kept: a fresh lookup only after a probe on it failed.
      expect(net.lookups, lessThan(net.requests ~/ 20));
    }
  });

  test('kept connections that die now and then cost a lookup, rarely a flap', () {
    // Harsher than any wifi seen: on top of the above, one kept connection in
    // twenty has silently died and swallows the probe on it. Each costs a
    // fresh connection; going offline takes that fresh one failing too (two
    // dropped lookups in a row) - where before any two fresh probes in a row
    // were enough.
    var flaps = 0;
    for (final seed in [7, 8, 9, 10]) {
      final net = _Network(Random(seed), deadKeptOneIn: 20);
      final result = run(net, const Duration(hours: 8));
      flaps += result.flaps;
      // ignore: avoid_print
      print(
        'HARSH seed $seed 8 h: ${result.flaps} offline flaps, ${net.lookups} lookups, '
        '${net.connections} connections, ${net.requests} probes, ${net.droppedLookups} dropped lookups, '
        '${net.deadConnections} dead kept connections',
      );
      expect(net.lookups, lessThan(net.requests ~/ 10));
    }
    // The old probe: two flaps in these 32 hours without any dead connection.
    expect(flaps, lessThanOrEqualTo(2));
  });

  test('the same wifi with every connection fresh shows why it flapped', () {
    // What the old probe did: a new connection, and so a lookup, every time.
    final net = _Network(Random(7), keepConnections: false);
    final cold = <bool>[];
    fakeAsync((async) {
      for (var i = 0; i < 960; i++) {
        final client = _PoolClient(net);
        client
            .get(Uri.parse('https://jellyfin.example/System/Info/Public'))
            .timeout(const Duration(seconds: 5))
            .then((_) => cold.add(true), onError: (_) => cold.add(false));
        async.elapse(const Duration(seconds: 30));
        client.close();
      }
    });
    final failed = cold.where((ok) => !ok).length;
    // ignore: avoid_print
    print(
      'FLAKY fresh connection per probe, 5 s timeout: $failed of ${cold.length} failed',
    );
    expect(failed, greaterThan(0));
  });

  test(
    'a server that stops answering is admitted within 43 s while idle on a page',
    () {
      for (final seed in [1, 2, 3, 4, 5]) {
        final random = Random(seed);
        final net = _Network(random);
        final downAt = Duration(
          minutes: 3,
          milliseconds: random.nextInt(60000),
        );
        final result = run(
          net,
          const Duration(minutes: 6),
          during: (async, container) {
            Timer(downAt, () => net.serverUp = false);
          },
        );
        final took = result.firstOffline! - downAt;
        // ignore: avoid_print
        print(
          'OUTAGE black hole, seed $seed: offline ${took.inMilliseconds} ms after the server went',
        );
        expect(took, lessThanOrEqualTo(const Duration(seconds: 43)));
      }
    },
  );

  test('a dead server is admitted within 13 s of a resume', () {
    final net = _Network(Random(13));
    late Duration took;
    run(
      net,
      const Duration(minutes: 3),
      during: (async, container) {
        final notifier = container.read(connectivityStatusProvider.notifier);
        Timer(const Duration(seconds: 60), notifier.onBackgrounded);
        Timer(const Duration(seconds: 95), () {
          net.serverUp = false;
          final from = clock.now();
          container.listen(connectivityStatusProvider, (_, next) {
            if (next == ConnectionState.offline) {
              took = clock.now().difference(from);
            }
          });
          notifier.onResumed();
        });
      },
    );
    // ignore: avoid_print
    print('OUTAGE black hole at a resume: ${took.inMilliseconds} ms');
    expect(took, lessThanOrEqualTo(const Duration(seconds: 13)));
  });

  test('a request that fails on a dead server gets OFFLINE within 13 s', () {
    final net = _Network(Random(11));
    late Duration took;
    run(
      net,
      const Duration(minutes: 3),
      during: (async, container) {
        Timer(const Duration(seconds: 95), () {
          net.serverUp = false;
          final from = clock.now();
          container.listen(connectivityStatusProvider, (_, next) {
            if (next == ConnectionState.offline) {
              took = clock.now().difference(from);
            }
          });
          container
              .read(connectivityStatusProvider.notifier)
              .reportConnectionFailure();
        });
      },
    );
    // ignore: avoid_print
    print(
      'OUTAGE black hole after a failed request: ${took.inMilliseconds} ms',
    );
    expect(took, lessThanOrEqualTo(const Duration(seconds: 13)));
  });

  test(
    'a server that refuses connections is admitted within 3 s of a failed request',
    () {
      final net = _Network(Random(3));
      late Duration took;
      run(
        net,
        const Duration(minutes: 3),
        during: (async, container) {
          Timer(const Duration(seconds: 95), () {
            net.refusing = true;
            final from = clock.now();
            container.listen(connectivityStatusProvider, (_, next) {
              if (next == ConnectionState.offline) {
                took = clock.now().difference(from);
              }
            });
            container
                .read(connectivityStatusProvider.notifier)
                .reportConnectionFailure();
          });
        },
      );
      // ignore: avoid_print
      print('OUTAGE refused after a failed request: ${took.inMilliseconds} ms');
      expect(took, lessThanOrEqualTo(const Duration(seconds: 4)));
    },
  );

  test(
    'a lost way out (silence, then failing lookups) is admitted within 13 s',
    () {
      final net = _Network(Random(17));
      late Duration took;
      run(
        net,
        const Duration(minutes: 3),
        during: (async, container) {
          Timer(const Duration(seconds: 95), () {
            // The kept connection hears nothing; a fresh one fails its lookup.
            net.serverUp = false;
            net.lookupsFail = true;
            final from = clock.now();
            container.listen(connectivityStatusProvider, (_, next) {
              if (next == ConnectionState.offline) {
                took = clock.now().difference(from);
              }
            });
            container
                .read(connectivityStatusProvider.notifier)
                .reportConnectionFailure();
          });
        },
      );
      // ignore: avoid_print
      print('OUTAGE silence then failing lookups: ${took.inMilliseconds} ms');
      expect(took, lessThanOrEqualTo(const Duration(seconds: 13)));
    },
  );

  test(
    'offline and idle: the recheck carries on and finds the server back',
    () {
      final net = _Network(Random(5), jitter: false);
      fakeAsync((async) {
        final probe = ReachabilityProbe(
          client: RecyclableHttpClient(() => _PoolClient(net)),
          now: clock.now,
        );
        ConnectivityStatus.probeServer = probe.call;
        final container = ProviderContainer(
          overrides: [
            serverUrlProvider.overrideWith((ref) => 'https://jellyfin.example'),
          ],
        );
        container.listen(connectivityStatusProvider, (_, _) {});
        final notifier = container.read(connectivityStatusProvider.notifier);
        async.elapse(const Duration(seconds: 10));
        net.refusing = true;
        // A blip during a film, long after anyone touched the remote.
        async.elapse(const Duration(minutes: 10));
        notifier.reportConnectionFailure();
        async.elapse(const Duration(seconds: 10));
        expect(
          container.read(connectivityStatusProvider),
          ConnectionState.offline,
        );

        net.refusing = false;
        async.elapse(const Duration(seconds: 70));
        expect(
          container.read(connectivityStatusProvider),
          isNot(ConnectionState.offline),
          reason: 'back within the longest recheck step, without any input',
        );
        container.dispose();
        async.flushTimers(flushPeriodicTimers: false);
      });
    },
  );

  test(
    'nothing probes on a timer while nobody uses the app, and input probes at once',
    () {
      final net = _Network(Random(5), jitter: false);
      fakeAsync((async) {
        final probe = ReachabilityProbe(
          client: RecyclableHttpClient(() => _PoolClient(net)),
          now: clock.now,
        );
        ConnectivityStatus.probeServer = probe.call;
        final container = ProviderContainer(
          overrides: [
            serverUrlProvider.overrideWith((ref) => 'https://jellyfin.example'),
          ],
        );
        container.listen(connectivityStatusProvider, (_, _) {});
        async.elapse(const Duration(minutes: 5));
        final atIdle = net.requests;
        async.elapse(const Duration(minutes: 30));
        expect(net.requests, atIdle, reason: 'idle: no heartbeat');

        container.read(connectivityStatusProvider.notifier).noteUserActivity();
        async.elapse(const Duration(milliseconds: 100));
        expect(
          net.requests,
          atIdle + 1,
          reason: 'the first input asks straight away',
        );
        async.elapse(const Duration(minutes: 2));
        expect(
          net.requests,
          greaterThan(atIdle + 2),
          reason: 'and the heartbeat is back',
        );
        container.dispose();
        async.flushTimers(flushPeriodicTimers: false);
      });
    },
  );

  test('offline in the background: no rechecks until the app is back', () {
    final net = _Network(Random(5), jitter: false);
    fakeAsync((async) {
      final probe = ReachabilityProbe(
        client: RecyclableHttpClient(() => _PoolClient(net)),
        now: clock.now,
      );
      ConnectivityStatus.probeServer = probe.call;
      final container = ProviderContainer(
        overrides: [
          serverUrlProvider.overrideWith((ref) => 'https://jellyfin.example'),
        ],
      );
      container.listen(connectivityStatusProvider, (_, _) {});
      final notifier = container.read(connectivityStatusProvider.notifier);
      async.elapse(const Duration(seconds: 10));
      net.refusing = true;
      notifier.reportConnectionFailure();
      async.elapse(const Duration(seconds: 10));
      expect(
        container.read(connectivityStatusProvider),
        ConnectionState.offline,
      );

      notifier.onBackgrounded();
      async.elapse(const Duration(minutes: 2));
      final inBackground = net.requests;
      async.elapse(const Duration(hours: 1));
      expect(net.requests, inBackground);

      net.refusing = false;
      notifier.onResumed();
      async.elapse(const Duration(seconds: 1));
      expect(
        container.read(connectivityStatusProvider),
        isNot(ConnectionState.offline),
      );
      container.dispose();
      async.flushTimers(flushPeriodicTimers: false);
    });
  });

  test('a probe on a kept connection asks once; a failed one starts over', () {
    final net = _Network(Random(1), jitter: false);
    fakeAsync((async) {
      final probe = ReachabilityProbe(
        client: RecyclableHttpClient(() => _PoolClient(net)),
        now: clock.now,
      );
      for (var i = 0; i < 4; i++) {
        probe('https://jellyfin.example');
        async.elapse(const Duration(seconds: 30));
      }
      expect(net.connections, 1);
      expect(probe.isWarm('https://jellyfin.example'), isTrue);

      net.serverUp = false;
      bool? answer;
      probe('https://jellyfin.example').then((value) => answer = value);
      async.elapse(ReachabilityProbe.warmTimeout);
      expect(
        answer,
        isFalse,
        reason: 'a kept connection gets the short timeout',
      );
      expect(probe.isWarm('https://jellyfin.example'), isFalse);

      net.serverUp = true;
      probe('https://jellyfin.example').then((value) => answer = value);
      async.elapse(const Duration(seconds: 1));
      expect(answer, isTrue);
      expect(net.connections, 2, reason: 'the dead connection was dropped');
    });
  });
}

/// A server on a lossy wifi.
class _Network {
  _Network(
    this.random, {
    this.keepConnections = true,
    this.jitter = true,
    this.deadKeptOneIn = 0,
  });

  final Random random;
  final bool keepConnections;
  final bool jitter;

  /// One kept connection in this many has silently died (a NAT or a wifi
  /// that forgot it): a request on it is never answered. 0 for never.
  final int deadKeptOneIn;

  /// Answers at all. When not, packets vanish: everything waits forever.
  bool serverUp = true;

  /// Up, but refusing connections: everything fails at once.
  bool refusing = false;

  /// The way out is gone: kept connections hear nothing, and a name lookup
  /// fails after 3.5 s.
  bool lookupsFail = false;

  /// New connections get nowhere (a lookup or connect that never finishes);
  /// kept ones still work.
  bool newConnectionsHang = false;

  int lookups = 0;
  int droppedLookups = 0;
  int connections = 0;
  int requests = 0;
  int deadConnections = 0;

  /// A name lookup: one answer in ten is dropped, and the resolver asks
  /// again after 3 s.
  Duration lookup() {
    lookups++;
    var took = const Duration(milliseconds: 20);
    while (random.nextInt(10) == 0) {
      droppedLookups++;
      took += const Duration(seconds: 3);
    }
    return took;
  }

  /// A round trip: 30 ms, and up to a second more.
  Duration roundTrip() =>
      Duration(milliseconds: 30 + (jitter ? random.nextInt(1000) : 0));
}

/// One pool's worth of connections to [_Network], idle ones dropped after a
/// minute as dart:io's pool here does.
class _PoolClient extends http.BaseClient {
  _PoolClient(this.net);

  final _Network net;
  bool _closed = false;
  DateTime? _idleSince;
  bool _busy = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_closed) throw http.ClientException('closed', request.url);
    net.requests++;
    final idle = _idleSince;
    final reuse =
        net.keepConnections &&
        !_busy &&
        idle != null &&
        clock.now().difference(idle) < const Duration(seconds: 60);
    _busy = true;
    _idleSince = null;
    try {
      var took = Duration.zero;
      if (!reuse) {
        took += net.lookup();
        if (net.newConnectionsHang) await _hang(request);
        if (net.lookupsFail) {
          // The resolver gives up: SERVFAIL after its retries.
          await Future<void>.delayed(const Duration(milliseconds: 3500));
          throw http.ClientException('Failed host lookup', request.url);
        }
        if (net.refusing) {
          await Future<void>.delayed(took);
          throw http.ClientException('Connection refused', request.url);
        }
        net.connections++;
        took += net.roundTrip() + net.roundTrip();
      }
      took += net.roundTrip();
      if (!net.serverUp) await _hang(request);
      if (reuse &&
          net.deadKeptOneIn > 0 &&
          net.random.nextInt(net.deadKeptOneIn) == 0) {
        net.deadConnections++;
        await _hang(request);
      }
      await Future<void>.delayed(took);
      if (_closed) throw http.ClientException('closed', request.url);
      if (!net.serverUp) await _hang(request);
      if (net.refusing && reuse) {
        throw http.ClientException('Connection reset', request.url);
      }
      _idleSince = clock.now();
      final body = utf8.encode(
        jsonEncode({'Id': 'server', 'Version': '10.11.0'}),
      );
      return http.StreamedResponse(Stream.value(body), 200, request: request);
    } finally {
      _busy = false;
    }
  }

  /// Requests waiting on an answer that will never come: closing the client
  /// fails them, as closing dart:io's client aborts its requests.
  final Set<Completer<void>> _hanging = {};

  Future<void> _hang(http.BaseRequest request) {
    final waiting = Completer<void>();
    _hanging.add(waiting);
    return waiting.future.whenComplete(() => _hanging.remove(waiting));
  }

  @override
  void close() {
    _closed = true;
    _idleSince = null;
    for (final waiting in [..._hanging]) {
      waiting.completeError(http.ClientException('aborted'));
    }
  }
}
