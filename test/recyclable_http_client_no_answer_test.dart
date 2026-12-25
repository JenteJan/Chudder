// A request the server never answers - its connection died without a word, in
// a sleep or with a VPN - is sent once more beside the first and given up on
// in the end. A server that is only slow loses nothing by it.

import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/util/pooled_http_client_io.dart';
import 'package:chudder/util/recyclable_http_client.dart';

final _url = Uri.parse('http://server.example/UserViews');

/// Answers when the test says so, and notes what was cut off.
class _Server {
  final List<Completer<http.StreamedResponse>> asked = [];
  int cut = 0;
  int clients = 0;

  http.Client client() {
    clients++;
    return _FakeClient(this);
  }

  void answer(int index, String body) =>
      asked[index].complete(http.StreamedResponse(Stream.value(body.codeUnits), 200));
}

class _FakeClient extends http.BaseClient implements RetirableClient {
  _FakeClient(this.server);

  final _Server server;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final answer = Completer<http.StreamedResponse>();
    server.asked.add(answer);
    if (request case http.Abortable(:final abortTrigger?)) {
      abortTrigger.then((_) {
        server.cut++;
        if (!answer.isCompleted) answer.completeError(http.RequestAbortedException(request.url));
      });
    }
    return answer.future;
  }

  @override
  void retire() {}
}

void main() {
  group('a server that takes the request and stays silent', () {
    late HttpServer server;
    late int requests;
    late bool Function(int request) answers;

    setUp(() async {
      requests = 0;
      answers = (_) => false;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        if (!answers(++requests)) return;
        request.response
          ..write('answer $requests')
          ..close();
      });
    });

    tearDown(() => server.close(force: true));

    RecyclableHttpClient client() {
      final client = RecyclableHttpClient(createPooledHttpClient, (_) => const Duration(milliseconds: 600));
      addTearDown(client.recycle);
      return client;
    }

    Uri url() => Uri.parse('http://127.0.0.1:${server.port}/UserViews');

    test('is asked twice and then given up on', () async {
      await expectLater(client().get(url()), throwsA(isA<TimeoutException>()));
      expect(requests, 2);
    });

    test('is heard when it answers the second time', () async {
      answers = (request) => request == 2;
      expect((await client().get(url())).body, 'answer 2');
    });
  });

  group('waiting', () {
    late _Server server;
    late RecyclableHttpClient client;
    String? body;
    Object? error;

    void start(FakeAsync async, {Duration? limit = const Duration(minutes: 1)}) {
      server = _Server();
      client = RecyclableHttpClient(server.client, (_) => limit);
      body = error = null;
      client.get(_url).then<void>((response) => body = response.body, onError: (Object e) => error = e);
      async.flushMicrotasks();
    }

    test('a slow answer to the first request still counts', () => fakeAsync((async) {
      start(async);
      async.elapse(const Duration(seconds: 31));
      expect(server.asked, hasLength(2));
      expect(server.cut, 0);
      server.answer(0, 'slow');
      async.flushMicrotasks();
      expect(body, 'slow');
      expect(server.cut, 1);
      expect(async.pendingTimers, isEmpty);
    }));

    test('one of the two failing does not fail the other', () => fakeAsync((async) {
      start(async);
      async.elapse(const Duration(seconds: 31));
      server.asked[1].completeError(http.ClientException('refused'));
      async.flushMicrotasks();
      expect(error, isNull);
      server.answer(0, 'slow');
      async.flushMicrotasks();
      expect(body, 'slow');
    }));

    test('without a limit nothing is sent again or given up on', () => fakeAsync((async) {
      start(async, limit: null);
      client.recycle(abortInFlight: false);
      async.elapse(const Duration(hours: 1));
      client.askAgain();
      expect(server.asked, hasLength(1));
      expect(error, isNull);
      server.answer(0, 'at last');
      async.flushMicrotasks();
      expect(body, 'at last');
    }));

    test('left on a retired pool it is sent again on the new one', () => fakeAsync((async) {
      start(async);
      async.elapse(const Duration(seconds: 1));
      client.recycle(abortInFlight: false);
      async.elapse(const Duration(seconds: 9));
      expect(server.asked, hasLength(1));
      async.elapse(const Duration(seconds: 1));
      expect(server.asked, hasLength(2));
      expect(server.clients, 2);
      server.answer(1, 'awake');
      async.flushMicrotasks();
      expect(body, 'awake');
    }));

    test('left on a retired pool it is cut off when the network changes', () => fakeAsync((async) {
      start(async);
      client.recycle(abortInFlight: false);
      client.recycle();
      async.flushMicrotasks();
      expect(error, isA<http.ClientException>());
    }));

    test('a refresh by hand sends it again on a fresh pool, not too soon nor too often', () => fakeAsync((async) {
      start(async);
      async.elapse(const Duration(seconds: 5));
      client.askAgain();
      expect(server.asked, hasLength(1));
      async.elapse(const Duration(seconds: 5));
      client.askAgain();
      client.askAgain();
      expect(server.asked, hasLength(2));
      expect(server.clients, 2);
      for (var i = 0; i < 3; i++) {
        async.elapse(const Duration(seconds: 10));
        client.askAgain();
      }
      expect(server.asked, hasLength(3));
    }));
  });

  test('what has a limit, by the addresses the app asks', () async {
    final limits = <String, Duration?>{};
    final api = JellyfinOpenApi.create(
      baseUrl: Uri.parse('https://server.example/jellyfin'),
      httpClient: MockClient((request) async {
        limits['${request.method} ${request.url.path.replaceFirst('/jellyfin', '')}'] = serverAnswerLimit(request);
        return http.Response('', 500);
      }),
    );
    await api.usersMeGet();
    await api.userViewsGet();
    await api.quickConnectEnabledGet();
    await api.systemConfigurationGet();
    await api.displayPreferencesDisplayPreferencesIdGet(displayPreferencesId: 'id', $client: 'client');
    await api.usersUserIdItemsGet(userId: 'user');
    await api.itemsItemIdGet(itemId: 'id');
    await api.usersUserIdItemsLatestGet(userId: 'user');
    await api.userItemsResumeGet();
    await api.showsNextUpGet();
    await api.showsSeriesIdEpisodesGet(seriesId: 'id');
    await api.itemsItemIdPlaybackInfoGet(itemId: 'id');
    await api.itemsItemIdPlaybackInfoPost(itemId: 'id', body: const PlaybackInfoDto());
    await api.itemsItemIdDownloadGet(itemId: 'id');
    await api.itemsItemIdRefreshPost(itemId: 'id');
    await api.itemsItemIdDelete(itemId: 'id');

    const account = Duration(minutes: 1);
    const list = Duration(minutes: 3);
    expect(limits, {
      'GET /Users/Me': account,
      'GET /UserViews': account,
      'GET /QuickConnect/Enabled': account,
      'GET /System/Configuration': account,
      'GET /DisplayPreferences/id': account,
      'GET /Users/user/Items': list,
      'GET /Items/id': list,
      'GET /Users/user/Items/Latest': list,
      'GET /UserItems/Resume': list,
      'GET /Shows/NextUp': list,
      'GET /Shows/id/Episodes': list,
      'GET /Items/id/PlaybackInfo': null,
      'POST /Items/id/PlaybackInfo': null,
      'GET /Items/id/Download': null,
      'POST /Items/id/Refresh': null,
      'DELETE /Items/id': null,
    });
  });
}
