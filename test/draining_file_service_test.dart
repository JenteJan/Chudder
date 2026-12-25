import 'dart:async';
import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/draining_file_service.dart';

/// A picture the server does not have used to cost a connection for the rest
/// of the session: the cache manager throws on a 404 without reading its
/// body, and dart:io keeps a connection whose body is unread. A soak of 70
/// minutes ended with 122 of them, every one a 404 for the user's picture.
void main() {
  late HttpServer server;
  final ports = <int>{};

  setUp(() async {
    ports.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      ports.add(request.connectionInfo!.remotePort);
      final missing = request.uri.path.contains('missing');
      request.response
        ..statusCode = missing ? HttpStatus.notFound : HttpStatus.ok
        ..write(missing ? 'Not found' : 'picture');
      request.response.close();
    });
  });

  tearDown(() => server.close(force: true));

  /// What the cache manager does: a 404's body is never read.
  Future<void> fetchMissing(FileService service, int times) async {
    for (var i = 0; i < times; i++) {
      final response = await service.get(
        'http://127.0.0.1:${server.port}/Users/u/Images/Primary/missing$i',
      );
      expect(response.statusCode, HttpStatus.notFound);
      // Let a drain, if any, finish before the next request.
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  test('without draining every unread 404 keeps its connection', () async {
    await fetchMissing(HttpFileService(), 4);
    expect(ports, hasLength(4));
  });

  test('a 404 the cache will not read gives its connection back', () async {
    await fetchMissing(DrainingFileService(), 4);
    expect(ports, hasLength(1));
  });

  test(
    'a picture that is there is still read by the cache, not drained',
    () async {
      final response = await DrainingFileService().get(
        'http://127.0.0.1:${server.port}/Items/i/Images/Primary',
      );
      expect(response.statusCode, HttpStatus.ok);
      expect(
        String.fromCharCodes(
          await response.content.expand((chunk) => chunk).toList(),
        ),
        'picture',
      );
    },
  );

  group('a picture that never comes', () {
    late HttpServer silent;
    final answers = <HttpResponse>[];

    setUp(() async {
      answers.clear();
      silent = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      silent.listen((request) {
        answers.add(request.response);
        if (request.uri.path.contains('half')) {
          request.response
            ..bufferOutput = false
            ..contentLength = 100
            ..write('half');
        } else if (request.uri.path.contains('slow')) {
          unawaited(() async {
            request.response.bufferOutput = false;
            for (var i = 0; i < 6; i++) {
              request.response.write('$i');
              await Future<void>.delayed(const Duration(milliseconds: 100));
            }
            await request.response.close();
          }());
        }
      });
    });

    tearDown(() => silent.close(force: true));

    DrainingFileService service() => DrainingFileService(
      HttpFileService(),
      const Duration(milliseconds: 300),
      const Duration(milliseconds: 300),
    );

    test('is given up on when the server does not answer', () async {
      await expectLater(
        service().get('http://127.0.0.1:${silent.port}/never'),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('is given up on when it stops halfway', () async {
      final response = await service().get('http://127.0.0.1:${silent.port}/half');
      await expectLater(response.content.drain<void>(), throwsA(isA<TimeoutException>()));
    });

    test('is waited for as long as it keeps coming', () async {
      final response = await service().get('http://127.0.0.1:${silent.port}/slow');
      final bytes = await response.content.expand((chunk) => chunk).toList();
      expect(String.fromCharCodes(bytes), '012345');
    });
  });
}
