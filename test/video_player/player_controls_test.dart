// The full player's controls, laid out: the bottom bar at the widths where its
// left side used to run past its half (1000-1400 px), in every look, and how
// much of it a playing film rebuilds.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/pip_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/widgets/full_screen_helpers/full_screen_wrapper.dart';
import 'package:chudder/screens/video_player/components/portrait_player_layout.dart';
import 'package:chudder/screens/video_player/video_player_controls.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/poster_defaults.dart';

import '../dpad/dpad_fakes.dart';
import '../helpers/look_capture.dart';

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

/// Moves the position on as a playing film would.
void _tick(WidgetTester tester) {
  final container = ProviderScope.containerOf(tester.element(find.byType(DesktopControls)), listen: false);
  container
      .read(mediaPlaybackProvider.notifier)
      .update((state) => state.copyWith(position: state.position + const Duration(milliseconds: 250)));
}

AdaptiveLayoutModel _layout(Size size, InputDevice input) => AdaptiveLayoutModel(
      viewSize: size.width < 600 ? ViewSize.phone : (size.width >= 1920 ? ViewSize.desktop : ViewSize.tablet),
      layoutMode: size.width < 600 ? LayoutMode.single : LayoutMode.dual,
      inputDevice: input,
      platform: TargetPlatform.android,
      isDesktop: false,
      posterDefaults: const PosterDefaults(size: 350, ratio: 0.55),
      controller: const {},
      sideBarWidth: 0,
      topBarHeight: 0,
      statusBarHeight: 0,
    );

/// Takes the player down and lets its timers (the controls' fade) run out.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
}

Future<void> _pumpControls(
  WidgetTester tester, {
  required Size size,
  required ButtonLook look,
  InputDevice input = InputDevice.pointer,
  List<Override> extra = const [],
}) async {
  await loadLookCaptureFonts(tester);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final episodes = [for (var e = 1; e <= 3; e++) _episode(e)];
  // Long track names, as a release's own titles often are: they are what
  // ran the bar's left half past its share.
  final streams = MediaStreamsModel(
    defaultAudioStreamIndex: 1,
    defaultSubStreamIndex: 2,
    versionStreams: [
      VersionStreamModel(
        name: 'Version',
        index: 0,
        defaultAudioStreamIndex: 1,
        defaultSubStreamIndex: 2,
        videoStreams: const [],
        audioStreams: [
          AudioStreamModel(
            displayTitle: 'Commentary with the director and cast',
            name: '',
            codec: 'eac3',
            isDefault: true,
            isExternal: false,
            index: 1,
            language: '',
            channelLayout: '5.1',
            sampleRate: 48000,
            channels: 6,
            bitRate: null,
            bitDepth: null,
            profile: null,
            spatialFormat: null,
          ),
        ],
        subStreams: [
          SubStreamModel(
            name: '',
            id: 'sub',
            title: '',
            displayTitle: 'Signs and songs for the hard of hearing',
            language: '',
            codec: 'ass',
            isDefault: true,
            isExternal: false,
            index: 2,
          ),
        ],
      ),
    ],
  );
  final PlaybackModel playing = DirectPlaybackModel(
    item: episodes[1],
    media: const Media(url: 'episode'),
    queue: episodes,
    mediaStreams: streams,
  );
  final theme = FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot,
      look: look);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      ...playerFakes,
      sharedPreferencesProvider.overrideWithValue(preferences),
      pipStateProvider.overrideWith((ref) => Stream.value(false)),
      playBackModel.overrideWith((ref) => playing),
      mediaPlaybackProvider.overrideWith(
        (ref) => MediaPlaybackModel(
          state: VideoPlayerState.fullScreen,
          playing: true,
          position: const Duration(minutes: 3),
          duration: const Duration(minutes: 22),
        ),
      ),
      ...extra,
    ],
    child: AdaptiveLayout(
      data: _layout(size, input),
      child: MaterialApp(
        theme: theme,
        darkTheme: theme,
        themeMode: ThemeMode.dark,
        debugShowCheckedModeBanner: false,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(
          backgroundColor: Colors.black,
          body: PlayerControlsTheme(child: DesktopControls()),
        ),
      ),
    ),
  ));
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

/// The rectangle the bar's clip leaves [element] to show in.
Rect _clipOf(Element element) {
  RenderObject? object = element.renderObject;
  while (object != null && object is! RenderClipRect) {
    object = object.parent;
  }
  final clip = object as RenderBox?;
  if (clip == null) return Rect.largest;
  return clip.localToGlobal(Offset.zero) & clip.size;
}

void main() {
  for (final look in ButtonLook.values) {
    // From a window snapped to half a small screen up: glass's capsules ran
    // the right side out of its half there, clipping full screen and more.
    for (final width in [720.0, 800.0, 960.0, 1000.0, 1200.0, 1400.0]) {
      testWidgets('${look.name} at $width: every button on the bar whole, nothing hidden still a stop',
          (tester) async {
        final errors = <FlutterErrorDetails>[];
        final previous = FlutterError.onError;
        FlutterError.onError = errors.add;
        await _pumpControls(tester, size: Size(width, 720), look: look);
        FlutterError.onError = previous;
        await lookCaptureAfter(tester, 'player_bar');
        expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);

        final buttons = find.byWidgetPredicate(
          (widget) => widget is PlayerValueButton || widget is PlayerIconButton || widget is FullScreenButton,
        );
        expect(buttons, findsWidgets);
        expect(find.byTooltip('Options'), findsOneWidget, reason: 'more options never goes');
        for (final element in buttons.evaluate()) {
          final box = element.renderObject! as RenderBox;
          final rect = box.localToGlobal(Offset.zero) & box.size;
          final clip = _clipOf(element);
          final label = switch (element.widget) {
            PlayerValueButton(:final label) => label,
            PlayerIconButton(:final tooltip) => tooltip ?? '?',
            FullScreenButton() => 'full screen',
            _ => '?',
          };
          expect(clip.intersect(rect).width, closeTo(rect.width, 0.5),
              reason: '"$label" is cut off by the bar ($rect in $clip)');
        }
        // Speed was the one hidden by the clip: at these widths it fits, or
        // it is not there at all.
        for (final element in find.byWidgetPredicate((w) => w is PlayerValueButton).evaluate()) {
          final box = element.renderObject! as RenderBox;
          expect(box.localToGlobal(Offset.zero).dx + box.size.width, lessThanOrEqualTo(width));
        }
        await _unmount(tester);
      });
    }
  }

  testWidgets('a playing film: the clock moves, the rows of buttons stay put', (tester) async {
    await _pumpControls(tester, size: const Size(1600, 900), look: ButtonLook.glass);
    final builds = <Type, int>{};
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      final type = element.widget.runtimeType;
      builds[type] = (builds[type] ?? 0) + 1;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    for (var i = 0; i < 30; i++) {
      _tick(tester);
      // Ten a second: three seconds, inside the controls' four before they
      // fade, which is a rebuild of its own.
      await tester.pump(const Duration(milliseconds: 100));
    }
    debugOnRebuildDirtyWidget = null;
    await _unmount(tester);
    expect(builds[PlayerValueButton] ?? 0, 0, reason: 'the playing choices rebuilt with the clock: $builds');
    expect(builds[PlayerIconButton] ?? 0, 0, reason: 'the transport rebuilt with the clock: $builds');
    expect(builds[PlayerPlayButton] ?? 0, 0, reason: 'play rebuilt with the clock: $builds');
  });

  for (final look in ButtonLook.values) {
    testWidgets('${look.name}, a phone held upright: the picture, its controls and the panel under it', (tester) async {
      await _pumpControls(tester, size: const Size(400, 860), look: look, input: InputDevice.touch);
      await lookCaptureAfter(tester, 'player_portrait');
      expect(find.byType(PlayerPlayButton), findsOneWidget);
      await _unmount(tester);
    });
  }

  testWidgets('pulling the picture down and letting go short, twice over: one spring, nothing left running',
      (tester) async {
    await _pumpControls(tester, size: const Size(400, 860), look: ButtonLook.classic, input: InputDevice.touch);
    final container = ProviderScope.containerOf(tester.element(find.byType(DesktopControls)), listen: false);
    // On the picture, clear of its buttons.
    const picture = Offset(60, 150);
    Future<void> pull(double by) async {
      final gesture = await tester.startGesture(picture);
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(Offset(0, by / 6));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
    }

    await pull(60);
    // Mid-spring, a second pull: it carries on from where the player is and
    // the first spring no longer writes to it.
    await tester.pump(const Duration(milliseconds: 60));
    final springing = container.read(portraitPullProvider);
    expect(springing, greaterThan(0));
    final gesture = await tester.startGesture(picture);
    await gesture.moveBy(const Offset(0, 20));
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.moveBy(const Offset(0, 1));
    await tester.pump(const Duration(milliseconds: 300));
    expect(container.read(portraitPullProvider), greaterThan(springing),
        reason: 'the old spring pulled the player back up under the finger');
    await gesture.up();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(container.read(portraitPullProvider), 0);
    // And taken down mid-spring: nothing left ticking.
    await pull(50);
    await tester.pump(const Duration(milliseconds: 50));
    await _unmount(tester);
  });
}
