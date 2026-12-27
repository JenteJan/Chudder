// A player that stands still says nothing new about where a film is, however
// late it is closed: watched on elsewhere, the film keeps that place.

import 'package:chopper/chopper.dart' as chopper;
import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/fake/fake_jellyfin_open_api.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/syncing/sync_settings_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/told_places_provider.dart';
import 'package:chudder/providers/unsent_progress_provider.dart';
import 'package:chudder/providers/user_provider.dart';

int _minutes(num minutes) => (minutes * 600000000).round();

/// Keeps a place as Jellyfin does: every report is the newest, one that
/// failed leaves it alone.
class _Server extends FakeJellyfinOpenApi {
  bool away = false;
  int place = 0;
  int sessionsClosed = 0;

  chopper.Response<T> _ok<T>([T? body]) =>
      away ? throw http.ClientException('no route to host') : chopper.Response(http.Response('', 200), body);

  @override
  Future<chopper.Response<BaseItemDto>> itemsItemIdGet({String? userId, required String? itemId}) async => _ok(
    BaseItemDto(
      id: itemId,
      runTimeTicks: _minutes(120),
      userData: UserItemDataDto(itemId: itemId, key: 'k', playbackPositionTicks: place),
    ),
  );

  @override
  Future<chopper.Response> sessionsPlayingStoppedPost({required PlaybackStopInfo? body}) async {
    final answer = _ok<dynamic>();
    sessionsClosed++;
    if (body?.failed != true) place = body!.positionTicks!;
    return answer;
  }

  @override
  Future<chopper.Response> sessionsPlayingProgressPost({required PlaybackProgressInfo? body}) async {
    final answer = _ok<dynamic>();
    place = body!.positionTicks!;
    return answer;
  }
}

class _Service extends JellyService {
  _Service(Ref ref, this.server) : super(ref, server);
  final _Server server;
  @override
  JellyfinOpenApi get api => server;
}

class _Api extends JellyApi {
  _Api(this.server);
  final _Server server;
  @override
  JellyService build() => _Service(ref, server);
}

class _User extends User {
  @override
  AccountModel? build() => AccountModel(
    name: 'me',
    id: 'me',
    avatar: '',
    lastUsed: DateTime(2026),
    credentials: CredentialsModel.createNewCredentials(),
    incognitoMode: false,
  );
}

class _NoDownloads extends StateNotifier<SyncSettingsModel> with Fake implements SyncNotifier {
  _NoDownloads() : super(SyncSettingsModel(items: []));
  @override
  Future<void> updatePlaybackPosition({String? itemId, required Duration position}) async {}
}

void main() {
  late _Server server;
  late ProviderContainer container;
  late FakeAsync time;

  void evening(void Function() body) => fakeAsync((async) {
    time = async;
    withClock(async.getClock(DateTime.utc(2026, 12, 26, 20)), body);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    server = _Server();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
        jellyApiProvider.overrideWith(() => _Api(server)),
        userProvider.overrideWith(_User.new),
        syncProvider.overrideWith((ref) => _NoDownloads()),
      ],
    );
    addTearDown(container.dispose);
  });

  void progress(num minutes, {bool paused = false}) {
    container
        .read(jellyApiProvider)
        .sessionsPlayingProgressPost(
          body: PlaybackProgressInfo(
            itemId: 'film',
            positionTicks: _minutes(minutes),
            isPaused: paused,
            canSeek: true,
            isMuted: false,
            playMethod: PlayMethod.directplay,
            repeatMode: RepeatMode.repeatnone,
            playbackOrder: PlaybackOrder.$default,
          ),
        )
        .ignore();
    time.flushMicrotasks();
  }

  void stop(num minutes) {
    container
        .read(jellyApiProvider)
        .sessionsPlayingStoppedPost(body: PlaybackStopInfo(itemId: 'film', positionTicks: _minutes(minutes)))
        .ignore();
    time.flushMicrotasks();
  }

  test('paused here, finished elsewhere, closed here: it stays finished', () => evening(() {
    progress(40);
    progress(40.1, paused: true);
    time.elapse(const Duration(hours: 1));
    server.place = 0;
    stop(40.1);
    expect(server.place, 0);
    expect(server.sessionsClosed, 1, reason: 'the server no longer lists it as playing');
  }));

  test('closed right after a pause, and closed further on, the place is told', () => evening(() {
    progress(40.1, paused: true);
    time.elapse(const Duration(seconds: 5));
    stop(40.1);
    expect(server.place, _minutes(40.1));
    progress(40.1, paused: true);
    time.elapse(const Duration(hours: 1));
    stop(55);
    expect(server.place, _minutes(55), reason: 'it moved here since');
  }));

  test('a paused cast lets go once someone watches on elsewhere', () => evening(() {
    progress(40, paused: true);
    for (var i = 0; i < 5; i++) {
      time.elapse(const Duration(minutes: 1, seconds: 1));
      progress(40, paused: true);
    }
    expect(server.place, _minutes(40));
    expect(server.sessionsClosed, 0, reason: 'nobody else watched: the session is kept alive');
    server.place = _minutes(60);
    time.elapse(const Duration(minutes: 1));
    progress(40, paused: true);
    time.elapse(const Duration(minutes: 1));
    progress(40, paused: true);
    stop(40);
    expect(server.place, _minutes(60));
    expect(server.sessionsClosed, 1);
    progress(41);
    expect(server.place, _minutes(41), reason: 'played on here, it is the newest again');
  }));

  test('what a cast device told the server itself is not told again by the phone', () => evening(() {
    container.read(toldPlacesProvider).told('film', _minutes(50));
    time.elapse(const Duration(hours: 1));
    server.place = _minutes(90);
    stop(50);
    expect(server.place, _minutes(90));
  }));

  test('a stop the server never heard of is kept with the time it was paused', () => evening(() {
    server.away = true;
    progress(40, paused: true);
    final paused = clock.now();
    time.elapse(const Duration(hours: 1));
    stop(40);
    expect(container.read(unsentProgressProvider).keptFor('film')?.at, paused);
  }));
}
