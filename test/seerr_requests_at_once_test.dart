// What Seerr is asked, and when: a title's page, the request dialog and the
// Discover rows ask for what they need at the same time, and for nothing twice.

import 'dart:async';

import 'package:chopper/chopper.dart' show Response;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/seerr/seerr_details_provider.dart';
import 'package:chudder/providers/seerr/seerr_request_provider.dart';
import 'package:chudder/providers/seerr_api_provider.dart';
import 'package:chudder/providers/seerr_dashboard_provider.dart';
import 'package:chudder/providers/seerr_service_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/seerr/seerr_chopper_service.dart';
import 'package:chudder/seerr/seerr_models.dart';

import 'dpad/dpad_fakes.dart';

/// Seerr, answering each request when the test says so.
class _Server implements SeerrChopperService {
  final asked = <String>[];
  final _waiting = <String, List<void Function(Object? body)>>{};

  Future<Response<T>> _ask<T>(String what) {
    asked.add(what);
    final completer = Completer<Response<T>>();
    (_waiting[what] ??= []).add((body) {
      if (body is Error) {
        completer.completeError(body);
      } else {
        completer.complete(Response<T>(http.Response('', 200), body as T));
      }
    });
    return completer.future;
  }

  /// Answers every request for [what] so far.
  Future<void> answer(String what, Object? body) async {
    for (final complete in _waiting.remove(what)!) {
      complete(body);
    }
    await pumpEventQueue();
  }

  int times(String what) => asked.where((name) => name == what).length;

  @override
  Future<Response<SeerrUserModel>> getMe() => _ask('me');
  @override
  Future<Response<SeerrUserQuota>> getUserQuota(int userId) => _ask('quota $userId');
  @override
  Future<Response<SeerrMovieDetails>> getMovieDetails(int movieId, {String? language}) => _ask('movie $movieId');
  @override
  Future<Response<SeerrTvDetails>> getTvDetails(int tvId, {String? language}) => _ask('tv $tvId');
  @override
  Future<Response<SeerrDiscoverResponse>> getMovieSimilar(int movieId, {String? language}) => _ask('similar');
  @override
  Future<Response<SeerrDiscoverResponse>> getMovieRecommendations(int movieId, {String? language}) =>
      _ask('recommended');
  @override
  Future<Response<List<SeerrRadarrServer>>> getRadarrServers() => _ask('radarr');
  @override
  Future<Response<SeerrRadarrServerResponse>> getRadarrServer(int radarrId) => _ask('radarr $radarrId');
  @override
  Future<Response<SeerrMediaResponse>> getMedia({int? take, int? skip, String? filter, String? sort}) => _ask('media');
  @override
  Future<Response<SeerrRequestsResponse>> getRequests({
    int? take,
    int? skip,
    String? filter,
    String? sort,
    String? sortDirection,
    int? requestedBy,
  }) =>
      _ask('requests');

  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError('not answered: ${invocation.memberName}');
}

class _Api extends SeerrApi {
  _Api(this.server);
  final _Server server;

  @override
  SeerrService build() => SeerrService(ref, server);
}

const _user = SeerrUserModel(id: 7, permissions: 32);

final _movie = SeerrMovieDetails(
  id: 603,
  title: 'The Matrix',
  releaseDate: '1999-03-31',
  contentRatings: [
    SeerrContentRating(countryCode: 'US', rating: 'R'),
    SeerrContentRating(countryCode: 'NL', rating: '16'),
  ],
);

final _poster = SeerrDashboardPosterModel(
  id: '603',
  type: SeerrMediaType.movie,
  tmdbId: 603,
  title: 'The Matrix',
  overview: '',
  images: ImagesData(),
  mediaStatus: SeerrMediaStatus.unknown,
  jellyfinItemId: null,
);

void main() {
  late _Server server;
  late ProviderContainer container;

  setUp(() {
    server = _Server();
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        userProvider.overrideWith(AdminUser.new),
        offlineStateProvider.overrideWithValue(false),
        seerrApiProvider.overrideWith(() => _Api(server)),
      ],
    );
    addTearDown(container.dispose);
  });

  test('a title\'s page asks for its details once, with the rest at the same time', () async {
    final provider = seerrDetailsProvider(tmdbId: 603, mediaType: SeerrMediaType.movie, poster: _poster);
    container.listen(provider, (_, _) {});
    await pumpEventQueue();
    expect(server.asked, containsAll(['me', 'movie 603', 'recommended', 'similar']));

    await server.answer('movie 603', _movie);
    var state = container.read(provider);
    expect(state.detailsLoaded, isTrue);
    expect(state.poster?.releaseYear, '1999');
    expect(state.contentRating, isNull, reason: 'whose country it is for is not known yet');

    await server.answer('me', _user.copyWith(settings: SeerrUserSettings(discoverRegion: 'NL')));
    state = container.read(provider);
    expect(state.contentRating, '16');
    expect(state.currentUser?.id, 7);

    await server.answer(
      'similar',
      SeerrDiscoverResponse(
        results: [SeerrDiscoverItem(id: 604, title: 'Reloaded', mediaType: SeerrMediaType.movie)],
      ),
    );
    expect(container.read(provider).similar.single.title, 'Reloaded', reason: 'not held up by the other row');
    expect(server.times('movie 603'), 1);
  });

  test('not knowing who is asking does not hold up a title\'s page', () async {
    final provider = seerrDetailsProvider(tmdbId: 603, mediaType: SeerrMediaType.movie, poster: _poster);
    container.listen(provider, (_, _) {});
    await pumpEventQueue();
    await server.answer('me', StateError('unreachable'));
    await server.answer('movie 603', _movie);
    final state = container.read(provider);
    expect(state.detailsLoaded, isTrue);
    expect(state.contentRating, 'R');
  });

  test('a request can be sent once the title and the account are in, whatever the servers do', () async {
    container.listen(seerrRequestProvider, (_, _) {});
    final done = container.read(seerrRequestProvider.notifier).initialize(_poster);
    await pumpEventQueue();
    expect(server.asked, containsAll(['me', 'movie 603', 'radarr']));

    await server.answer('radarr', const [SeerrRadarrServer(id: 1), SeerrRadarrServer(id: 2, isDefault: true)]);
    expect(server.asked, containsAll(['radarr 1', 'radarr 2']), reason: 'not one after the other');

    await server.answer('movie 603', _movie);
    await server.answer('me', _user);
    expect(container.read(seerrRequestProvider).canSubmitRequest, isFalse, reason: 'the quota is still to come');
    await server.answer('quota 7', SeerrUserQuota());
    expect(container.read(seerrRequestProvider).canSubmitRequest, isTrue);
    expect(container.read(seerrRequestProvider).contentRating, 'R');

    for (final id in const [2, 1]) {
      await server.answer(
        'radarr $id',
        SeerrRadarrServerResponse(
          server: SeerrRadarrServer(id: id, isDefault: id == 2, activeProfileId: 5),
          profiles: const [SeerrServiceProfile(id: 4), SeerrServiceProfile(id: 5)],
        ),
      );
    }
    await done;
    final state = container.read(seerrRequestProvider);
    expect(state.radarrServers.map((server) => server.id), [1, 2], reason: 'in the order Seerr lists them');
    expect(state.selectedRadarrServer?.id, 2);
    expect(state.selectedProfile?.id, 5);
  });

  test('a title in both of Discover\'s recent rows is asked for once', () async {
    final done = container.read(seerrDashboardProvider.notifier).fetchDashboard();
    await pumpEventQueue();
    await server.answer('me', _user.copyWith(permissions: 2));
    await server.answer('media', SeerrMediaResponse(results: [SeerrMedia(tmdbId: 603)]));
    await server.answer(
      'requests',
      SeerrRequestsResponse(results: [SeerrMediaRequest(id: 1, media: SeerrMedia(tmdbId: 603), requestedBy: _user)]),
    );
    expect(server.times('movie 603'), 1);
    await server.answer('movie 603', _movie);
    await done;
    final state = container.read(seerrDashboardProvider);
    expect(state.recentlyAdded.single.title, 'The Matrix');
    expect(state.recentRequests.single.title, 'The Matrix');
    expect((state.recentRequests.single.requestedBy as SeerrUserModel).id, 7);
  });
}
