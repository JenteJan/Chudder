// The mini bar and the cast remote, by remote. A d-pad never gets the
// floating window (it cannot be dragged), so the bar is what a TV shows.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/cast_remote_layout.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/video_volume_slider.dart';
import 'package:chudder/widgets/navigation_scaffold/components/shared/player_bar_shared.dart';
import 'package:chudder/widgets/navigation_scaffold/components/video_player_bar_content.dart';
import 'package:chudder/widgets/shared/item_actions.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

EpisodeModel _episode(int episode) => EpisodeModel(
  seriesName: 'Show',
  season: 1,
  episode: episode,
  episodeEnd: null,
  name: 'Episode $episode',
  id: 'show-1-$episode',
  overview: const OverviewModel(),
  parentId: 'show',
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: const UserData(),
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
  canDownload: null,
  canDelete: null,
);

void _focusInside(WidgetTester tester, Finder finder) {
  final focus = find.descendant(of: finder, matching: find.byType(Focus)).first;
  tester.widget<Focus>(focus).focusNode?.requestFocus();
}

void main() {
  // The middle episode of three, and the first and last: there one arrow of
  // the pair is disabled, and the remote passes over it.
  for (final (width, volumeFixed, playingIndex) in [
    (1920.0, false, 1),
    (700.0, false, 1),
    (1920.0, true, 1),
    (1920.0, false, 0),
    (1920.0, false, 2),
  ]) {
    final which = switch (playingIndex) {
      0 => ', on the first episode',
      2 => ', on the last episode',
      _ => '',
    };
    testWidgets('the mini bar at $width${volumeFixed ? ', casting to a fixed-volume TV' : ''}$which: every control, '
        'the ⋯ included, by remote', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final episodes = [for (var e = 1; e <= 3; e++) _episode(e)];
      final PlaybackModel playing = DirectPlaybackModel(
        item: episodes[playingIndex],
        media: const Media(url: 'episode'),
        queue: episodes,
      );
      await pumpDpad(
        tester,
        size: Size(width, 600),
        overrides: [
          ...playerFakes,
          sharedPreferencesProvider.overrideWithValue(preferences),
          playBackModel.overrideWith((ref) => playing),
          if (volumeFixed) castVolumeFixedProvider.overrideWithValue(true),
          mediaPlaybackProvider.overrideWith(
            (ref) => MediaPlaybackModel(
              state: VideoPlayerState.minimized,
              playing: true,
              position: const Duration(minutes: 3),
              duration: const Duration(minutes: 22),
            ),
          ),
        ],
        child: Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            height: 105,
            child: LayoutBuilder(
              builder: (context, constraints) => VideoFloatingPlayerBarContent(
                key: const Key('bar'),
                constraints: constraints,
                item: episodes[playingIndex],
                itemActions: [
                  ItemActionButton(label: const Text('Favourite'), icon: const Icon(Icons.favorite), action: () {}),
                  ItemActionButton(label: const Text('Stop'), icon: const Icon(Icons.close), action: () {}),
                ],
                showExpandButton: false,
                onShowExpandButton: (_) {},
                openFullScreenPlayer: () {},
              ),
            ),
          ),
        ),
      );
      _focusInside(tester, find.byType(PlayerPlayButton));
      await tester.pump();

      final walk = await walkDpad(tester);
      walk.expectAllReachable(within: find.byType(VideoPlayerBarControls));
      if (width < 1000) expect(find.byType(MinimizedOverflowButton), findsOneWidget);
      // No volume button for a television whose volume is fixed, folded away
      // or not.
      expect(find.byType(VideoVolumeSlider), volumeFixed ? findsNothing : findsOneWidget);
      // Both arrows stand (where there is room for them), so play stays in
      // the middle; the one with nothing behind it takes no focus.
      if (width >= 1000) expect(find.byType(MinimizedStepButton), findsNWidgets(2));
      if (playingIndex != 1) {
        final disabled = find.byWidgetPredicate(
          (widget) => widget is MinimizedStepButton && widget.next == (playingIndex == 2),
        );
        final nodes = find
            .descendant(of: disabled, matching: find.byType(Focus))
            .evaluate()
            .map((element) => (element.widget as Focus).focusNode)
            .nonNulls;
        expect(nodes.where((node) => node.canRequestFocus), isEmpty);
      }
    });
  }

  // Upright, on its side, and upright on a small phone at a large text size,
  // where the setting buttons go onto two lines.
  for (final (upright, largeText) in [(true, false), (false, false), (true, true)]) {
    testWidgets(
        'the cast remote ${upright ? 'upright' : 'on its side'}${largeText ? ', large text' : ''}: '
        '${largeText ? 'two lines' : 'one row'} of buttons, all reachable', (tester) async {
      final size = largeText ? const Size(360, 780) : (upright ? const Size(400, 860) : const Size(1280, 720));
      // The remote's own glyphs: one subtitle glyph for every button made
      // the fixture's row read as five of the same thing.
      Widget value(String label, Widget icon, String? shown) => PlayerValueButton(
        icon: icon,
        label: label,
        value: shown,
        stacked: upright,
        onPressed: () {},
      );
      await pumpDpad(
        tester,
        size: size,
        overrides: playerFakes,
        child: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(largeText ? 1.6 : 1)),
            child: CastRemoteLayout(
              deviceName: 'Living room TV',
              title: 'Episode 2',
              subtitle: 'Show · S1 E2',
              progress: const SizedBox(height: 20),
              transport: [
                const MinimizedSeekButton(forward: false),
                PlayerPlayButton(playing: false, onPressed: () {}, autofocus: true),
                const MinimizedSeekButton(forward: true),
              ],
              trackButtons: [
                value('Subtitles', const Icon(IconsaxPlusLinear.subtitle), 'Off'),
                value('Audio', const Icon(IconsaxPlusLinear.audio_square), 'English'),
                value('Quality', const Icon(IconsaxPlusLinear.speedometer), 'Auto'),
                value('Queue', const PlayerGlyph.queue(), upright ? 'Queue' : null),
                value('More', const PlayerGlyph.more(), upright ? 'More' : null),
              ],
              volume: null,
              onMinimize: () {},
              onDevice: () {},
            ),
          ),
        ),
      );
      // The device is a plain icon and name now, not a chip.
      expect(find.byType(ActionChip), findsNothing);
      expect(find.text('Living room TV'), findsOneWidget);

      // The icons on one line (two at a large text size), whether a button has
      // a value or not.
      final tops = {
        for (final label in ['Subtitles', 'Audio', 'Quality', 'Queue', 'More'])
          tester.getTopLeft(find.byTooltip(label)).dy,
      };
      expect(tops, hasLength(largeText ? 2 : 1));

      final walk = await walkDpad(tester);
      walk.expectAllReachable(within: find.byType(CastRemoteLayout));

      if (largeText) {
        // Down from the first line lands on the second.
        final lines = tops.toList()..sort();
        focusNodeIn(find.descendant(of: find.byTooltip('Subtitles'), matching: find.byType(Focus)).first)
            .requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        final focused = FocusManager.instance.primaryFocus!.rect;
        expect(focused.top, greaterThanOrEqualTo(lines.last - 8), reason: 'on the second line');
      }
    });
  }
}
