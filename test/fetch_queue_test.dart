// The queue behind the downloads: what failed is tried again, what is dropped
// stops before its folder goes, and a file has its name only once it is whole.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'package:chudder/providers/sync/fetch_queue.dart';

class _Client extends http.BaseClient {
  _Client(this.answer);
  final Future<http.StreamedResponse> Function(http.BaseRequest request) answer;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => answer(request);
}

void main() {
  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

  test('what failed is tried again by itself', () async {
    var tries = 0;
    final queue = FetchQueue(
      fetch: (id, run) async => ++tries == 3,
      allowed: () => true,
      firstRetry: const Duration(milliseconds: 5),
    );
    addTearDown(queue.close);
    queue.add(['a']);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(tries, 3);
  });

  test('nothing starts while it is not allowed, and all of it after', () async {
    var allowed = false;
    final fetched = <String>[];
    final queue = FetchQueue(
      fetch: (id, run) async {
        fetched.add(id);
        return true;
      },
      allowed: () => allowed,
    );
    addTearDown(queue.close);
    queue.add(['a', 'b', 'c']);
    await settle();
    expect(fetched, isEmpty);
    allowed = true;
    queue.wake();
    await settle();
    expect(fetched, ['a', 'b', 'c']);
  });

  test('losing Wi-Fi stops what is under way, and it starts over later', () async {
    var allowed = true;
    var turns = 0;
    final queue = FetchQueue(
      fetch: (id, run) async {
        turns++;
        if (turns > 1) return true;
        await run.stopped;
        return false;
      },
      allowed: () => allowed,
    );
    addTearDown(queue.close);
    queue.add(['a']);
    allowed = false;
    queue.wake();
    await settle();
    expect(turns, 1);
    allowed = true;
    queue.wake();
    await settle();
    expect(turns, 2);
  });

  test('dropping waits until the turn has ended, and it does not come back', () async {
    var ended = false;
    var turns = 0;
    final queue = FetchQueue(
      fetch: (id, run) async {
        turns++;
        await run.stopped;
        await settle();
        ended = true;
        return false;
      },
      allowed: () => true,
    );
    addTearDown(queue.close);
    queue.add(['a']);
    await queue.drop(['a']);
    expect(ended, isTrue);
    queue.wake();
    await settle();
    expect(turns, 1);
  });

  group('a file', () {
    late Directory dir;
    late File file;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('fetch_queue');
      file = File(p.join(dir.path, 'track.sup'));
    });
    tearDown(() => dir.deleteSync(recursive: true));

    Future<FetchOutcome> fetch(Stream<List<int>> body, {int status = 200}) =>
        fetchToFile(_Client((_) async => http.StreamedResponse(body, status)), Uri.parse('http://server/x'), file);

    test('is there once it is whole', () async {
      final body = StreamController<List<int>>();
      final outcome = fetch(body.stream);
      body.add([1, 2]);
      await settle();
      expect(file.existsSync(), isFalse);
      body.add([3]);
      unawaited(body.close());
      expect(await outcome, FetchOutcome.saved);
      expect(file.readAsBytesSync(), [1, 2, 3]);
      expect(dir.listSync(), hasLength(1));
    });

    test('cut off half way leaves nothing behind, and the old one in place', () async {
      file.writeAsBytesSync([9]);
      final body = StreamController<List<int>>();
      final outcome = fetch(body.stream);
      body.add([1, 2]);
      body.addError(http.ClientException('connection closed'));
      expect(await outcome, FetchOutcome.unreachable);
      expect(file.readAsBytesSync(), [9]);
      expect(dir.listSync(), hasLength(1));
    });

    test('the server does not have, or cannot give', () async {
      expect(await fetch(const Stream.empty(), status: 404), FetchOutcome.absent);
      expect(await fetch(const Stream.empty(), status: 500), FetchOutcome.refused);
      expect(await fetch(const Stream.empty(), status: 503), FetchOutcome.unreachable);
      expect(await fetch(const Stream.empty()), FetchOutcome.absent);
      expect(dir.listSync(), isEmpty);
    });
  });

  test('names that occur twice are told apart', () {
    expect(distinctFileNames(['English.eng.srt', 'english.eng.srt', 'Dutch.dut.srt', 'English.eng.srt']), [
      'English.eng.srt',
      'english.eng.2.srt',
      'Dutch.dut.srt',
      'English.eng.3.srt',
    ]);
  });
}
