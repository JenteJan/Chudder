import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/util/draining_file_service.dart';
import 'package:chudder/util/recyclable_http_client.dart';

/// How many connections - and so name lookups, one per connection to a host
/// name - the app's server traffic opens, counted at dart:io's connection
/// factory against a local server.
///
/// Only the long-standing entry points are used (the probe, the image
/// downloader, the API client), so the same file measures an older tree.
void main() {
  late HttpServer server;
  late String base;
  late _CountingOverrides overrides;

  setUpAll(() async {
    overrides = _CountingOverrides();
    HttpOverrides.global = overrides;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (request.uri.path == '/System/Info/Public') {
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({'Id': 'server', 'Version': '10.11.0'}),
        );
      } else {
        // A poster or a page of items: a moment of work, then some bytes.
        await Future<void>.delayed(const Duration(milliseconds: 15));
        request.response.add(List.filled(2048, 7));
      }
      await request.response.close();
    });
    // A name, as a real server has: every new connection to it is a lookup.
    base = 'http://localhost:${server.port}';
  });

  tearDownAll(() async {
    await server.close(force: true);
    HttpOverrides.global = null;
  });

  setUp(() => overrides.connections = 0);

  test('reachability probes reuse one connection', () async {
    for (var i = 0; i < 4; i++) {
      expect(await probeJellyfinReachable(base), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    // ignore: avoid_print
    print('COUNT probes x4: ${overrides.connections} connections');
    expect(overrides.connections, 1);
  });

  test(
    'a page of requests and a poster burst share the API connections',
    () async {
      // The page: its requests at once.
      await Future.wait([
        for (var i = 0; i < 8; i++)
          recyclableHttpClient.get(Uri.parse('$base/Items/$i')),
      ]);
      final afterPage = overrides.connections;

      // Its posters, through the two image caches a page touches, ten at a
      // time each as the cache manager fetches them.
      final caches = [DrainingFileService(), DrainingFileService()];
      Future<void> burst(int count) async {
        var next = 0;
        Future<void> worker(DrainingFileService cache) async {
          while (next < count) {
            final index = next++;
            final response = await cache.get(
              '$base/Items/$index/Images/Primary',
            );
            await response.content.drain<void>();
          }
        }

        await Future.wait([
          for (final cache in caches)
            for (var i = 0; i < 5; i++) worker(cache),
        ]);
      }

      await burst(40);
      final afterBurst = overrides.connections;
      await burst(40);
      final afterSecondBurst = overrides.connections;
      // ignore: avoid_print
      print(
        'COUNT page: $afterPage, first poster burst: ${afterBurst - afterPage}, '
        'second burst: ${afterSecondBurst - afterBurst}',
      );

      // Twenty seconds spent looking at the page, then the next row's posters.
      await Future<void>.delayed(const Duration(seconds: 20));
      await burst(40);
      final afterPause = overrides.connections - afterSecondBurst;
      // ignore: avoid_print
      print('COUNT burst after 20 s: $afterPause');

      // Ten fetches at a time on the page's eight connections: two or three
      // more at most, where each cache used to open ten of its own.
      expect(
        afterBurst - afterPage,
        lessThanOrEqualTo(4),
        reason: 'the posters ride on the page\'s connections',
      );
      expect(afterSecondBurst - afterBurst, 0);
      expect(
        afterPause,
        0,
        reason: 'the pool keeps its connections for a minute',
      );
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
}

class _CountingOverrides extends HttpOverrides {
  int connections = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.connectionFactory = (uri, proxyHost, proxyPort) {
      connections++;
      return Socket.startConnect(InternetAddress.loopbackIPv4, uri.port);
    };
    return client;
  }
}
