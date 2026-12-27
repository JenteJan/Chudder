// What Seerr turns down is told rather than taken as done, films are asked for
// by the country's ratings that are offered, and a television is offered no
// links it cannot open.

import 'package:flutter/material.dart';

import 'package:chopper/chopper.dart' show Response;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/providers/connectivity_provider.dart' as net;
import 'package:chudder/providers/seerr/seerr_details_provider.dart';
import 'package:chudder/providers/seerr/seerr_request_provider.dart';
import 'package:chudder/providers/seerr_api_provider.dart' hide SeerrRequest;
import 'package:chudder/providers/seerr_search_provider.dart';
import 'package:chudder/providers/seerr_service_provider.dart';
import 'package:chudder/providers/seerr_user_provider.dart';
import 'package:chudder/screens/seerr/seerr_media_management.dart';
import 'package:chudder/screens/seerr/widgets/seerr_request_popup.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/seerr/seerr_chopper_service.dart';
import 'package:chudder/seerr/seerr_models.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/localization_helper.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

class _Server implements SeerrChopperService {
  int status = 403;
  final asked = <Symbol, Map<Symbol, dynamic>>{};

  Future<Response<T>> _change<T>() async => Response(http.Response('', status, reasonPhrase: 'Forbidden'), null);
  Future<Response<T>> _give<T>(T body) async => Response(http.Response('', 200), body);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    asked[invocation.memberName] = invocation.namedArguments;
    final ratings = SeerrCertificationsResponse(
      certifications: {
        'US': [SeerrCertification(certification: 'PG-13')],
        'NL': [SeerrCertification(certification: '12')],
      },
    );
    return switch (invocation.memberName) {
      #deleteMedia || #deleteMediaFile || #deleteRequest => _change<dynamic>(),
      #updateMediaStatus => _change<SeerrMediaInfo>(),
      #approveRequest => _change<SeerrMediaRequest>(),
      #getMovieGenres || #getTvGenres => _give(<SeerrGenre>[]),
      #getMovieWatchProviders || #getTvWatchProviders => _give(<SeerrWatchProvider>[]),
      #getMovieCertifications || #getTvCertifications => _give(ratings),
      #getDiscoverMovies || #getDiscoverTv => _give(SeerrDiscoverResponse(results: const [])),
      _ => throw StateError('not answered: ${invocation.memberName}'),
    };
  }
}

class _Api extends SeerrApi {
  _Api(this.server);
  final _Server server;

  @override
  SeerrService build() => SeerrService(ref, server);
}

class _Manager extends SeerrUser {
  @override
  SeerrUserModel? build() => const SeerrUserModel(id: 1, permissions: 2);
}

class _Online extends net.ConnectivityStatus {
  @override
  net.ConnectionState build() => net.ConnectionState.wifi;
}

final _poster = SeerrDashboardPosterModel(
  id: 'film',
  type: SeerrMediaType.movie,
  tmdbId: 603,
  title: 'Film',
  overview: '',
  images: ImagesData(primary: ImageData(path: 'poster', hash: '', key: 'poster')),
  mediaStatus: SeerrMediaStatus.processing,
  mediaInfo: SeerrMediaInfo(id: 9, serviceUrl: 'service'),
  jellyfinItemId: null,
);

class _Details extends SeerrDetails {
  int fetched = 0;
  @override
  Future<void> fetch() async => fetched++;
}

class _Request extends SeerrRequest {
  @override
  SeerrRequestModel build() =>
      SeerrRequestModel(poster: _poster, currentUser: const SeerrUserModel(id: 1, permissions: 32));

  @override
  Future<void> initialize(SeerrDashboardPosterModel poster) async {}
}

void main() {
  late _Server server;
  List<Override> overrides() => [
    ...playerFakes,
    net.connectivityStatusProvider.overrideWith(_Online.new),
    seerrApiProvider.overrideWith(() => _Api(server)),
    seerrUserProvider.overrideWith(_Manager.new),
  ];
  setUp(() => server = _Server());
  tearDown(() => leanBackMode = false);

  test('films are asked for by the ratings of the country they are offered in', () async {
    final container = ProviderContainer(overrides: overrides());
    addTearDown(container.dispose);
    container.listen(seerrSearchProvider, (_, _) {});
    final search = container.read(seerrSearchProvider.notifier);
    search.state = search.state.copyWith(filters: search.state.filters.copyWith(watchRegion: 'NL'));
    await search.setSearchMode(SeerrSearchMode.discoverMovies);

    await search.submit();
    expect(server.asked[#getDiscoverMovies]![#certificationCountry], isNull);

    final offered = container.read(seerrSearchProvider).filters.certifications;
    expect(offered.keys.map((rating) => rating.certification), ['PG-13']);
    search.setCertifications({offered.keys.single: true});
    await search.submit();
    final asked = server.asked[#getDiscoverMovies]!;
    expect(asked[#certification], 'PG-13');
    expect(asked[#certificationCountry], 'US');
    expect(asked[#watchRegion], 'NL');
  });

  test('series, which are not asked for by rating, offer none', () async {
    final container = ProviderContainer(overrides: overrides());
    addTearDown(container.dispose);
    container.listen(seerrSearchProvider, (_, _) {});
    await container.read(seerrSearchProvider.notifier).setSearchMode(SeerrSearchMode.discoverMovies);
    expect(container.read(seerrSearchProvider).filters.certifications, isNotEmpty);
    await container.read(seerrSearchProvider.notifier).setSearchMode(SeerrSearchMode.discoverTv);
    expect(container.read(seerrSearchProvider).filters.certifications, isEmpty);
  });

  for (final decline in [true, false]) {
    testWidgets('a request Seerr will not have ${decline ? 'declined' : 'approved'} says so', (tester) async {
      final provider = seerrDetailsProvider(tmdbId: 603, mediaType: SeerrMediaType.movie, poster: _poster);
      late _Details details;
      await openDpad(tester, (context) {
        FladderSnack.setContext(context);
        final ref = context as WidgetRef;
        ref.read(localizationContextProvider.notifier).state = context;
        ref.listenManual(provider, (_, _) {});
        details = ref.read(provider.notifier) as _Details;
      }, overrides: [...overrides(), provider.overrideWith(_Details.new)]);
      final before = details.fetched;
      await (decline ? details.declineRequest(1) : details.approveRequest(1));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('(403)'), findsOneWidget);
      expect(details.fetched, before);

      server.status = 204;
      await (decline ? details.declineRequest(1) : details.approveRequest(1));
      expect(details.fetched, before + 1);
      await tester.pump(const Duration(seconds: 10));
    });
  }

  for (final (entry, success) in [
    ('Remove from Radarr', 'Removed from Radarr'),
    ('Mark as available', 'Marked as available'),
    ('Delete data', 'Data deleted'),
  ]) {
    testWidgets('"$entry" refused leaves the sheet open and says so', (tester) async {
      var done = 0;
      await openDpad(tester, (context) {
        FladderSnack.setContext(context);
        showMediaManagementSheet(context: context, mediaInfo: _poster, onActionComplete: () => done++);
      }, overrides: overrides());

      Future<void> run() async {
        await tester.tap(find.text(entry).last);
        await tester.pumpAndSettle();
        // The confirmation's own button, the last on the page.
        await tester.tap(find.textContaining(RegExp(r'^(Delete|Ok|OK)$')).last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      await run();
      expect(find.textContaining('(403)'), findsOneWidget);
      expect(find.text(success), findsNothing);
      expect(find.text(entry), findsOneWidget);
      expect(done, 0);

      server.status = 204;
      await run();
      expect(find.text(success), findsOneWidget);
      expect(done, 1);
      await tester.pump(const Duration(seconds: 10));
    });
  }

  for (final television in [true, false]) {
    testWidgets('links to Seerr and Radarr on ${television ? 'a television: none' : 'anything else'}', (tester) async {
      leanBackMode = television;
      await openDpad(
        tester,
        (context) => showMediaManagementSheet(context: context, mediaInfo: _poster, onActionComplete: () {}),
        overrides: overrides(),
      );
      final links = television ? findsNothing : findsOneWidget;
      expect(find.text('Open in Seerr'), links);
      expect(find.text('Open in Radarr'), links);
      expect(find.text('Remove from Radarr'), findsOneWidget);
      final walk = await walkDpad(tester);
      expect(walk.start, isNotNull);
      walk.expectAllReachable(within: find.byType(ListView));
    });

    testWidgets('the poster in the request dialog on ${television ? 'a television' : 'anything else'}', (tester) async {
      leanBackMode = television;
      await openDpad(
        tester,
        (context) => openSeerrRequestPopup(context, _poster),
        overrides: [...overrides(), seerrRequestProvider.overrideWith(_Request.new)],
      );
      final poster = find.descendant(of: find.byType(SeerrRequestPopup), matching: find.byType(FladderImage)).first;
      expect(
        find.ancestor(of: poster, matching: find.byType(FocusButton)),
        television ? findsNothing : findsOneWidget,
      );
      final walk = await walkDpad(tester);
      expect(walk.start, isNotNull, reason: 'a remote starts on something');
    });
  }
}
