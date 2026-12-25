// The show's page after the player closes, and after an episode's menu: it
// takes in what was played or marked without loading itself again, the remote
// stays where it was, and a menu closed without a choice asks for nothing.
// With something cast, or the socket down, it loads itself again as ever.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/video_stream_model.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/items/movies_details_provider.dart';
import 'package:chudder/providers/items/series_details_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/screens/details_screens/collection_detail_screen.dart';
import 'package:chudder/screens/details_screens/components/item_toggle_buttons.dart';
import 'package:chudder/screens/details_screens/movie_detail_screen.dart';
import 'package:chudder/screens/details_screens/show_detail_screen.dart';
import 'package:chudder/screens/shared/media/components/media_play_button.dart';
import 'package:chudder/screens/shared/media/episode_posters.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/util/action_site.dart';

import 'harness/screen_app.dart';

class _Cast extends CastNotifier {
  _Cast(super.ref, CastConnectionStatus status) {
    state = CastState(status: status);
  }
}

Override _cast(CastConnectionStatus status) => castProvider.overrideWith((ref) => _Cast(ref, status));

/// Plays nothing.
class _NoPlayback extends PlaybackModelHelper {
  _NoPlayback({required super.ref});

  @override
  Future<PlaybackModel?> createPlaybackModel(
    BuildContext? context,
    ItemBaseModel? item, {
    PlaybackModel? oldModel,
    List<ItemBaseModel>? libraryQueue,
    PlaybackQueueSource? queueSource,
    bool showPlaybackOptions = false,
    PlaybackType? forcedPlaybackType,
    Duration? startPosition,
    bool itemIsFresh = false,
    bool preferDownloaded = false,
    bool startAheadOfFullItem = false,
    bool openLiveStream = true,
  }) async => null;
}

const _page = '/details?id=show-0';

SeriesModel _show(ScreenRender r) => r.container.read(seriesDetailsProvider('show-0'))!;

EpisodeModel _episode(ScreenRender r, String id) => _show(r).availableEpisodes!.firstWhere((e) => e.id == id);

int _asked(ScreenRender r, String name) => r.cat.requests.where((request) => request.$1 == name).length;

/// By the page: Home asks for its own row as well.
int _nextUp(ScreenRender r) =>
    r.cat.requests.where((request) => request.$1 == 'showsNextUpGet' && request.$2[#seriesId] == 'show-0').length;

int _wholeShow(ScreenRender r) => _asked(r, 'showsSeriesIdEpisodesGet');

Future<void> _open(
  ScreenRender r, {
  bool socketUp = true,
  CastConnectionStatus cast = CastConnectionStatus.idle,
}) async {
  await r.open(
    _page,
    socketUp: socketUp,
    overrides: [_cast(cast), playbackModelHelper.overrideWith((ref) => _NoPlayback(ref: ref))],
  );
  await r.settle(rounds: 16);
  r.cat.requests.clear();
}

/// Plays [ids] one after the other over the page, and leaves the player. As a
/// cast ([heard] false) the app says nothing of what stopped.
Future<void> _playAndLeave(ScreenRender r, List<String> ids, {bool heard = true}) async {
  final site = ActionSite.of(r.tester.element(find.byType(MediaPlayButton, skipOffstage: false).first));
  final navigator = site.navigator;
  unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => const SizedBox())));
  await r.settle(rounds: 6);
  var minute = 0;
  for (final id in ids) {
    final at = DateTime.now().toUtc().add(Duration(minutes: ++minute));
    final item = r.cat.get(id);
    if (heard) {
      final reported = Completer<void>();
      r.container
          .read(userDataUpdatesProvider.notifier)
          .note(id, UserData(played: true, lastPlayed: at));
      r.container.read(playbackStoppedProvider.notifier).state = PlaybackStopped(_episode(r, id), reported.future);
      r.cat.save(
        item.copyWith(
          userData: UserItemDataDto(key: id, played: true, playedPercentage: 0, lastPlayedDate: at),
        ),
      );
      reported.complete();
    } else {
      r.cat.save(
        item.copyWith(
          userData: UserItemDataDto(key: id, played: true, playedPercentage: 0, lastPlayedDate: at),
        ),
      );
    }
    await r.settle(rounds: 2);
  }
  navigator.pop();
  unawaited(site.playerLeft());
  await r.settle(rounds: 16);
}

Finder _posterOf(String id) => find.byWidgetPredicate((w) => w is EpisodePoster && w.episode.id == id);

Future<void> _openMenu(ScreenRender r) async {
  expect(await r.scrollTo(find.byType(EpisodePoster)), isTrue);
  final poster = r.tester.widget<EpisodePoster>(find.byType(EpisodePoster).first);
  poster.onLongPress!();
  await r.settle(rounds: 6);
  expect(find.byType(ItemQuickToggles), findsOneWidget);
}

Future<void> _closeMenu(ScreenRender r) async {
  Navigator.of(r.tester.element(find.byType(ItemQuickToggles))).pop();
  await r.settle(rounds: 12);
}

void main() {
  renderScreen('show_page_after_playing', sizes: [ScreenSize.tv], (r) async {
    await _open(r);
    await _playAndLeave(r, ['ep-0-2-4', 'ep-0-2-5', 'ep-0-2-6']);
    expect(_wholeShow(r), 0, reason: 'the whole show again');
    expect(_asked(r, 'showsSeriesIdSeasonsGet'), 0);
    for (final id in ['ep-0-2-4', 'ep-0-2-5', 'ep-0-2-6']) {
      expect(_episode(r, id).userData.played, isTrue, reason: id);
    }
    expect(_show(r).nextUp?.id, 'ep-0-2-7');
    final season = _show(r).seasons!.firstWhere((season) => season.season == 2);
    expect(season.userData.unPlayedItemCount, season.episodes.where((e) => !e.userData.played).length);
    // And on screen: the play button is on the one that comes next.
    final button = r.tester.widget<MediaPlayButton>(find.byType(MediaPlayButton, skipOffstage: false).first);
    expect(button.item?.id, 'ep-0-2-7');
  });

  renderScreen('show_page_after_a_cast', sizes: [ScreenSize.tv], (r) async {
    await _open(r, cast: CastConnectionStatus.connected);
    // The television played on; the app only learns of it from the server.
    await _playAndLeave(r, ['ep-0-2-4'], heard: false);
    expect(_wholeShow(r), 1, reason: 'the whole show, once');
    expect(_episode(r, 'ep-0-2-4').userData.played, isTrue);

    // Even when something was heard to stop here.
    r.cat.requests.clear();
    await _playAndLeave(r, ['ep-0-2-5']);
    expect(_wholeShow(r), 1);
    expect(_nextUp(r), 0, reason: 'asked for by itself while casting');

    // A way out of the player that refreshes nothing itself.
    r.cat.requests.clear();
    r.tester.widget<MediaPlayButton>(find.byType(MediaPlayButton, skipOffstage: false).first).onPressed!(false);
    await r.settle(rounds: 16);
    expect(_wholeShow(r), 1);
  });

  renderScreen('show_page_after_playing_unheard', sizes: [ScreenSize.tv], (r) async {
    // Nothing cast and nothing heard to stop: what was played is not known.
    await _open(r);
    await _playAndLeave(r, ['ep-0-2-4'], heard: false);
    expect(_wholeShow(r), 1);
    expect(_episode(r, 'ep-0-2-4').userData.played, isTrue);
  });

  renderScreen('show_page_after_playing_socket_down', sizes: [ScreenSize.tv], (r) async {
    await _open(r, socketUp: false);
    await _playAndLeave(r, ['ep-0-2-4']);
    expect(_wholeShow(r), 1);
    expect(_show(r).nextUp?.id, 'ep-0-2-5');
  });

  renderScreen('episode_menu_closed', sizes: [ScreenSize.tv], (r) async {
    await _open(r);
    await _openMenu(r);
    r.cat.requests.clear();
    await _closeMenu(r);
    expect(r.cat.requests.map((request) => request.$1), isEmpty);
  });

  renderScreen('episode_menu_marked', sizes: [ScreenSize.tv], (r) async {
    await _open(r);
    await _openMenu(r);
    final id = r.tester.widget<ItemQuickToggles>(find.byType(ItemQuickToggles)).item.id;
    final before = _episode(r, id).userData;
    r.cat.requests.clear();
    await r.tester.tap(find.descendant(of: find.byType(ItemQuickToggles), matching: find.text('Played')).first, warnIfMissed: false);
    await r.settle(rounds: 6);
    expect(_episode(r, id).userData.played, !before.played, reason: 'at once');
    await _closeMenu(r);
    expect(_wholeShow(r), 0);
    expect(_nextUp(r), 1);

    await _openMenu(r);
    r.cat.requests.clear();
    await r.tester.tap(find.descendant(of: find.byType(ItemQuickToggles), matching: find.text('Favorite')).first, warnIfMissed: false);
    await r.settle(rounds: 6);
    // An episode asks whether its show is meant.
    if (find.text('This episode').evaluate().isNotEmpty) {
      await r.tester.tap(find.text('This episode'), warnIfMissed: false);
      await r.settle(rounds: 6);
    }
    await _closeMenu(r);
    expect(_wholeShow(r), 0);
    expect(_nextUp(r), 0);
    expect(_episode(r, id).userData.isFavourite, !before.isFavourite);
  });

  renderScreen('season_marked', sizes: [ScreenSize.tv], (r) async {
    await _open(r);
    final season = _show(r).seasons!.last;
    unawaited(
      showItemActionsSheet(
        r.tester.element(find.byType(ShowEpisodeSection)),
        r.tester.element(find.byType(ShowDetailScreen)) as WidgetRef,
        season,
      ),
    );
    await r.settle(rounds: 6);
    await r.tester.tap(find.descendant(of: find.byType(ItemQuickToggles), matching: find.text('Played')).first, warnIfMissed: false);
    await r.settle(rounds: 6);
    await _closeMenu(r);
    expect(_wholeShow(r), 1, reason: 'its episodes changed too');
  });

  renderScreen('film_marked', sizes: [ScreenSize.tv], (r) async {
    await r.open('/details?id=movie-0', socketUp: true);
    await r.settle(rounds: 16);
    final before = r.container.read(movieDetailsProvider('movie-0'))!;
    final page = r.tester.element(find.byType(MediaPlayButton, skipOffstage: false).first);
    unawaited(showItemActionsSheet(page, r.tester.element(find.byType(MovieDetailScreen)) as WidgetRef, before));
    await r.settle(rounds: 6);
    r.cat.requests.clear();
    await r.tester.tap(
      find.descendant(of: find.byType(ItemQuickToggles), matching: find.text('Played')).first,
      warnIfMissed: false,
    );
    await r.settle(rounds: 6);
    await _closeMenu(r);
    expect(r.container.read(movieDetailsProvider('movie-0'))!.userData.played, !before.userData.played);
    expect(r.cat.requests.where((request) => request.$2[#itemId] == 'movie-0').map((request) => request.$1), [
      startsWith('userPlayedItemsItemId'),
    ]);
  });

  // What a collection lists, and in what order, can follow from the mark.
  renderScreen('collection_marked', sizes: [ScreenSize.tv], (r) async {
    await r.open('/details?id=boxset-0', socketUp: true);
    await r.settle(rounds: 16);
    final page = r.tester.element(find.byType(PosterWidget, skipOffstage: false).first);
    final film = ItemBaseModel.fromBaseDto(r.cat.get('movie-0'), null);
    unawaited(showItemActionsSheet(page, r.tester.element(find.byType(CollectionDetailScreen)) as WidgetRef, film));
    await r.settle(rounds: 6);
    await r.tester.tap(
      find.descendant(of: find.byType(ItemQuickToggles), matching: find.text('Played')).first,
      warnIfMissed: false,
    );
    await r.settle(rounds: 6);
    r.cat.requests.clear();
    await _closeMenu(r);
    expect(r.cat.requests.where((request) => request.$2[#parentId] == 'boxset-0'), isNotEmpty);
  });

  renderScreen('show_page_keeps_the_selection', sizes: [ScreenSize.tv], (r) async {
    await _open(r);
    final id = r.tester.widget<EpisodePoster>(find.byType(EpisodePoster).first).episode.id;
    await r.tester.ensureVisible(_posterOf(id));
    await r.settle(rounds: 4);
    Focus.of(r.tester.element(find.descendant(of: _posterOf(id), matching: find.byType(Image)).first)).requestFocus();
    await r.settle(rounds: 4);
    final focused = FocusManager.instance.primaryFocus;
    r.container.read(userDataUpdatesProvider.notifier).note(id, const UserData(played: true));
    await r.container.read(seriesDetailsProvider('show-0').notifier).refreshNextUp();
    await r.settle(rounds: 8);
    expect(FocusManager.instance.primaryFocus, same(focused));
    expect(find.descendant(of: _posterOf(id), matching: find.byWidget(focused!.context!.widget)), findsOneWidget);
    await r.tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await r.settle(rounds: 4);
    expect(FocusManager.instance.primaryFocus, isNot(same(focused)));
  });
}
