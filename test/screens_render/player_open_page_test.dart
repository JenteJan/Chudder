// A page opened from the full-screen player: the show of the episode playing,
// its details, a related film, an item's page from the sheet over the
// episodes panel. The player gets out of the way first - stopped on a
// television, as Back does there, and in the small player elsewhere - and
// the page lands on the tab's stack, on top, with the remote on it. Back
// goes to the page the player was opened from.
//
// On a television "Open show" in the player's menu left the player up: its
// way out was handed the bar's context, gone once the menu's panel covered
// the bar, and the push went on the tab's stack underneath the player.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/details_screens/movie_detail_screen.dart';
import 'package:chudder/screens/details_screens/show_detail_screen.dart';
import 'package:chudder/screens/video_player/components/player_side_panel.dart';
import 'package:chudder/screens/video_player/components/video_player_related.dart';
import 'package:chudder/screens/video_player/video_player.dart';
import 'package:chudder/screens/video_player/video_player_route.dart';

import 'harness/screen_app.dart';

/// An episode of the first show playing, its season queued behind it.
List<Override> _episode(ScreenRender r) => [
  playBackModel.overrideWith((ref) {
    final episodes = [
      for (var e = 1; e <= 8; e++) ItemBaseModel.fromBaseDto(r.cat.get('ep-0-2-$e'), ref) as EpisodeModel,
    ];
    final item = episodes[2];
    return DirectPlaybackModel(
      item: item,
      media: const Media(url: 'film'),
      mediaStreams: item.mediaStreams,
      queue: episodes,
    );
  }),
  _fullScreen(const Duration(minutes: 47)),
];

/// A film playing on its own: the phone held upright lists what is like it.
List<Override> _film(ScreenRender r) => [
  playBackModel.overrideWith((ref) {
    final film = ItemBaseModel.fromBaseDto(r.cat.get('movie-0'), ref);
    return DirectPlaybackModel(
      item: film,
      media: const Media(url: 'film'),
      mediaStreams: film.streamModel ?? MediaStreamsModel(versionStreams: const []),
      queue: [film],
    );
  }),
  _fullScreen(const Duration(minutes: 128)),
];

Override _fullScreen(Duration duration) => mediaPlaybackProvider.overrideWith(
  (ref) => MediaPlaybackModel(
    state: VideoPlayerState.fullScreen,
    playing: false,
    position: const Duration(minutes: 18),
    duration: duration,
    buffer: const Duration(minutes: 21),
  ),
);

/// Home's first tab, a film's page opened from it, and the player over that.
Future<void> _playFrom(ScreenRender r, String page, List<Override> playing) async {
  await r.open('/', overrides: playing);
  await r.push(DetailsRoute(id: page));
  r.container.read(isVideoPlayerRouteOpenProvider.notifier).state = true;
  r.router.navigatorKey.currentState!.push(VideoPlayerRoute());
  await r.settle(rounds: 16);
  expect(find.byType(VideoPlayer), findsOneWidget);
}

/// Opens the player's ⋯ menu and picks [row].
Future<void> _fromMenu(ScreenRender r, String row) async {
  await r.tester.tap(find.byTooltip('Options').last);
  await r.settle(rounds: 8);
  await r.tester.tap(find.text(row).last, warnIfMissed: false);
  await r.settle(rounds: 16);
}

List<String> _tabStack(ScreenRender r) => [
  for (final page in (r.router.topMostRouter() as dynamic).stack as List) '${page.name}:${page.routeData.args?.id}',
];

bool _holds(Finder target) {
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null) return false;
  return find.descendant(of: target, matching: find.byWidget(focused.widget)).evaluate().isNotEmpty;
}

/// The player is out of the way as this platform leaves it, and [page] is on
/// top of the tab's stack, above the page the player was opened from.
void _expectLeftFor(ScreenRender r, String page, {required String from}) {
  expect(find.byType(VideoPlayer), findsNothing, reason: 'the player is still up');
  expect(r.container.read(isVideoPlayerRouteOpenProvider), isFalse);
  expect(
    r.container.read(mediaPlaybackProvider).state,
    r.size.isTv ? VideoPlayerState.disposed : VideoPlayerState.minimized,
    reason: r.size.isTv ? 'a television stops the film, as Back does' : 'the film goes on in the small player',
  );
  expect(_tabStack(r), ['DashboardRoute:null', 'DetailsRoute:$from', 'DetailsRoute:$page']);
}

/// Back from the page opened from the player: the page the player was opened
/// from, and the remote on it.
Future<void> _back(ScreenRender r, {required String to, required Finder page}) async {
  // The remote's back, as Android hands it over: the system's back.
  await r.tester.binding.handlePopRoute();
  await r.settle(rounds: 8);
  expect(_tabStack(r), ['DashboardRoute:null', 'DetailsRoute:$to']);
  expect(find.byType(VideoPlayer), findsNothing, reason: 'back went into the player');
  if (r.size.isTv) expect(_holds(page), isTrue, reason: 'the remote is at ${FocusManager.instance.primaryFocus}');
}

void main() {
  for (final (row, page) in [('Open show', 'show-0'), ('Show details', 'show-0')]) {
    renderScreen('player_menu_${row.toLowerCase().replaceAll(' ', '_')}', sizes: [ScreenSize.tv, ScreenSize.desktop], (
      r,
    ) async {
      await _playFrom(r, 'movie-0', _episode(r));
      await _fromMenu(r, row);
      _expectLeftFor(r, page, from: 'movie-0');
      if (r.size.isTv) {
        expect(
          _holds(find.byType(ShowDetailScreen)),
          isTrue,
          reason: 'the remote is at ${FocusManager.instance.primaryFocus}',
        );
      }
      await _back(r, to: 'movie-0', page: find.byType(MovieDetailScreen));
    });
  }

  // Not through the menu: the item's sheet over the episodes panel, whose
  // "Open show" is the one every item sheet has. The panel and the sheet go
  // with the player.
  renderScreen('player_episodes_sheet_open_show', sizes: [ScreenSize.tv, ScreenSize.desktop], (r) async {
    await _playFrom(r, 'movie-0', _episode(r));
    await r.tester.tap(find.byTooltip('Episodes').last);
    await r.settle(rounds: 8);
    await r.tester.longPress(find.textContaining('Fog Bell').last, warnIfMissed: false);
    await r.settle(rounds: 8);
    await r.tester.tap(find.text('Open show').last, warnIfMissed: false);
    await r.settle(rounds: 16);
    _expectLeftFor(r, 'show-0', from: 'movie-0');
    expect(find.byType(PlayerSidePanel), findsNothing, reason: 'the episodes panel stayed up');
    if (r.size.isTv) {
      expect(
        _holds(find.byType(ShowDetailScreen)),
        isTrue,
        reason: 'the remote is at ${FocusManager.instance.primaryFocus}',
      );
    }
    await _back(r, to: 'movie-0', page: find.byType(MovieDetailScreen));
  });

  // A phone held upright: a film from the list under the picture.
  renderScreen('player_related_open', sizes: [ScreenSize.phone], (r) async {
    await _playFrom(r, 'ep-0-2-3', _film(r));
    final related = find.descendant(of: find.byType(PlayerRelatedInline), matching: find.byType(InkWell));
    expect(related, findsWidgets);
    await r.tester.tap(related.first, warnIfMissed: false);
    await r.settle(rounds: 16);
    expect(find.byType(VideoPlayer), findsNothing, reason: 'the player is still up');
    expect(r.container.read(mediaPlaybackProvider).state, VideoPlayerState.minimized);
    final stack = _tabStack(r);
    expect(stack.take(2), ['DashboardRoute:null', 'DetailsRoute:ep-0-2-3']);
    expect(stack, hasLength(3));
  });

  // The common way to the show's page from its episode: Dashboard, the show,
  // an episode played from it. "Open show" goes back to that page, as Back
  // does - no second copy pushed and built over it.
  renderScreen('player_menu_open_show_back_to_its_page', sizes: [ScreenSize.tv, ScreenSize.desktop], (r) async {
    await _playFrom(r, 'show-0', _episode(r));
    final pageBefore = find.byType(ShowDetailScreen, skipOffstage: false).evaluate().single;
    await _fromMenu(r, 'Open show');
    expect(find.byType(VideoPlayer), findsNothing, reason: 'the player is still up');
    expect(_tabStack(r), ['DashboardRoute:null', 'DetailsRoute:show-0'], reason: 'a second show page was pushed');
    expect(find.byType(ShowDetailScreen), findsOneWidget);
    expect(find.byType(ShowDetailScreen).evaluate().single, same(pageBefore), reason: 'the page was built again');
    expect(
      r.container.read(mediaPlaybackProvider).state,
      r.size.isTv ? VideoPlayerState.disposed : VideoPlayerState.minimized,
      reason: r.size.isTv ? 'a television stops the film, as Back does' : 'the film goes on in the small player',
    );
    expect(r.container.read(isVideoPlayerRouteOpenProvider), isFalse);
    if (r.size.isTv) {
      expect(
        _holds(find.byType(ShowDetailScreen)),
        isTrue,
        reason: 'the remote is at ${FocusManager.instance.primaryFocus}',
      );
    }
  });

  // The show's page deeper in the stack: the pages over it go with the
  // player, without a transition of their own, and nothing is pushed.
  renderScreen('player_menu_open_show_back_past_pages_over_it', sizes: [ScreenSize.tv], (r) async {
    await r.open('/', overrides: _episode(r));
    await r.push(DetailsRoute(id: 'show-0'));
    await r.push(DetailsRoute(id: 'movie-0'));
    r.container.read(isVideoPlayerRouteOpenProvider.notifier).state = true;
    r.router.navigatorKey.currentState!.push(VideoPlayerRoute());
    await r.settle(rounds: 16);
    await _fromMenu(r, 'Open show');
    expect(find.byType(VideoPlayer), findsNothing, reason: 'the player is still up');
    expect(_tabStack(r), ['DashboardRoute:null', 'DetailsRoute:show-0']);
    expect(r.container.read(mediaPlaybackProvider).state, VideoPlayerState.disposed);
    expect(
      _holds(find.byType(ShowDetailScreen)),
      isTrue,
      reason: 'the remote is at ${FocusManager.instance.primaryFocus}',
    );
  });

  // The same through an episode's sheet over the episodes panel: its "Open
  // show" is a plain push, which the router's guard turns back to the page.
  renderScreen('player_episodes_sheet_open_show_back_to_its_page', sizes: [ScreenSize.tv], (r) async {
    await _playFrom(r, 'show-0', _episode(r));
    await r.tester.tap(find.byTooltip('Episodes').last);
    await r.settle(rounds: 8);
    await r.tester.longPress(find.textContaining('Fog Bell').last, warnIfMissed: false);
    await r.settle(rounds: 8);
    await r.tester.tap(find.text('Open show').last, warnIfMissed: false);
    await r.settle(rounds: 16);
    expect(find.byType(VideoPlayer), findsNothing, reason: 'the player is still up');
    expect(find.byType(PlayerSidePanel), findsNothing, reason: 'the episodes panel stayed up');
    expect(_tabStack(r), ['DashboardRoute:null', 'DetailsRoute:show-0']);
    expect(r.container.read(mediaPlaybackProvider).state, VideoPlayerState.disposed);
    expect(
      _holds(find.byType(ShowDetailScreen)),
      isTrue,
      reason: 'the remote is at ${FocusManager.instance.primaryFocus}',
    );
  });

  // How long each way takes to the show's page, in frames: until the page is
  // on top with the remote on it, and until nothing moves any more. Back is
  // the yardstick.
  for (final (way, started) in [('back', 'show-0'), ('open show over its page', 'show-0'), ('open show', 'movie-0')]) {
    renderScreen('player_to_show_frames_${way.replaceAll(' ', '_')}', sizes: [ScreenSize.tv], (r) async {
      await _playFrom(r, started, _episode(r));
      if (way == 'back') {
        await r.tester.binding.handlePopRoute();
      } else {
        await r.tester.tap(find.byTooltip('Options').last);
        await r.settle(rounds: 8);
        await r.tester.tap(find.text('Open show').last, warnIfMissed: false);
      }
      final clock = Stopwatch()..start();
      int? focused, playerGone;
      for (var frame = 0; frame < 120 && (focused == null || playerGone == null); frame++) {
        if (focused == null && _tabStack(r).last == 'DetailsRoute:show-0' && _holds(find.byType(ShowDetailScreen))) {
          focused = frame;
        }
        if (playerGone == null && find.byType(VideoPlayer).evaluate().isEmpty) playerGone = frame;
        await r.tester.pump(const Duration(milliseconds: 16));
      }
      clock.stop();
      // ignore: avoid_print
      print(
        'FRAMES $way: the show on top with the remote at frame $focused, the player gone at frame $playerGone, '
        '${clock.elapsedMilliseconds} ms of test time',
      );
      expect(focused, isNotNull);
    });
  }
}
