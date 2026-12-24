import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgs_subtitles/pgs_subtitles.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/settings/subtitle_settings_model.dart';
import 'package:chudder/providers/settings/subtitle_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/subtitles/pgs_subtitles_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/flying_video.dart';
import 'package:chudder/screens/video_player/components/picture_subtitles.dart';
import 'package:chudder/screens/video_player/components/player_notice_pill.dart';
import 'package:chudder/screens/video_player/components/subtitle_layer.dart';
import 'package:chudder/screens/video_player/components/video_picture_area.dart';
import 'package:chudder/util/subtitle_position_calculator.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';

/// A disc's line: 600x60 at (660, 960) on a 1920x1080 canvas - in what is
/// the bottom black bar of a 2.39:1 film.
PgsTimeline _timeline() {
  const width = 600, height = 60;
  final pixels = Uint8List(width * height)..fillRange(0, width * height, 1);
  final palette = PgsPalette.empty(0).withEntries(0, {1: 0xFFFFFFFF});
  final builder = PgsTimelineBuilder()
    ..add(Duration.zero, 1920, 1080, [
      PgsObjectPlacement(
        objectId: 0,
        windowId: 0,
        x: 660,
        y: 960,
        width: width,
        height: height,
        cropX: 0,
        cropY: 0,
        objectWidth: width,
        objectHeight: height,
        rle: encodePgsRle(pixels, width, height),
        palette: palette,
      ),
    ]);
  return builder.build();
}

class _Drawing extends PgsSubtitlesNotifier {
  _Drawing(super.ref, PgsTimeline timeline) {
    state = PgsSubtitles(itemId: 'film', key: 'film|pgs', timeline: timeline);
  }
}

/// A picture track picked and being read; [unseenMeanwhile] as the player
/// says.
class _Reading extends PgsSubtitlesNotifier {
  _Reading(super.ref, {required bool unseenMeanwhile}) {
    state = PgsSubtitles(itemId: 'film', key: 'film|pgs', unseenMeanwhile: unseenMeanwhile);
  }

  void readIt(PgsTimeline timeline) =>
      state = PgsSubtitles(itemId: 'film', key: 'film|pgs', timeline: timeline, unseenMeanwhile: true);
}

/// The start of a track read, the rest still coming: lines up to 2 s.
class _Started extends PgsSubtitlesNotifier {
  _Started(super.ref) {
    final builder = PgsTimelineBuilder()
      ..add(const Duration(seconds: 1), 1920, 1080, _timeline().sets.single.objects)
      ..add(const Duration(seconds: 2), 1920, 1080, const []);
    state = PgsSubtitles(
      itemId: 'film',
      key: 'film|pgs',
      timeline: builder.build(),
      complete: false,
      unseenMeanwhile: true,
    );
  }
}

class _Offset extends SubtitleSettingsNotifier {
  _Offset(super.ref, double offset) {
    state = SubtitleSettingsModel(verticalOffset: offset);
  }
}

void main() {
  setUp(VideoPictureAreas.reset);

  group('a picture track still being read', _readingNotice);

  /// The player's picture - a cropped 1920x800 encode - as the player lays it
  /// out, and the subtitle layer over the whole screen, 1600x900.
  Future<RenderPgsSubtitles> pump(
    WidgetTester tester, {
    EdgeInsets padding = EdgeInsets.zero,
    double offset = SubtitlePositionDefaults.offset,
    ValueListenable<bool>? controlsUp,
  }) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final timeline = _timeline();
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          pgsSubtitlesProvider.overrideWith((ref) => _Drawing(ref, timeline)),
          if (offset != SubtitlePositionDefaults.offset)
            subtitleSettingsProvider.overrideWith((ref) => _Offset(ref, offset)),
        ],
        child: MaterialApp(
          home: Stack(
            children: [
              Positioned.fill(
                child: FlyingVideo(
                  videoSize: const Size(1920, 800),
                  fitIn: (_) => BoxFit.contain,
                  padding: padding,
                  child: const ColoredBox(color: Colors.black),
                ),
              ),
              Positioned.fill(
                child: ValueListenableBuilder<bool>(
                  valueListenable: controlsUp ?? ValueNotifier(false),
                  builder: (context, up, _) => SubtitleLayer(playerSubtitles: null, showOverlay: up),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    // The picture is decoded off the UI thread and made an image, which
    // takes real time; each pump runs what came back.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(find.byType(PictureSubtitles), findsOneWidget);
    return tester.renderObject<RenderPgsSubtitles>(find.byType(PgsSubtitleView));
  }

  Matcher closeToRect(Rect expected) => predicate<Rect>(
    (rect) =>
        (rect.left - expected.left).abs() < 1e-6 &&
        (rect.top - expected.top).abs() < 1e-6 &&
        (rect.right - expected.right).abs() < 1e-6 &&
        (rect.bottom - expected.bottom).abs() < 1e-6,
    'is $expected',
  );

  testWidgets('a line in the bar of a cropped film is drawn below the picture, where the disc put it', (tester) async {
    final render = await pump(tester);
    // The 1920x800 picture fits 1600x666.67, letterboxed from y 116.67. The
    // 1920x1080 canvas it was cut from lies over it at the same scale,
    // 1600x900 from y 0, so the line at y 960 of the canvas is at 800.
    final rect = render.placedRects().single;
    expect(rect, closeToRect(const Rect.fromLTWH(550, 800, 500, 50)));
    final picture = VideoPictureAreas.rectIn(render)!;
    expect(picture, closeToRect(const Rect.fromLTRB(0, 116.66666666666667, 1600, 783.3333333333334)));
    expect(rect.top, greaterThan(picture.bottom));
    expect(render.images.single.image.width, 600);
  });

  testWidgets('follows the picture where the player puts it, not the screen', (tester) async {
    // Kept clear of the sides: the picture is 1400 wide from x 100.
    final render = await pump(tester, padding: const EdgeInsets.symmetric(horizontal: 100));
    final scale = 1400 / 1920;
    final canvasTop = 450 - 1080 * scale / 2;
    expect(
      render.placedRects().single,
      closeToRect(Rect.fromLTWH(100 + 660 * scale, canvasTop + 960 * scale, 600 * scale, 60 * scale)),
    );
  });

  testWidgets('the position setting moves the line only away from its default', (tester) async {
    final render = await pump(tester, offset: SubtitlePositionDefaults.offset + 0.1);
    // A tenth of the screen up.
    expect(render.placedRects().single.top, closeTo(800 - 90, 1e-6));
  });

  // Up with the controls at once, back down with their fade, as the app's
  // text moves.
  testWidgets('the controls lift the line at once and let it down gently', (tester) async {
    final controlsUp = ValueNotifier(false);
    addTearDown(controlsUp.dispose);
    final render = await pump(tester, controlsUp: controlsUp);
    final rest = render.placedRects().single.bottom;

    controlsUp.value = true;
    await tester.pump();
    final lifted = render.placedRects().single.bottom;
    // Before they are measured the controls are taken as a sixth of the screen.
    expect(lifted, closeTo(900 - 900 * 0.15 - SubtitlePositionCalculator.controlsGap, 1));

    controlsUp.value = false;
    await tester.pump();
    // Early in the move: the line rests 50 px up, so it is down before the
    // controls' reach has shrunk to that.
    await tester.pump(SubtitlePositionCalculator.liftDuration ~/ 10);
    final halfway = render.placedRects().single.bottom;
    expect(halfway, greaterThan(lifted + 1));
    expect(halfway, lessThan(rest - 1));
    await tester.pumpAndSettle();
    expect(render.placedRects().single.bottom, closeTo(rest, 1e-6));
  });
}

// A television shows no picture subtitle of its own: until the app has read
// the track there was nothing at all on screen, for as long as the server
// took to extract it.
void _readingNotice() {
  Future<_Reading> pump(WidgetTester tester, {required bool unseenMeanwhile}) async {
    late _Reading notifier;
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          pgsSubtitlesProvider.overrideWith((ref) => notifier = _Reading(ref, unseenMeanwhile: unseenMeanwhile)),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: SubtitleLayer(playerSubtitles: null, showOverlay: false),
        ),
      ),
    );
    return notifier;
  }

  double opacity(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(
        find.descendant(of: find.byType(PlayerNoticePill), matching: find.byType(AnimatedOpacity)),
      )
      .opacity;

  testWidgets('nothing draws the track meanwhile: a notice after a moment, gone once lines are in', (tester) async {
    final reading = await pump(tester, unseenMeanwhile: true);
    expect(opacity(tester), 0, reason: 'a quick read shows its lines instead');
    await tester.pump(PictureSubtitlesReading.delay);
    expect(find.text('Reading subtitles…'), findsOneWidget);
    expect(opacity(tester), 1);
    // A remote's keys go on to the controls.
    expect(
      find.descendant(of: find.byType(PictureSubtitlesReading), matching: find.byType(Focus)),
      findsNothing,
    );

    reading.readIt(_timeline());
    await tester.pump();
    expect(find.byType(PictureSubtitlesReading), findsNothing);
    expect(find.byType(PictureSubtitles), findsOneWidget);
  });

  // A film resumed in its middle: the lines read so far are all behind it.
  for (final (where, position, shown) in [
    ('within the part read', const Duration(milliseconds: 1500), false),
    ('past the part read', const Duration(minutes: 40), true),
  ]) {
    testWidgets('the start of the track in, the film $where: notice ${shown ? 'shown' : 'not shown'}', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(preferences),
            pgsSubtitlesProvider.overrideWith(_Started.new),
            mediaPlaybackProvider.overrideWith((ref) => MediaPlaybackModel(position: position)),
          ],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: SubtitleLayer(playerSubtitles: null, showOverlay: false),
          ),
        ),
      );
      await tester.pump(PictureSubtitlesReading.delay);
      expect(find.byType(PictureSubtitles), findsOneWidget);
      expect(opacity(tester), shown ? 1 : 0);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(LookSpinner), shown ? findsOneWidget : findsNothing);
      // Unseen, the spinner went on asking for a frame at every refresh for
      // as long as the rest of the track took to come.
      expect(tester.binding.hasScheduledFrame, shown);
      expect(tester.getSize(find.byType(PictureSubtitles)), tester.getSize(find.byType(SubtitleLayer)));
    });
  }

  testWidgets('the notice takes the same room shown or not, and fades out before it goes', (tester) async {
    Future<void> show(bool visible) => tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: PlayerNoticePill(visible: visible, icon: const LookSpinner(size: 16), text: 'Reading'),
        ),
      ),
    );
    await show(true);
    final size = tester.getSize(find.byType(PlayerNoticePill));
    expect(size, tester.getSize(find.byType(MaterialApp)));
    await show(false);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Reading'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.text('Reading'), findsNothing);
    expect(tester.getSize(find.byType(PlayerNoticePill)), size);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('the player draws the track meanwhile: no notice', (tester) async {
    await pump(tester, unseenMeanwhile: false);
    await tester.pump(PictureSubtitlesReading.delay * 2);
    expect(find.byType(PictureSubtitlesReading), findsNothing);
  });
}

abstract final class SubtitlePositionDefaults {
  static const offset = 0.10;
}
