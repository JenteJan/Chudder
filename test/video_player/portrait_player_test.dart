// A phone held upright: the picture in a band across the top with its own
// controls, and under it the panel - what is playing, the playing choices and
// a list. The panel follows the app's theme (light in the light theme) while
// the picture stays dark; the bar is not cut off at the picture's edge, full
// screen stays clear of it, a phone has no skip buttons beside play, and the
// list shows the queue, or with nothing queued what is like the film.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/pip_provider.dart';
import 'package:chudder/providers/related_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/video_player_episodes.dart';
import 'package:chudder/screens/video_player/components/video_player_queue.dart';
import 'package:chudder/screens/video_player/components/video_player_related.dart';
import 'package:chudder/screens/video_player/components/video_progress_bar.dart';
import 'package:chudder/screens/video_player/video_player_controls.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

import '../dpad/dpad_fakes.dart';
import '../helpers/look_capture.dart';

EpisodeModel _episode(int episode, {String show = 'show'}) => EpisodeModel(
  seriesName: 'Show',
  season: 1,
  episode: episode,
  episodeEnd: null,
  name: 'Episode $episode',
  id: '$show-1-$episode',
  overview: const OverviewModel(),
  parentId: show,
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

/// What the server finds like anything: three other shows' episodes.
class _Related extends RelatedNotifier {
  _Related(Ref ref) : super(ref: ref);

  @override
  Future<Response<List<ItemBaseModel>>> relatedContent(String itemId) async =>
      Response(http.Response('', 200), [for (var i = 1; i <= 3; i++) _episode(1, show: 'other-$i')]);
}

AdaptiveLayoutModel _layout(Size size) => AdaptiveLayoutModel(
  viewSize: size.width < 600 ? ViewSize.phone : ViewSize.tablet,
  layoutMode: size.width < 600 ? LayoutMode.single : LayoutMode.dual,
  inputDevice: InputDevice.touch,
  platform: TargetPlatform.android,
  isDesktop: false,
  posterDefaults: const PosterDefaults(size: 350, ratio: 0.55),
  controller: const {},
  sideBarWidth: 0,
  topBarHeight: 0,
  statusBarHeight: 0,
);

const _phone = Size(400, 860);
const _tablet = Size(800, 1280);

/// The upright player as the app shows it: the app's theme outside, the
/// player's own dark one over it, the app's kept for the panel.
Future<ThemeData> _pump(
  WidgetTester tester, {
  Size size = _phone,
  ButtonLook look = ButtonLook.classic,
  Brightness brightness = Brightness.dark,
  PlaybackModel? playing,
}) async {
  await loadLookCaptureFonts(tester);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final episodes = [for (var e = 1; e <= 3; e++) _episode(e)];
  final model =
      playing ??
      DirectPlaybackModel(
        item: episodes[1],
        media: const Media(url: 'episode'),
        queue: episodes,
      );
  final app = FladderTheme.theme(FladderTheme.defaultScheme(brightness), DynamicSchemeVariant.tonalSpot, look: look);
  final dark = FladderTheme.theme(
    FladderTheme.defaultScheme(Brightness.dark),
    DynamicSchemeVariant.tonalSpot,
    look: look,
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: <Override>[
        ...playerFakes,
        sharedPreferencesProvider.overrideWithValue(preferences),
        pipStateProvider.overrideWith((ref) => Stream.value(false)),
        relatedUtilityProvider.overrideWith(_Related.new),
        playBackModel.overrideWith((ref) => model),
        mediaPlaybackProvider.overrideWith(
          (ref) => MediaPlaybackModel(
            state: VideoPlayerState.fullScreen,
            // Paused, so the controls stay up for the checks.
            playing: false,
            position: const Duration(minutes: 3),
            duration: const Duration(minutes: 22),
          ),
        ),
      ],
      child: AdaptiveLayout(
        data: _layout(size),
        child: MaterialApp(
          theme: app,
          debugShowCheckedModeBanner: false,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => PlayerAppTheme(
              theme: Theme.of(context),
              child: Theme(
                data: dark,
                child: const Scaffold(
                  backgroundColor: Colors.black,
                  body: PlayerControlsTheme(child: DesktopControls()),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
  return app;
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
}

Rect _rectOf(WidgetTester tester, Finder finder) => tester.getRect(finder);

/// Every clip above [element], as the rectangle it lets paint.
List<Rect> _clipsAbove(Element element) {
  final clips = <Rect>[];
  RenderObject? object = element.renderObject?.parent;
  while (object != null) {
    if (object is RenderClipRect || object is RenderClipRRect || object is RenderClipPath) {
      final box = object as RenderBox;
      clips.add(box.localToGlobal(Offset.zero) & box.size);
    }
    // A Stack clips what overflows it unless told not to.
    if (object is RenderStack && object.clipBehavior != Clip.none) {
      clips.add(object.localToGlobal(Offset.zero) & object.size);
    }
    object = object.parent;
  }
  return clips;
}

final _skips = find.byIcon(IconsaxPlusBroken.refresh);

void main() {
  for (final look in ButtonLook.values) {
    testWidgets('${look.name}, light: the panel is the app\'s light page, the picture stays dark', (tester) async {
      final app = await _pump(tester, look: look, brightness: Brightness.light);
      await lookCaptureAfter(tester, 'portrait_light');

      final title = find.text('Episode 2');
      final panel = tester.widget<Material>(find.ancestor(of: title, matching: find.byType(Material)).first);
      expect(panel.color, app.colorScheme.surface, reason: 'the panel is the light theme\'s surface');
      expect(Theme.of(tester.element(title)).brightness, Brightness.light);
      expect(
        Theme.of(tester.element(find.byIcon(IconsaxPlusLinear.timer_1))).brightness,
        Brightness.light,
        reason: 'the playing choices are drawn for the light panel',
      );
      // The picture's own controls stay dark, white on the video.
      expect(Theme.of(tester.element(find.byTooltip('Minimize'))).brightness, Brightness.dark);

      // A choice opened from the panel opens light too.
      await tester.tap(
        find.ancestor(of: find.byIcon(IconsaxPlusLinear.timer_1), matching: find.byType(PlayerValueButton)),
      );
      await tester.pumpAndSettle();
      final row = find.byType(LookChoiceRow).first;
      expect(Theme.of(tester.element(row)).brightness, Brightness.light);
      await _unmount(tester);
    });
  }

  testWidgets('dark: the panel is the dark theme\'s surface, as before', (tester) async {
    final app = await _pump(tester);
    final title = find.text('Episode 2');
    final panel = tester.widget<Material>(find.ancestor(of: title, matching: find.byType(Material)).first);
    expect(panel.color, app.colorScheme.surface);
    expect(Theme.of(tester.element(title)).brightness, Brightness.dark);
    await _unmount(tester);
  });

  testWidgets('glass: a sheet opened from the panel frosts, the controls on the picture do not', (tester) async {
    await _pump(tester, look: ButtonLook.glass);
    // The panel is not on the picture: panes opened from it may frost.
    expect(LookPanelBlur.of(tester.element(find.text('Episode 2'))), isTrue);
    // The controls on the video keep the player's no-blur rule.
    expect(LookPanelBlur.of(tester.element(find.byTooltip('Minimize'))), isFalse);
    await tester.tap(
      find.ancestor(of: find.byIcon(IconsaxPlusLinear.timer_1), matching: find.byType(PlayerValueButton)),
    );
    await tester.pumpAndSettle();
    expect(LookPanelBlur.of(tester.element(find.byType(LookChoiceRow).first)), isTrue);
    await _unmount(tester);
  });

  testWidgets('the wheel on the picture is the volume, with the controls up too', (tester) async {
    await _pump(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(DesktopControls)));
    double volume() => container.read(videoPlayerSettingsProvider).internalVolume;
    final before = volume();
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    // The middle of the picture, controls showing (paused).
    final picture = tester.getCenter(find.byTooltip('Minimize')) + const Offset(150, 60);
    await tester.sendEventToBinding(mouse.hover(picture));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 20)));
    await tester.pump();
    expect(volume(), before - 5, reason: 'a notch down is five down');
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -20)));
    await tester.pump();
    expect(volume(), before);

    // Over the episode list under the picture the wheel scrolls the list.
    await tester.sendEventToBinding(mouse.hover(tester.getCenter(find.byType(PlayerEpisodesInline))));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 20)));
    await tester.pump();
    expect(volume(), before, reason: 'a list under the pointer keeps its wheel');
    await _unmount(tester);
  });

  testWidgets('a phone: play without the skips either side', (tester) async {
    await _pump(tester);
    expect(find.byType(PlayerPlayButton), findsOneWidget);
    expect(_skips, findsNothing);
    await _unmount(tester);
  });

  testWidgets('a tablet held upright keeps the skips', (tester) async {
    await _pump(tester, size: _tablet);
    expect(find.byType(PlayerPlayButton), findsOneWidget);
    expect(_skips, findsNWidgets(2));
    await _unmount(tester);
  });

  testWidgets('full screen stands clear of the bar, above it', (tester) async {
    await _pump(tester);
    final button = _rectOf(tester, find.byKey(const Key('portrait-full-screen')));
    final bar = _rectOf(tester, find.byKey(const Key('portrait-progress-bar')));
    expect(button.overlaps(bar), isFalse, reason: 'full screen $button sits on the bar $bar');
    expect(button.bottom, lessThanOrEqualTo(bar.top));
    await _unmount(tester);
  });

  testWidgets('the bar is whole: nothing clips it, and it is on the picture\'s edge', (tester) async {
    await _pump(tester);
    final finder = find.byType(VideoProgressBar);
    final bar = _rectOf(tester, finder);
    for (final clip in _clipsAbove(tester.element(finder))) {
      expect(clip.intersect(bar), bar, reason: 'the bar $bar is cut by a clip $clip');
    }
    // The picture is 16:9 across the width; the bar's box reaches its edge.
    final edge = 400 * 9 / 16;
    expect(bar.top, lessThan(edge));
    expect(bar.bottom, greaterThanOrEqualTo(edge));
    // And it takes a touch on its lower part, over the panel's edge.
    final hit = HitTestResult();
    WidgetsBinding.instance.hitTestInView(hit, Offset(200, bar.bottom - 1), tester.view.viewId);
    final barBox = tester.renderObject(finder);
    expect(hit.path.any((entry) => entry.target == barBox), isTrue, reason: 'the bar\'s foot is under the panel');
    await _unmount(tester);
  });

  testWidgets('an episode lists its show\'s episodes', (tester) async {
    await _pump(tester);
    expect(find.byType(PlayerEpisodesInline), findsOneWidget);
    expect(find.byType(PlayerRelatedInline), findsNothing);
    await _unmount(tester);
  });

  testWidgets('something queued after it: the queue', (tester) async {
    // Three shows' episodes, played one after another: no show to browse.
    final queue = [for (var i = 1; i <= 3; i++) _episode(1, show: 'queued-$i')];
    await _pump(
      tester,
      playing: DirectPlaybackModel(
        item: queue.first,
        media: const Media(url: 'film'),
        queue: queue,
      ),
    );
    expect(find.byType(PlayerQueueInline), findsOneWidget);
    expect(find.text('Episode 1'), findsWidgets);
    expect(find.byType(PlayerRelatedInline), findsNothing);
    await _unmount(tester);
  });

  testWidgets('on its own, nothing queued: what is like it, as the details page\'s posters', (tester) async {
    final film = _episode(1, show: 'alone');
    await _pump(
      tester,
      brightness: Brightness.light,
      playing: DirectPlaybackModel(
        item: film,
        media: const Media(url: 'film'),
        queue: [film],
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await lookCaptureAfter(tester, 'portrait_related');
    expect(find.byType(PlayerRelatedInline), findsOneWidget);
    expect(find.byKey(const Key('player-related')), findsOneWidget);
    expect(find.byType(PosterWidget), findsNWidgets(3));
    await _unmount(tester);
  });

  testWidgets('a related poster tapped is handed on to be opened', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final film = _episode(1, show: 'alone');
    final opened = <ItemBaseModel>[];
    tester.view.physicalSize = _phone;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          ...playerFakes,
          sharedPreferencesProvider.overrideWithValue(preferences),
          relatedUtilityProvider.overrideWith(_Related.new),
          playBackModel.overrideWith(
            (ref) => DirectPlaybackModel(
              item: film,
              media: const Media(url: 'film'),
              queue: [film],
            ),
          ),
        ],
        child: AdaptiveLayout(
          data: _layout(_phone),
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: PlayerRelatedInline(onOpen: opened.add)),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byType(PosterWidget).first);
    await tester.pump(const Duration(milliseconds: 600));
    expect(opened.map((item) => item.id), ['other-1-1-1']);
  });
}
