// A book's archive is written to its file as it comes in, and what goes wrong
// on the way leaves no half archive behind.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:chopper/chopper.dart';
import 'package:extended_image/extended_image.dart' show imageCaches;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:chudder/jellyfin/jellyfin_json_converter.dart';
import 'package:chudder/providers/book_viewer_provider.dart';
import 'package:chudder/providers/settings/book_viewer_settings_provider.dart';
import 'package:chudder/screens/book_viewer/book_viewer_controls.dart';
import 'package:chudder/screens/book_viewer/book_viewer_reader.dart';

void main() {
  late Directory directory;
  late File file;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('book_download_test');
    file = File('${directory.path}/archive.book');
  });
  tearDown(() => directory.deleteSync(recursive: true));

  final open = Completer<void>().future;

  Response<Stream<List<int>>> answer(Stream<List<int>> body, {int status = 200}) {
    final ok = status == 200;
    return Response(http.StreamedResponse(const Stream.empty(), status), ok ? body : null, error: ok ? null : body);
  }

  test('the archive is asked for as a stream, through the client\'s own interceptors', () async {
    final body = StreamController<List<int>>();
    late http.BaseRequest asked;
    final client = ChopperClient(
      baseUrl: Uri.parse('http://server/jellyfin'),
      client: MockClient.streaming((request, _) async {
        asked = request;
        return http.StreamedResponse(body.stream, 200);
      }),
      converter: const FladderJsonConverter(),
      interceptors: [
        const HeadersInterceptor({'authorization': 'token'}),
      ],
    );
    // Answered before the body has come in: nothing collected it first.
    final response = await requestBookArchive(client, 'book-id');
    expect(asked.url.toString(), 'http://server/jellyfin/Items/book-id/Download');
    expect(asked.headers['authorization'], 'token');

    final written = writeBookArchive(request: () async => response, file: file, closed: open);
    body
      ..add([1, 2])
      ..add([255]);
    await body.close();
    await written;
    expect(file.readAsBytesSync(), [1, 2, 255]);
  });

  test('a refusal is an error, asked once, with nothing written and the answer let go', () async {
    var asked = 0;
    var letGo = false;
    final refusal = StreamController<List<int>>(onCancel: () => letGo = true)..add(utf8.encode('no'));
    await expectLater(
      writeBookArchive(
        request: () async {
          asked++;
          return answer(refusal.stream, status: 403);
        },
        file: file,
        closed: open,
      ),
      throwsA(isA<ChopperHttpException>()),
    );
    await pumpEventQueue();
    expect(asked, 1);
    expect(letGo, isTrue);
    expect(file.existsSync(), isFalse);
  });

  Stream<List<int>> dropping() async* {
    yield [9, 9, 9, 9];
    throw http.ClientException('Connection closed while receiving data');
  }

  test('a line that drops halfway starts over', () async {
    var asked = 0;
    await writeBookArchive(
      request: () async => answer(asked++ == 0 ? dropping() : Stream.value([1, 2])),
      file: file,
      closed: open,
      retryDelay: Duration.zero,
    );
    expect(asked, 2);
    expect(file.readAsBytesSync(), [1, 2]);
  });

  test('a line that keeps dropping is an error, and leaves no half archive', () async {
    var asked = 0;
    await expectLater(
      writeBookArchive(
        request: () async {
          asked++;
          return answer(dropping());
        },
        file: file,
        closed: open,
        attempts: 3,
        retryDelay: Duration.zero,
      ),
      throwsA(isA<http.ClientException>()),
    );
    expect(asked, 3);
    expect(file.existsSync(), isFalse);
  });

  test('a book closed halfway stops the download, also when nothing comes in any more', () async {
    final closed = Completer<void>();
    var stopped = false;
    final body = StreamController<List<int>>(onCancel: () => stopped = true)..add([1, 2, 3]);
    final written = writeBookArchive(request: () async => answer(body.stream), file: file, closed: closed.future);
    final result = expectLater(written, throwsA(isA<BookClosedException>()));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(file.existsSync(), isTrue);

    closed.complete();
    await result;
    await pumpEventQueue();
    expect(stopped, isTrue);
    expect(file.existsSync(), isFalse);
  });

  testWidgets('the pages share the app\'s picture cache instead of getting one each', (tester) async {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: BookViewerReader(
          index: 1,
          pages: ['${directory.path}/001.jpg'],
          bookViewSettings: BookViewerSettingsModel(),
          previousPage: () {},
          nextPage: () {},
          viewController: BookViewController(),
          lastScale: 1,
          newScale: (_) {},
        ),
      ),
    ));
    expect(imageCaches, isEmpty);
    final status = await bookPageImage('${directory.path}/001.jpg')
        .obtainCacheStatus(configuration: ImageConfiguration.empty);
    expect(status?.tracked, isTrue);
  });
}
