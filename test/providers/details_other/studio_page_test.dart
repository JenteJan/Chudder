// A studio's page fills as its parts come in: what Seerr has does not wait
// for the server's search for a logo, and a studio of hundreds of titles
// shows the newest before all of them are in.

import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/models/seerr_credentials_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/items/remote_item_image_provider.dart';
import 'package:chudder/providers/items/studio_details_provider.dart';
import 'package:chudder/providers/seerr_api_provider.dart';
import 'package:chudder/providers/seerr_service_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/seerr/seerr_models.dart';

import 'fake_jelly_service.dart';

class _WithSeerr extends User {
  @override
  AccountModel? build() => AccountModel(
        name: 'me',
        id: 'me',
        avatar: '',
        lastUsed: DateTime(2026),
        credentials: CredentialsModel(),
        seerrCredentials: const SeerrCredentialsModel(serverUrl: 'http://seerr', apiKey: 'key'),
      );
}

/// Two pages of two films, the second starting with the last of the first.
class _Seerr implements SeerrService {
  final List<int?> pages = [];

  @override
  Future<Response<SeerrSearchCompanyResponse>> searchCompany({required String query, int? page}) async => Response(
        http.Response('', 200),
        SeerrSearchCompanyResponse(results: [SeerrCompany(id: 7, name: query, logoPath: '/seerr.png')]),
      );

  @override
  SeerrDashboardPosterModel? posterFromDiscoverItem(SeerrDiscoverItem item) => SeerrDashboardPosterModel(
        id: '${item.id}',
        type: SeerrMediaType.movie,
        tmdbId: item.id!,
        title: '${item.id}',
        overview: '',
        images: ImagesData(),
        mediaStatus: SeerrMediaStatus.unknown,
        jellyfinItemId: null,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName != #discoverMovies) return super.noSuchMethod(invocation);
    final page = invocation.namedArguments[#page] as int;
    pages.add(page);
    return Future.value(Response(
      http.Response('', 200),
      SeerrDiscoverResponse(results: [SeerrDiscoverItem(id: page), SeerrDiscoverItem(id: page + 1)]),
    ));
  }
}

class _SeerrApi extends SeerrApi {
  _SeerrApi(this.service);
  final SeerrService service;
  @override
  SeerrService build() => service;
}

void main() {
  late FakeJellyService service;
  late _Seerr seerr;
  final provider = studioDetailsProvider('studio');

  setUp(() {
    service = FakeJellyService();
    seerr = _Seerr();
  });

  ProviderContainer open(Future<String?> logo) {
    final container = ProviderContainer(overrides: [
      jellyApiProvider.overrideWith(() => FakeJellyApi(service)),
      connectivityStatusProvider.overrideWith(FakeOnline.new),
      offlineStateProvider.overrideWithValue(false),
      remoteItemImageProvider.overrideWith((ref, id) => logo),
      seerrApiProvider.overrideWith(() => _SeerrApi(seerr)),
      userProvider.overrideWith(_WithSeerr.new),
    ]);
    addTearDown(container.dispose);
    container.listen(provider, (_, _) {});
    return container;
  }

  void answerStudio() =>
      service.itemGet().completer.complete(okResponse(fakeItem('studio', BaseItemKind.studio, name: 'Studio')));

  test('a big studio shows its newest first, with the count of all, and the rest behind them', () async {
    final container = open(Future.value(null));
    List<String> films() => container.read(provider).movies.map((film) => film.id).toList();
    Response<ServerQueryResult> answer(int from, int to) =>
        queryResult([for (var i = from; i < to; i++) fakeItem('m$i', BaseItemKind.movie)], total: 250);
    FakeCall asked(int? start) =>
        service.query(kind: BaseItemKind.movie, where: (call) => call.arg<int>('startIndex') == start);

    Future<void> load() async {
      service.calls.clear();
      final done = container.read(provider.notifier).fetch(null);
      await pumpEventQueue();
      expect(asked(null).arg<int>('limit'), 100);
      answerStudio();
      service.query(kind: BaseItemKind.series).completer.complete(queryResult([fakeItem('s', BaseItemKind.series)]));
      final before = films();
      asked(null).completer.complete(answer(0, 100));
      await pumpEventQueue();
      expect(films(), before.isEmpty ? [for (var i = 0; i < 100; i++) 'm$i'] : before);
      expect(container.read(provider).movieCount, 250);
      expect(container.read(provider).loading, before.isNotEmpty);
      asked(100).completer.complete(answer(100, 250));
      await done;
      expect(films(), [for (var i = 0; i < 250; i++) 'm$i']);
      expect(container.read(provider).seriesCount, 1);
      expect(container.read(provider).loading, isFalse);
      expect(service.named('itemsGet'), hasLength(3), reason: 'one show is all of them');
    }

    await load();
    // Refreshed, the page does not shrink in between.
    await load();
  });

  for (final (found, shown) in [('server.png', 'server.png'), (null, 'seerr.png')]) {
    test('the films Seerr has are there before the search for a logo is done, which finds $found', () async {
      final logo = Completer<String?>();
      final container = open(logo.future);
      final done = container.read(provider.notifier).fetch(fakeItem('studio', BaseItemKind.studio, name: 'Studio'));
      await pumpEventQueue();
      expect(seerr.pages, [1, 2], reason: 'the name is known from the row it was opened from');

      answerStudio();
      await pumpEventQueue();
      expect(container.read(provider).discoverMovies.map((film) => film.id), ['1', '2', '3']);
      expect(container.read(provider).logoUrl, isNull, reason: 'the server may still find one');

      logo.complete(found);
      for (final call in service.named('itemsGet')) {
        call.completer.complete(queryResult([]));
      }
      await done;
      expect(container.read(provider).logoUrl, endsWith(shown));
      expect(seerr.pages, [1, 2]);
    });
  }
}
