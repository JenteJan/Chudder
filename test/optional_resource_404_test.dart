// A resource an item may not have answers 404 when it has none, and that is
// not an error.
//
// Every music track start asked for its lyrics, and a track without any got
// a 404 that the API client logged as a severe "404 NOT FOUND" into the crash
// log. Lyrics, trickplay, segments, intros and theme media are optional: a
// 404 there means "none", and only a 404 anywhere else is worth recording.

import 'package:flutter_test/flutter_test.dart';

import 'package:chopper/chopper.dart' hide Level;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';

import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/util/optional_resource.dart';

final _interceptor = Provider((ref) => JellyResponse(ref));

Future<List<LogRecord>> _severeLogsFor(String path, {int status = 404}) async {
  final container = ProviderContainer();
  addTearDown(container.dispose);
  final chopper = ChopperClient(
    baseUrl: Uri.parse('https://server.example'),
    client: MockClient((request) async => http.Response('', status)),
    interceptors: [container.read(_interceptor)],
  );
  final records = <LogRecord>[];
  final previous = Logger.root.level;
  Logger.root.level = Level.ALL;
  final subscription = Logger.root.onRecord.listen(records.add);
  try {
    await chopper.send<dynamic, dynamic>(
      Request('GET', Uri.parse(path), Uri.parse('https://server.example')),
    );
  } finally {
    await subscription.cancel();
    Logger.root.level = previous;
  }
  return records.where((r) => r.level >= Level.WARNING).toList();
}

void main() {
  test('a track without lyrics logs no error', () async {
    expect(await _severeLogsFor('/Audio/abc/Lyrics'), isEmpty);
  });

  test(
    'missing trickplay, segments, intros and theme media log no error',
    () async {
      for (final path in [
        '/Videos/abc/Trickplay/320/tiles.m3u8',
        '/MediaSegments/abc',
        '/Items/abc/Intros',
        '/Items/abc/ThemeSongs',
        '/Items/abc/ThemeMedia',
      ]) {
        expect(await _severeLogsFor(path), isEmpty, reason: path);
      }
    },
  );

  test('a 404 on any other request is still logged', () async {
    final records = await _severeLogsFor('/Items/abc');
    expect(records.map((r) => r.message), contains('404 NOT FOUND'));
  });

  test('the optional resources are told apart from their items', () {
    expect(
      isOptionalResource(
        Uri.parse('https://server.example/jf/Audio/abc/Lyrics'),
      ),
      isTrue,
    );
    expect(
      isOptionalResource(Uri.parse('https://server.example/audio/abc/lyrics')),
      isTrue,
    );
    expect(
      isOptionalResource(Uri.parse('https://server.example/Audio/abc/stream')),
      isFalse,
    );
    expect(
      isOptionalResource(Uri.parse('https://server.example/Items/abc')),
      isFalse,
    );
    expect(
      isOptionalResource(Uri.parse('https://server.example/Items/Lyrics')),
      isFalse,
    );
    expect(
      isAbsentOptionalResource(
        500,
        Uri.parse('https://server.example/Audio/abc/Lyrics'),
      ),
      isFalse,
    );
  });
}
