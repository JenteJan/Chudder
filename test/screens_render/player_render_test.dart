// The player: full screen with its controls up (paused), the floating window
// over a details page, and the mini player bar over a details page. On a
// phone held upright also a film on its own (the list under the picture is
// what is like it) and a film with a queue behind it.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/picture_size_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/video_player_options_sheet.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/screens/details_screens/movie_detail_screen.dart';
import 'package:chudder/screens/video_player/components/player_side_panel.dart';
import 'package:chudder/screens/video_player/components/video_player_queue.dart';
import 'package:chudder/screens/video_player/components/video_player_related.dart';
import 'package:chudder/screens/video_player/video_player.dart';
import 'package:chudder/screens/video_player/video_player_controls.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/widgets/syncplay/syncplay_button.dart';
import 'package:chudder/screens/video_player/video_player_route.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_player_bar.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_video_window.dart';

import 'harness/screen_app.dart';

/// An episode of The Night Ferry, paused 18 minutes in, with the rest of its
/// season queued.
List<Override> _playing(ScreenRender r, VideoPlayerState state) => [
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
  mediaPlaybackProvider.overrideWith(
    (ref) => MediaPlaybackModel(
      state: state,
      playing: false,
      position: const Duration(minutes: 18, seconds: 24),
      duration: const Duration(minutes: 47),
      buffer: const Duration(minutes: 21),
    ),
  ),
];

/// The Lantern Keeper, paused 18 minutes in, with [queued] more films lined up
/// after it.
List<Override> _playingFilm(ScreenRender r, {int queued = 0}) => [
  playBackModel.overrideWith((ref) {
    final films = [for (var i = 0; i <= queued; i++) ItemBaseModel.fromBaseDto(r.cat.get('movie-$i'), ref)];
    return DirectPlaybackModel(
      item: films.first,
      media: const Media(url: 'film'),
      mediaStreams: films.first.streamModel ?? MediaStreamsModel(versionStreams: const []),
      queue: films,
    );
  }),
  mediaPlaybackProvider.overrideWith(
    (ref) => MediaPlaybackModel(
      state: VideoPlayerState.fullScreen,
      playing: false,
      position: const Duration(minutes: 18, seconds: 24),
      duration: const Duration(minutes: 128),
      buffer: const Duration(minutes: 21),
    ),
  ),
];

Future<void> _openPlayer(ScreenRender r, String path, List<Override> overrides) async {
  await r.open(path, overrides: overrides);
  r.container.read(isVideoPlayerRouteOpenProvider.notifier).state = true;
  r.router.navigatorKey.currentState!.push(VideoPlayerRoute());
  await r.settle(rounds: 16);
  expect(find.byType(VideoPlayer), findsOneWidget);
}

final _refProvider = Provider<Ref>((ref) => ref);

void main() {
  // A television opens the player page before the film is loaded: artwork
  // and a spinner, no controls over nothing, and the page must not close
  // itself as an empty player while the load takes its time.
  renderScreen('player_opening', sizes: [ScreenSize.tv], (r) async {
    await r.open('/details?id=movie-0');
    final film = ItemBaseModel.fromBaseDto(r.cat.get('movie-0'), r.container.read(_refProvider));
    r.container.read(playerOpeningProvider.notifier).state = PlayerOpening(film);
    r.router.navigatorKey.currentState!.push(VideoPlayerRoute());
    await r.settle(rounds: 16);
    expect(find.byType(VideoPlayer), findsOneWidget);
    expect(find.byType(LookSpinner), findsOneWidget, reason: 'nothing says it is loading');
    expect(find.byType(DesktopControls), findsNothing, reason: 'controls over a film that is not there');
    await r.capture('player_opening');

    await r.tester.pump(const Duration(seconds: 3));
    expect(find.byType(VideoPlayer), findsOneWidget, reason: 'it closed itself while loading');

    // The film fails to come: the opening ends, and the page goes.
    r.container.read(playerOpeningProvider.notifier).state = null;
    r.container
        .read(mediaPlaybackProvider.notifier)
        .update((state) => state.copyWith(state: VideoPlayerState.disposed));
    await r.tester.pump(const Duration(seconds: 2));
    await r.settle(rounds: 8);
    expect(find.byType(VideoPlayer), findsNothing, reason: 'an empty player left up');
  });

  renderScreen('player_full', (r) async {
    await r.open('/details?id=ep-0-2-3', overrides: [..._playing(r, VideoPlayerState.fullScreen)]);
    r.container.read(isVideoPlayerRouteOpenProvider.notifier).state = true;
    r.router.navigatorKey.currentState!.push(VideoPlayerRoute());
    await r.settle(rounds: 16);
    expect(find.byType(VideoPlayer), findsOneWidget);
    await r.capture('player_full');
  });

  renderScreen('player_portrait_film', sizes: [ScreenSize.phone], (r) async {
    await _openPlayer(r, '/details?id=movie-0', _playingFilm(r));
    expect(find.byType(PlayerRelatedInline), findsOneWidget);
    await r.capture('player_portrait_film');
  });

  // An ultrawide film (the catalogue's are 2.39:1) is letterboxed in a 16:9
  // band; a pinch on the picture fills the band, a pinch back letterboxes it.
  // For this film only: the setting stays, and the next film starts from it.
  renderScreen('player_portrait_pinch', sizes: [ScreenSize.phone], (r) async {
    await _openPlayer(r, '/details?id=movie-0', _playingFilm(r));
    bool? filled() => r.container.read(pictureFilledProvider);
    expect(filled(), isNull);
    final width = r.size.size.width;
    final centre = Offset(width / 2, MediaQuery.paddingOf(r.tester.element(find.byType(VideoPlayer))).top + width * 9 / 32);
    Future<void> pinch(double from, double to) async {
      final a = await r.tester.startGesture(centre - Offset(from, 0), pointer: 7);
      final b = await r.tester.startGesture(centre + Offset(from, 0), pointer: 8);
      await r.tester.pump();
      for (var i = 1; i <= 6; i++) {
        final d = from + (to - from) * i / 6;
        await a.moveTo(centre - Offset(d, 0));
        await b.moveTo(centre + Offset(d, 0));
        await r.tester.pump(const Duration(milliseconds: 16));
      }
      await a.up();
      await b.up();
      await r.settle(rounds: 4);
    }

    await pinch(40, 120);
    expect(filled(), isTrue, reason: 'pinching out fills the band');
    await r.capture('player_portrait_pinched');
    await pinch(120, 40);
    expect(filled(), isFalse, reason: 'pinching in letterboxes it again');
    await pinch(40, 120);
    expect(filled(), isTrue);
    expect(r.container.read(videoPlayerSettingsProvider).pictureSize, isNull, reason: 'the setting stays');
    final next = ItemBaseModel.fromBaseDto(r.cat.get('movie-1'), r.container.read(_refProvider));
    r.container.read(playBackModel.notifier).state = DirectPlaybackModel(
      item: next,
      media: const Media(url: 'next'),
      mediaStreams: next.streamModel ?? MediaStreamsModel(versionStreams: const []),
      queue: [next],
    );
    await r.settle(rounds: 4);
    expect(filled(), isNull, reason: 'the next film starts from the setting');
  });

  // The menu and the picture size picker.
  renderScreen('player_picture_size', sizes: [ScreenSize.phone, ScreenSize.tablet, ScreenSize.desktop, ScreenSize.tv], (
    r,
  ) async {
    await _openPlayer(r, '/details?id=movie-0', _playingFilm(r));
    final controls = r.tester.element(find.byType(DesktopControls));
    unawaited(showVideoPlayerOptions(controls));
    await r.settle(rounds: 16);
    expect(find.text('Picture size'), findsOneWidget);
    // (The television here is an Android device not told it is one.)
    expect(find.text('Use the camera area'), r.size.isDesktop ? findsNothing : findsOneWidget);
    await r.capture('player_options');
    r.router.navigatorKey.currentState!.pop();
    await r.settle(rounds: 8);
    unawaited(showPictureSizePicker(controls));
    await r.settle(rounds: 16);
    expect(find.byType(LookChoiceRow), findsNWidgets(4));
    await r.capture('player_picture_size');
    r.router.navigatorKey.currentState!.pop();
    await r.settle(rounds: 8);
  });

  renderScreen('player_portrait_queue', sizes: [ScreenSize.phone], (r) async {
    await _openPlayer(r, '/details?id=movie-0', _playingFilm(r, queued: 4));
    expect(find.byType(PlayerQueueInline), findsOneWidget);
    await r.capture('player_portrait_queue');
  });

  // A side panel over the player on a television: the controls it covers are
  // not drawn through its see-through pane (the SyncPlay button showed under
  // the panel's own header buttons); those beside it still are.
  renderScreen('player_side_panel', sizes: [ScreenSize.tv], (r) async {
    await _openPlayer(r, '/details?id=movie-0', _playingFilm(r, queued: 4));
    final queue = r.container.read(playBackModel)!.queue;
    unawaited(showFullScreenItemQueue(r.tester.element(find.byType(DesktopControls)), items: queue));
    await r.settle(rounds: 16);
    await r.capture('player_side_panel');
    // The panel's own cut, not the clips inside the controls.
    final cut = find.descendant(
      of: find.byType(UncoveredByPlayerPanel),
      matching: find.byWidgetPredicate((widget) => widget is ClipRect && widget.clipper is UncoveredClipper),
    );
    final clip = r.tester.renderObject<RenderClipRect>(cut.first);
    final drawn = clip.clipper!.getClip(clip.size);
    expect(drawn.contains(r.tester.getCenter(find.byType(SyncPlayButton).first)), isFalse,
        reason: 'the SyncPlay button under the panel is drawn through it');
    expect(drawn.contains(r.tester.getCenter(find.byTooltip('Subtitles').first)), isTrue,
        reason: 'the controls beside the panel stay');
    r.router.navigatorKey.currentState!.pop();
    await r.settle(rounds: 8);
    expect(cut, findsNothing, reason: 'the controls are whole again once it closes');
  });

  // A remote cannot drag a window, so the television keeps the bar instead.
  renderScreen('player_window', sizes: [ScreenSize.phone, ScreenSize.tablet, ScreenSize.desktop], (r) async {
    // On the Home tab's own stack, as a film opened from Home is: a page
    // linked to straight (/details) covers Home and its bar, with no room
    // kept for the bar.
    await r.open(
      '/dashboard/details?id=movie-0',
      overrides: [
        ..._playing(r, VideoPlayerState.minimized),
        floatingVideoWindowOverrideProvider.overrideWith((ref) => true),
      ],
    );
    await r.capture('player_window');
    expect(find.byType(FloatingVideoWindow).evaluate().isNotEmpty || r.size == ScreenSize.phone, isTrue);
    // A tap brings its controls up on touch; a pointer has them on hover.
    final window = find.byType(FloatingVideoWindow);
    if (window.evaluate().isNotEmpty && !r.size.isDesktop) {
      final box = find.descendant(of: window, matching: find.byType(MouseRegion)).first;
      await r.tester.tapAt(r.tester.getCenter(box));
      await r.settle(rounds: 3);
      await r.capture('player_window_controls');
    }
  });

  renderScreen('player_bar', (r) async {
    // On the Home tab's own stack, as a film opened from Home is: a page
    // linked to straight (/details) covers Home and its bar, with no room
    // kept for the bar.
    await r.open(
      '/dashboard/details?id=movie-0',
      overrides: [
        ..._playing(r, VideoPlayerState.minimized),
        floatingVideoWindowOverrideProvider.overrideWith((ref) => false),
      ],
    );
    expect(find.byType(FloatingPlayerBar), findsWidgets);
    await r.capture('player_bar');
    // The end of the page: the last of it must clear the bar.
    await r.scroll(20000);
    await r.scroll(20000);
    await r.capture('player_bar_end');
  });

  // A page linked to straight (/details) is on the root stack, over Home: the
  // bar floats over it from the overlay above the router, and the page must
  // still keep its end clear of it.
  renderScreen('player_bar_root', (r) async {
    await r.open(
      '/details?id=movie-0',
      overrides: [
        ..._playing(r, VideoPlayerState.minimized),
        floatingVideoWindowOverrideProvider.overrideWith((ref) => false),
      ],
    );
    expect(find.byType(FloatingPlayerBar), findsWidgets);
    await r.scroll(20000);
    await r.scroll(20000);
    await r.capture('player_bar_root_end');
    final bar = r.tester.getRect(find.byType(FloatingPlayerBar).last);
    final page = MediaQuery.paddingOf(r.tester.element(find.byType(MovieDetailScreen)));
    expect(page.bottom, greaterThanOrEqualTo(bar.height), reason: 'the page leaves the bar its room');
  });
}
