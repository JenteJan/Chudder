// How often the clock is measured: quickly while playing with others, slowly
// while nobody is, and back to quick the moment the group plays.
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/jellyfin/jellyfin_json_converter.dart';
import 'package:chudder/providers/syncplay/time_sync_service.dart';

void main() {
  late List<DateTime> asked;

  JellyfinOpenApi api() => JellyfinOpenApi.create(
    baseUrl: Uri.parse('http://server'),
    httpClient: MockClient((request) async {
      asked.add(clock.now());
      final now = clock.now().toUtc().toIso8601String();
      return http.Response(
        jsonEncode({'RequestReceptionTime': now, 'ResponseTransmissionTime': now}),
        200,
        headers: {'content-type': 'application/json'},
      );
    }),
    converter: const FladderJsonConverter(),
  );

  setUp(() => asked = []);

  int measuredIn(FakeAsync async, Duration span) {
    final before = asked.length;
    async.elapse(span);
    return asked.length - before;
  }

  test('playing with others: every 20 s', () {
    FakeAsync().run((async) {
      final sync = TimeSyncService(api())..needsFastSync = () => true;
      sync.start();
      async.elapse(const Duration(seconds: 5)); // the first quick ones
      expect(measuredIn(async, const Duration(minutes: 3)), 9);
      sync.dispose();
    });
  });

  test('paused, idle or alone: every 90 s', () {
    FakeAsync().run((async) {
      final sync = TimeSyncService(api())..needsFastSync = () => false;
      sync.start();
      async.elapse(const Duration(seconds: 5));
      expect(measuredIn(async, const Duration(minutes: 3)), 2);
      sync.dispose();
    });
  });

  test('the group starts playing: the next measurement comes at the fast pace, not 90 s later', () {
    FakeAsync().run((async) {
      var fast = false;
      final sync = TimeSyncService(api())..needsFastSync = () => fast;
      sync.start();
      async.elapse(const Duration(seconds: 5));
      final last = asked.last;
      async.elapse(const Duration(seconds: 10));
      fast = true;
      sync.hurry();
      async.elapse(const Duration(seconds: 11));
      expect(asked.last.difference(last), lessThanOrEqualTo(const Duration(seconds: 21)));
      expect(asked.last, isNot(last));
      // And on from there at the fast pace.
      expect(measuredIn(async, const Duration(minutes: 1)), 3);
      sync.dispose();
    });
  });
}
