// The Android TV launcher's Continue watching row (watch_next_provider.dart):
// what it is told for each state of the app. Nothing on the row while signed
// out, incognito or locked; the app's own Continue row, video only, once the
// server has answered for it; and a progress change is a reason to publish
// the same items again.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' show BaseItemKind;
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/home_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/providers/watch_next_provider.dart';

EpisodeModel _episode(String id, {String show = 'show', int position = 0}) => EpisodeModel(
  seriesName: 'Show',
  season: 1,
  episode: 1,
  episodeEnd: null,
  name: 'Episode',
  id: id,
  overview: const OverviewModel(),
  parentId: show,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: UserData(playbackPositionTicks: position),
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
  canDownload: null,
  canDelete: null,
);

ItemBaseModel _item(String id, BaseItemKind kind) => ItemBaseModel(
  name: id,
  id: id,
  overview: const OverviewModel(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: const UserData(),
  canDownload: null,
  canDelete: null,
  jellyType: kind,
);

AccountModel _user({Authentication auth = Authentication.autoLogin}) => AccountModel(
  name: 'viewer',
  id: 'user-1',
  avatar: '',
  lastUsed: DateTime(2026),
  authMethod: auth,
  credentials: CredentialsModel.internal(token: 'token'),
);

HomeModel _home(List<ItemBaseModel> row, {bool loaded = true, bool snapshot = false}) =>
    HomeModel(continueWatching: row, continueLoaded: loaded, fromSnapshot: snapshot);

WatchNextAction _action({
  AccountModel? user,
  bool noUser = false,
  bool incognito = false,
  String? server = 'https://media.example',
  bool offline = false,
  bool playerOpen = false,
  HomeModel? home,
  List<String> hidden = const [],
}) => watchNextAction(
  user: noUser ? null : (user ?? _user()),
  incognito: incognito,
  serverUrl: server,
  authorization: 'MediaBrowser Token="token"',
  offline: offline,
  playerOpen: playerOpen,
  home: home ?? _home([_episode('e1')]),
  nextUpCutoff: const Duration(days: 28),
  hiddenSeries: hidden,
);

void main() {
  test('signed out, incognito, no server or a locked account clear the row', () {
    expect(_action(noUser: true), isA<WatchNextClear>());
    expect(_action(incognito: true), isA<WatchNextClear>());
    expect(_action(server: ''), isA<WatchNextClear>());
    expect(_action(user: _user(auth: Authentication.passcode)), isA<WatchNextClear>());
    expect(_action(user: _user(auth: Authentication.biometrics)), isA<WatchNextClear>());
  });

  test('the row waits: offline, still loading, last session\'s rows, or while something plays', () {
    expect(_action(offline: true), isA<WatchNextWait>());
    expect(_action(home: _home([_episode('e1')], loaded: false)), isA<WatchNextWait>());
    expect(_action(home: _home([_episode('e1')], snapshot: true)), isA<WatchNextWait>());
    expect(_action(playerOpen: true), isA<WatchNextWait>());
  });

  test('publishes the video items of the app\'s Continue row, in its order', () {
    final action =
        _action(
              home: _home([
                _episode('e1'),
                _item('song', BaseItemKind.audio),
                _item('film', BaseItemKind.movie),
                _item('book', BaseItemKind.book),
                _episode('e2', show: 'other'),
              ]),
            )
            as WatchNextPublish;
    expect(action.ids, ['e1', 'film', 'e2']);
    expect(action.userId, 'user-1');
    expect(action.nextUpCutoffDays, 28);
    expect(action.toArguments()['authorization'], 'MediaBrowser Token="token"');
  });

  test('episodes of hidden shows stay off', () {
    final action =
        _action(
              home: _home([_episode('e1', show: 'hidden'), _episode('e2')]),
              hidden: ['hidden'],
            )
            as WatchNextPublish;
    expect(action.ids, ['e2']);
    expect(action.hiddenSeries, ['hidden']);
  });

  test('the same row is not sent twice, a moved position is', () {
    final first = _action(home: _home([_episode('e1', position: 10)]));
    expect(_action(home: _home([_episode('e1', position: 10)])), first);
    expect(_action(home: _home([_episode('e1', position: 20)])), isNot(first));
  });
}
