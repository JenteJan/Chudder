import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' show BaseItemKind;
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/home_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/dashboard_provider.dart';
import 'package:chudder/providers/hidden_series_provider.dart';
import 'package:chudder/providers/incognito_mode_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/hidden_series.dart';

/// What the launcher row (Android TV / Google TV "Continue watching", the
/// system's Watch Next) should do next.
sealed class WatchNextAction {
  const WatchNextAction();
}

/// Take Chudder's cards off the row: signed out, incognito or a locked account.
class WatchNextClear extends WatchNextAction {
  const WatchNextClear();

  @override
  bool operator ==(Object other) => other is WatchNextClear;

  @override
  int get hashCode => 0;
}

/// Leave the row as it is: the app's own rows are not the server's answer yet.
class WatchNextWait extends WatchNextAction {
  const WatchNextWait();
}

/// Put these items on the row, for this account.
class WatchNextPublish extends WatchNextAction {
  const WatchNextPublish({
    required this.server,
    required this.userId,
    required this.authorization,
    required this.nextUpCutoffDays,
    required this.hiddenSeries,
    required this.ids,
    required this.progressKey,
  });

  final String server;
  final String userId;
  final String authorization;
  final int nextUpCutoffDays;
  final List<String> hiddenSeries;
  final List<String> ids;

  /// What the cards say about the items (position, played): a new value is a
  /// reason to publish the same items again.
  final String progressKey;

  Map<String, Object> toArguments() => {
    'server': server,
    'userId': userId,
    'authorization': authorization,
    'nextUpCutoffDays': nextUpCutoffDays,
    'hiddenSeries': hiddenSeries,
    'ids': ids,
  };

  @override
  bool operator ==(Object other) =>
      other is WatchNextPublish &&
      other.server == server &&
      other.userId == userId &&
      other.authorization == authorization &&
      other.nextUpCutoffDays == nextUpCutoffDays &&
      listEquals(other.hiddenSeries, hiddenSeries) &&
      listEquals(other.ids, ids) &&
      other.progressKey == progressKey;

  @override
  int get hashCode => Object.hash(server, userId, Object.hashAll(ids), progressKey);
}

/// In the app's own log: the launcher's row is out of sight from the app, and
/// a row that stays empty said nothing anywhere a release build keeps.
final _log = Logger('WatchNext');

const _videoKinds = {BaseItemKind.movie, BaseItemKind.episode, BaseItemKind.video, BaseItemKind.musicvideo};

/// The shows the user hid from Next up and Continue watching, by id, sorted so
/// the same set is the same list. The hourly job asks the server itself, and
/// leaves these out as the app's rows do.
List<String> _hiddenSeriesIds(Ref ref) => ref.read(hiddenSeriesIdsProvider).toList()..sort();

/// The video items of the app's Continue row, in its order.
List<ItemBaseModel> _rowItems(HomeModel home) => home.continueWatching
    .where((item) => item is EpisodeModel || item is MovieModel || _videoKinds.contains(item.jellyType))
    .toList();

/// What the launcher row should show for this state of the app. Pure, so the
/// rules (no row while incognito, locked or signed out) can be tested.
WatchNextAction watchNextAction({
  required AccountModel? user,
  required bool incognito,
  required String? serverUrl,
  required String? authorization,
  required bool offline,
  bool playerOpen = false,
  required HomeModel home,
  required Duration nextUpCutoff,
  List<String> hiddenSeries = const [],
}) {
  if (user == null || incognito || serverUrl == null || serverUrl.isEmpty || authorization == null) {
    return const WatchNextClear();
  }
  // An account with a lock (PIN or password) is never on the row, locked
  // or not: the launcher shows it without the app being unlocked, so it
  // would show what the account watches to anyone with the remote.
  if (user.authMethod.shouldLock) return const WatchNextClear();
  // Last session's rows, rows still on their way, or rows built from the
  // downloads: the row keeps what it has until the server has answered.
  if (offline || !home.continueLoaded || home.fromSnapshot) return const WatchNextWait();
  // Nothing while something plays: its progress moves the rows every few
  // seconds, and the stop brings the rows the server settled on anyway.
  if (playerOpen) return const WatchNextWait();

  // The dashboard's rows have been through the same filter already; this
  // keeps the rule in one place for a row built before a show was hidden.
  final items = withoutHiddenSeries(_rowItems(home), hiddenSeries.toSet());
  return WatchNextPublish(
    server: serverUrl,
    userId: user.id,
    authorization: authorization,
    nextUpCutoffDays: nextUpCutoff.inDays,
    hiddenSeries: hiddenSeries,
    ids: [for (final item in items) item.id],
    progressKey: [for (final item in items) '${item.userData.playbackPositionTicks}:${item.userData.played}'].join(','),
  );
}

/// Whether this copy of the app looks after a launcher row at all: Android TV
/// and Google TV only. Phones, tablets and every other platform have none.
final watchNextSupportedProvider = Provider<bool>((ref) {
  if (kIsWeb || !Platform.isAndroid) return false;
  return ref.watch(argumentsStateProvider.select((value) => value.leanBackMode));
});

/// Keeps the Android TV launcher's Continue watching row in step with the
/// app's own Continue row. The dashboard refetches its rows on a refresh and
/// once a stop has been reported (playbackStoppedProvider), and moves
/// progress on the server's pushes; this follows those rows. The native side
/// (android/.../watchnext) publishes, serves the pictures and refreshes the
/// row hourly with the app closed.
final watchNextProvider = Provider<WatchNextSync>((ref) {
  final sync = WatchNextSync(ref);
  ref.onDispose(sync.dispose);
  return sync;
});

class WatchNextSync {
  WatchNextSync(this.ref, {MethodChannel? channel, this.settle = const Duration(seconds: 2)})
    : _channel = channel ?? const MethodChannel('uk.jentejan.chudder/watch_next') {
    if (!ref.read(watchNextSupportedProvider)) return;
    _start();
  }

  final Ref ref;
  final MethodChannel _channel;

  /// How long the app's rows have to stand still before the row follows them:
  /// a refresh rewrites them a few times in a row.
  final Duration settle;

  Timer? _timer;
  WatchNextAction? _sent;
  bool _disposed = false;

  /// Whether the device has a launcher row to look after; asked once.
  late final Future<bool> _available = _channel
      .invokeMethod<bool>('available')
      .then(
        (value) {
          if (value != true) _log.warning('The launcher\'s row is not there for this app');
          return value ?? false;
        },
        onError: (Object e) {
          _log.warning('Watch Next unavailable: $e');
          return false;
        },
      );

  void _start() {
    ref.listen(userProvider, (_, _) => _schedule());
    ref.listen(incognitoProvider, (_, _) => _schedule());
    ref.listen(serverUrlProvider, (_, _) => _schedule());
    ref.listen(connectivityStatusProvider, (_, _) => _schedule());
    ref.listen(dashboardProvider, (_, _) => _schedule());
    // A show put back changes what the hourly job leaves out, even when the
    // rows look the same until the server answers.
    ref.listen(hiddenSeriesIdsProvider, (_, _) => _schedule());
    ref.listen(isVideoPlayerRouteOpenProvider, (_, _) => _schedule());
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    _timer = Timer(settle, _apply);
  }

  WatchNextAction _currentAction() {
    final user = ref.read(userProvider);
    return watchNextAction(
      user: user,
      incognito: ref.read(incognitoProvider),
      serverUrl: ref.read(serverUrlProvider),
      authorization: user == null ? null : user.credentials.header(ref)['authorization'],
      offline: ref.read(connectivityStatusProvider) == ConnectionState.offline,
      playerOpen: ref.read(isVideoPlayerRouteOpenProvider),
      home: ref.read(dashboardProvider),
      nextUpCutoff:
          ref.read(clientSettingsProvider.select((value) => value.nextUpDateCutoff)) ?? const Duration(days: 28),
      hiddenSeries: _hiddenSeriesIds(ref),
    );
  }

  Future<void> _apply() async {
    if (_disposed || !await _available || _disposed) return;
    final action = _currentAction();
    if (action is WatchNextWait || action == _sent) return;
    _sent = action;
    try {
      switch (action) {
        case WatchNextPublish():
          _log.info('Row: ${action.ids.length} items');
          await _channel.invokeMethod('update', action.toArguments());
        case WatchNextClear():
          _log.info('Row cleared (signed out, incognito or a locked account)');
          await _channel.invokeMethod('clear');
        case WatchNextWait():
          break;
      }
    } catch (e) {
      _sent = null;
      _log.warning('Watch Next not updated: $e');
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }
}
