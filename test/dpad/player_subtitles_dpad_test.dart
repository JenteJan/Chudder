import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_menu_button.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/subtitles/subtitle_cues.dart';
import 'package:chudder/models/subtitles/subtitle_line_match.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_provider.dart';
import 'package:chudder/models/playback/picture_size.dart';
import 'package:chudder/providers/picture_size_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/subtitle_fixes.dart';
import 'package:chudder/screens/video_player/components/player_side_panel.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/video_player_quality_controls.dart';
import 'package:chudder/util/bitrate_helper.dart';
import 'package:chudder/widgets/shared/fladder_slider.dart';
import 'package:chudder/screens/video_player/components/video_player_options_sheet.dart';
import 'package:chudder/screens/video_player/components/video_volume_slider.dart';

import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/wrappers/players/display_hdr.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/wrappers/players/mpv_deinterlace.dart';
import 'package:chudder/wrappers/players/mpv_scaling.dart';
import 'package:chudder/wrappers/players/upscaling_guard.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

SubStreamModel _sub(int index, String language, {bool external = false}) => SubStreamModel(
  name: language,
  id: '$index',
  title: language,
  displayTitle: '${language.toUpperCase()} - SUBRIP${external ? ' - External' : ''}',
  language: language,
  codec: 'subrip',
  isDefault: false,
  isExternal: external,
  index: index,
  path: external ? '/films/film.$language.srt' : null,
);

AudioStreamModel _audio(int index, String layout) => AudioStreamModel(
  displayTitle: 'English - EAC3 - $layout',
  name: '',
  codec: 'eac3',
  isDefault: index == 0,
  isExternal: false,
  index: index,
  language: 'eng',
  channelLayout: layout,
  sampleRate: null,
  channels: null,
  bitRate: null,
  bitDepth: null,
  profile: null,
  spatialFormat: null,
);

VideoStreamModel _video(Size size) => VideoStreamModel(
  name: '',
  codec: 'hevc',
  isDefault: true,
  isExternal: false,
  index: 0,
  videoDoViTitle: null,
  videoRangeType: null,
  bitRate: null,
  width: size.width.toInt(),
  height: size.height.toInt(),
  frameRate: 24,
);

MediaStreamsModel get _streams => _streamsWith();

MediaStreamsModel _streamsWith({List<AudioStreamModel> audio = const [], Size? video}) => MediaStreamsModel(
  defaultAudioStreamIndex: audio.isEmpty ? 1 : 0,
  defaultSubStreamIndex: 3,
  versionStreams: [
    VersionStreamModel(
      name: 'main',
      index: 0,
      id: 'source',
      defaultAudioStreamIndex: 1,
      defaultSubStreamIndex: 3,
      videoStreams: [if (video != null) _video(video)],
      audioStreams: audio,
      subStreams: [_sub(2, 'eng'), _sub(3, 'eng', external: true), _sub(4, 'dut', external: true)],
    ),
  ],
);

PlaybackModel get _playing => _playingWith(_streams);

PlaybackModel get _playingWithAudio => _playingWith(_streamsWith(audio: [_audio(0, '5.1'), _audio(1, 'stereo')]));

PlaybackModel _playingWith(MediaStreamsModel streams) {
  return DirectPlaybackModel(
    item: MovieModel(
      originalTitle: 'Film',
      premiereDate: DateTime(2019),
      sortName: 'Film',
      status: '',
      name: 'Film',
      id: 'film',
      overview: const OverviewModel(),
      userData: const UserData(),
      parentId: null,
      playlistId: null,
      images: null,
      childCount: null,
      primaryRatio: null,
      parentImages: null,
      mediaStreams: streams,
      canDownload: null,
      canDelete: null,
    ),
    media: const Media(url: 'film'),
    mediaStreams: streams,
  );
}

/// The timing as a test sets it: on a player that moves subtitles itself.
class _Timing extends SubtitleTimingNotifier {
  _Timing(super.ref, SubtitleTiming initial) {
    state = initial;
  }

  @override
  SubtitleTimingMode get mode => SubtitleTimingMode.player;

  @override
  bool get canMatchLine => true;
}

final _cues = SubtitleCueList([
  for (var i = 0; i < 8; i++)
    SubtitleCue(Duration(seconds: 10 + i * 3), Duration(seconds: 12 + i * 3), 'Line number $i of the film'),
]);

List<Override> _overrides(SubtitleTiming timing, {PlaybackModel? playing}) => [
  ...playerFakes,
  playBackModel.overrideWith((ref) => playing ?? _playing),
  subtitleTimingProvider.overrideWith((ref) => _Timing(ref, timing)),
];

/// The bar the way the player holds it: over a player that has the focus.
Widget get _overPlayer => const Stack(
  children: [
    Focus(autofocus: true, child: SizedBox.expand()),
    SubtitleTimingBar(controlsVisible: true),
  ],
);

/// The options sheet the way a test holds it: in a dialog of its own.
Future<void> _openOptions(WidgetTester tester, {void Function(WidgetRef ref)? onRef}) async {
  SharedPreferences.setMockInitialValues({});
  await openDpad(
    tester,
    (context) => showDialog(
      context: context,
      // As wide as the player's side panel holds it: a bare dialog let it
      // run the whole window, which the player never does.
      builder: (context) => Dialog(
        child: SizedBox(
          width: 452,
          child: Consumer(
            builder: (context, ref, _) {
              onRef?.call(ref);
              return VideoOptions(controller: ScrollController());
            },
          ),
        ),
      ),
    ),
    overrides: [
      ..._overrides(const SubtitleTiming()),
      // The walk slides the brightness, which is stored.
      sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
    ],
  );
}

Future<List<Override>> _withPreferences([List<Override> more = const []]) async {
  SharedPreferences.setMockInitialValues({});
  return [
    ..._overrides(const SubtitleTiming()),
    sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
    ...more,
  ];
}

void main() {
  testWidgets('the subtitle picker: every track, its menu and the extras by remote', (tester) async {
    await openDpad(tester, (context) => showSubSelection(context), overrides: _overrides(const SubtitleTiming()));
    final picker = find.byType(PlayerSidePanel);
    final walk = await walkDpad(tester);
    walk.expectStartsInside(picker);
    walk.expectAllReachable(within: picker);

    // Right from a track is its own menu, and left goes back to it.
    var checked = 0;
    for (final row in find.byType(LookChoiceRow).evaluate().toList()) {
      final widget = row.widget as LookChoiceRow;
      if (widget.menu == null) continue;
      final rowFinder = find.byWidget(widget);
      final button = find.descendant(of: rowFinder, matching: find.byType(FocusButton)).first;
      final menu = find.descendant(of: rowFinder, matching: find.byType(LookMenuButton));
      await expectPress(tester, from: button, key: LogicalKeyboardKey.arrowRight, to: menu);
      await expectPress(tester, from: menu, key: LogicalKeyboardKey.arrowLeft, to: button);
      checked++;
    }
    expect(checked, 3, reason: 'every track here has something to do with it');
  });

  testWidgets('the subtitle picker: tags, and the two actions under the tracks', (tester) async {
    await openDpad(tester, (context) => showSubSelection(context), overrides: _overrides(const SubtitleTiming()));
    expect(find.widgetWithText(LookChoiceRow, 'Off'), findsOneWidget);
    // Two of the files sit next to the video.
    expect(find.text('EXTERNAL'), findsNWidgets(2));
    expect(find.textContaining('Inside the video file'), findsOneWidget);
    expect(find.text('Find subtitles'), findsOneWidget);
    expect(find.text('Subtitle timing'), findsOneWidget);
    expect(find.text('In time with the file'), findsOneWidget, reason: 'the timing says its value');
    // The header keeps refresh and the subtitle look.
    expect(find.byTooltip('Refresh subtitles'), findsOneWidget);
  });

  testWidgets('holding OK on a track opens its menu, as a second way to it', (tester) async {
    await openDpad(tester, (context) => showSubSelection(context), overrides: _overrides(const SubtitleTiming()));
    final row = find.byWidgetPredicate((widget) => widget is LookChoiceRow && widget.menu != null).first;
    focusNodeIn(find.descendant(of: row, matching: find.byType(FocusButton)).first).requestFocus();
    await tester.pump();
    expect(find.byType(LookSheet), findsNothing);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    // The track's own menu - the shared list of what can be done with it - in
    // a sheet on a remote.
    expect(find.byType(LookSheet), findsOneWidget);
    expect(find.descendant(of: find.byType(LookSheet), matching: find.byType(FocusButton)), findsWidgets);
  });

  testWidgets('the options sheet: every row by remote', (tester) async {
    await _openOptions(tester);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(VideoOptions));
  });

  testWidgets('the options sheet: a grid of values, every row kept', (tester) async {
    await _openOptions(tester);
    // The grid: icon and value, no titles.
    expect(find.byType(PlayerQuickTile), findsNWidgets(4), reason: 'subtitles, audio, speed, picture size - no quality here');
    expect(find.text('1×'), findsOneWidget);
    expect(find.text('Automatic'), findsOneWidget);
    for (final kept in [
      'Reduce banding',
      'Show details',
      'Info',
      'Add as favorite',
      'Add to playlist',
      'Add to collection',
      'Playback information',
      'Use the camera area',
    ]) {
      expect(find.text(kept), findsOneWidget, reason: kept);
    }
    // Set once, in the player settings: not a thing to change mid-film.
    expect(find.text('Enable ambient blur'), findsNothing);
    // A button of their own.
    expect(find.textContaining('SyncPlay'), findsNothing);
    expect(find.textContaining('Cast'), findsNothing);
    expect(find.text('Playback rate'), findsNothing, reason: 'the speed is a tile now');
    // Only when the bar has shed it.
    expect(find.text('Volume'), findsNothing);
    // Gone from the phone's menu: the system's own control does this.
    expect(find.text('Screen brightness'), findsNothing);
  });

  testWidgets('the options sheet: the volume row when the bar has none', (tester) async {
    final overrides = await _withPreferences();
    await openDpad(
      tester,
      (context) => showDialog(
        context: context,
        builder: (context) => const Dialog(
          child: SizedBox(width: 452, child: VideoOptions(showVolume: true)),
        ),
      ),
      overrides: overrides,
    );
    expect(find.text('Volume'), findsOneWidget);
  });

  testWidgets('the options sheet on a phone: no screen brightness row', (tester) async {
    final overrides = await _withPreferences();
    await openDpad(
      tester,
      (context) => showDialog(
        context: context,
        builder: (context) => Dialog(
          child: VideoOptions(controller: ScrollController()),
        ),
      ),
      overrides: overrides,
      size: const Size(400, 860),
    );
    expect(find.byType(VideoOptions), findsOneWidget);
    expect(find.text('Screen brightness'), findsNothing);
    expect(find.byIcon(IconsaxPlusBold.autobrightness), findsNothing);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(VideoOptions));
  });

  testWidgets('the options sheet: no volume row for a cast device whose volume is fixed', (tester) async {
    final overrides = await _withPreferences();
    await openDpad(
      tester,
      (context) => showDialog(
        context: context,
        builder: (context) => const Dialog(
          child: SizedBox(width: 452, child: VideoOptions(showVolume: true)),
        ),
      ),
      overrides: [...overrides, castVolumeFixedProvider.overrideWithValue(true)],
    );
    expect(find.text('Volume'), findsNothing);
    expect(find.byType(VideoVolumeSlider), findsNothing);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(VideoOptions));
  });

  testWidgets('the menu opened from the player: starts on the grid, every stop by remote', (tester) async {
    final overrides = await _withPreferences();
    await openDpad(tester, (context) => showVideoPlayerOptions(context), overrides: overrides);
    final panel = find.byType(PlayerSidePanel);
    expect(panel, findsOneWidget, reason: 'a television opens it from the side');
    expect(find.text('Film'), findsWidgets, reason: 'the header names what plays');
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(PlayerQuickTile).first);
    walk.expectAllReachable(within: panel);
  });

  testWidgets('a tile opens its picker in place of the menu', (tester) async {
    final overrides = await _withPreferences();
    await openDpad(tester, (context) => showVideoPlayerOptions(context), overrides: overrides);
    await tester.tap(find.text('Automatic'));
    await tester.pumpAndSettle();
    expect(find.byType(VideoOptions), findsNothing);
    expect(find.text('Nothing cut off, black bars where needed'), findsOneWidget);
  });

  testWidgets('the options sheet in HDR: the brightness row too, and it takes', (tester) async {
    DisplayHdr.debugShow(active: true, available: true);
    addTearDown(() {
      DisplayHdr.debugShow();
      DisplayHdr.paperWhiteNits.value = HdrBrightness.asMastered.paperWhiteNits;
    });
    late WidgetRef widgetRef;
    await _openOptions(tester, onRef: (ref) => widgetRef = ref);
    expect(find.text('HDR brightness'), findsOneWidget);
    expect(find.text('As mastered'), findsOneWidget, reason: 'the default');
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(VideoOptions));

    widgetRef.read(videoPlayerSettingsProvider.notifier).setHdrBrightness(HdrBrightness.brighter);
    await tester.pump();
    expect(find.text('Brighter'), findsOneWidget);
    expect(DisplayHdr.paperWhiteNits.value, 300, reason: 'the player follows the setting');
    // A computer: a phone or a television has its own brightness for it.
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('the options sheet in SDR has no HDR row', (tester) async {
    await _openOptions(tester);
    expect(find.text('HDR brightness'), findsNothing);
    expect(find.widgetWithText(LookActionRow, 'HDR'), findsNothing, reason: 'no switch without an HDR film in sight');
  });

  testWidgets('an HDR film on an HDR display: the HDR switch above the brightness, by remote', (tester) async {
    DisplayHdr.debugShow(active: true, available: true);
    addTearDown(() {
      DisplayHdr.debugShow();
      DisplayHdr.enabled.value = true;
    });
    late WidgetRef widgetRef;
    await _openOptions(tester, onRef: (ref) => widgetRef = ref);
    final hdr = find.widgetWithText(LookActionRow, 'HDR');
    final brightness = find.widgetWithText(LookActionRow, 'HDR brightness');
    expect(hdr, findsOneWidget);
    expect(brightness, findsOneWidget);
    expect(tester.getTopLeft(hdr).dy, lessThan(tester.getTopLeft(brightness).dy), reason: 'directly above it');
    expect(tester.widget<Switch>(find.descendant(of: hdr, matching: find.byType(Switch))).value, isTrue);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(VideoOptions));
    await expectPress(tester, from: hdr, key: LogicalKeyboardKey.arrowDown, to: brightness);

    // OK on the row switches HDR off; the player follows the setting.
    final row = find.ancestor(of: find.text('HDR'), matching: find.byType(FocusButton)).first;
    await tester.ensureVisible(row);
    focusNodeIn(row).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(widgetRef.read(videoPlayerSettingsProvider).hdrVideo, isFalse);
    expect(DisplayHdr.enabled.value, isFalse, reason: 'the player hears it at once');
    expect(tester.widget<Switch>(find.descendant(of: hdr, matching: find.byType(Switch))).value, isFalse);

    // The picture leaves HDR: the brightness goes, the switch stays to go back.
    DisplayHdr.debugShow(available: true);
    await tester.pumpAndSettle();
    expect(brightness, findsNothing);
    expect(hdr, findsOneWidget);
    expect(focusNodeIn(row).hasFocus, isTrue, reason: 'the remote stays on the switch');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(widgetRef.read(videoPlayerSettingsProvider).hdrVideo, isTrue);
    expect(DisplayHdr.enabled.value, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('the options sheet: the debanding switch by remote, OK flips it, ? explains it', (tester) async {
    late WidgetRef widgetRef;
    await _openOptions(tester, onRef: (ref) => widgetRef = ref);
    final row = find.ancestor(of: find.text('Reduce banding'), matching: find.byType(FocusButton)).first;
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(VideoOptions));

    expect(widgetRef.read(videoPlayerSettingsProvider).debanding, isFalse, reason: 'off by default');
    await tester.ensureVisible(row);
    focusNodeIn(row).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(widgetRef.read(videoPlayerSettingsProvider).debanding, isTrue);

    expect(find.textContaining('Smooths the stepped bands'), findsNothing);
    await expectPress(tester, from: row, key: LogicalKeyboardKey.arrowRight, to: find.byTooltip('What debanding does'));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.textContaining('Smooths the stepped bands'), findsOneWidget);
  });

  testWidgets('the speed picker: the steps, the slider, and a step takes', (tester) async {
    late WidgetRef widgetRef;
    await openDpad(tester, (context) {
      widgetRef = context as WidgetRef;
      showSpeedPicker(context);
    }, overrides: _overrides(const SubtitleTiming()));
    final panel = find.byType(PlayerSidePanel);
    for (final step in ['0.5×', '0.75×', '1×', '1.25×', '1.5×', '2×']) {
      expect(find.widgetWithText(LookChoiceRow, step), findsOneWidget, reason: step);
    }
    expect(find.byType(FladderSlider), findsOneWidget, reason: 'odd rates are still a drag away');
    final walk = await walkDpad(tester);
    walk.expectStartsInside(panel);
    walk.expectAllReachable(within: panel);
    await tester.tap(find.widgetWithText(LookChoiceRow, '1.5×'));
    await tester.pumpAndSettle();
    expect(widgetRef.read(playbackRateProvider), 1.5);
    expect(panel, findsNothing, reason: 'a step closes the picker');
  });

  testWidgets('the picture size picker: four sizes by remote, what each does to this film, and one takes', (
    tester,
  ) async {
    // 16:9 on a screen of 20:9.
    const screen = Size(1000, 450);
    final overrides = await _withPreferences();
    late WidgetRef widgetRef;
    await openDpad(tester, (context) {
      widgetRef = context as WidgetRef;
      widgetRef.read(playBackModel.notifier).state = _playingWith(_streamsWith(video: const Size(1920, 1080)));
      widgetRef.read(pictureFilledProvider.notifier).pinched(filled: true);
      showPictureSizePicker(context);
    }, overrides: overrides, size: screen);
    final panel = find.byType(PlayerSidePanel);
    expect(find.byType(LookChoiceRow), findsNWidgets(4));
    expect(find.text('No bars, cuts off 20% of this film'), findsOneWidget);
    expect(find.textContaining('This film is shown whole.'), findsOneWidget);
    expect(find.text('Pinched for this film only. Your setting is Automatic.'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectStartsInside(panel);
    walk.expectAllReachable(within: panel);
    await tester.tap(find.widgetWithText(LookChoiceRow, 'Stretch'));
    await tester.pumpAndSettle();
    expect(widgetRef.read(videoPlayerSettingsProvider).pictureSize, PictureSize.stretch);
    expect(widgetRef.read(pictureFilledProvider), isNull, reason: 'picked over the pinch');
  });

  testWidgets('the picture size picker upright says the choice waits for the screen on its side', (tester) async {
    const screen = Size(450, 1000);
    final overrides = await _withPreferences();
    await openDpad(tester, (context) {
      (context as WidgetRef).read(playBackModel.notifier).state = _playingWith(
        _streamsWith(video: const Size(1920, 1080)),
      );
      showPictureSizePicker(context);
    }, overrides: overrides, size: screen);
    expect(find.textContaining('Held upright, the whole picture is always shown.'), findsOneWidget);
    expect(find.text('No bars, cuts off 20% of this film'), findsOneWidget, reason: 'as it will be sideways');
    (await walkDpad(tester)).expectAllReachable(within: find.byType(PlayerSidePanel));
  });

  testWidgets('the area around the camera: a switch of its own, by remote, that leaves the size alone', (tester) async {
    final overrides = await _withPreferences();
    late WidgetRef widgetRef;
    await openDpad(tester, (context) {
      widgetRef = context as WidgetRef;
      showVideoPlayerOptions(context);
    }, overrides: overrides);
    (await walkDpad(tester)).expectAllReachable(within: find.byType(VideoOptions));
    final row = find.ancestor(of: find.text('Use the camera area'), matching: find.byType(FocusButton)).first;
    await tester.ensureVisible(row);
    focusNodeIn(row).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(widgetRef.read(videoPlayerSettingsProvider).cameraArea, isTrue);
    expect(widgetRef.read(videoPlayerSettingsProvider).pictureSize, isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('the quality picker: Auto and the bitrates in words, by remote', (tester) async {
    final playing = (_playing as DirectPlaybackModel).copyWith(
      bitRateOptions: {Bitrate.original: false, Bitrate.auto: true, Bitrate.b8Mbps: false, Bitrate.b720Kbps: false},
    );
    await openDpad(
      tester,
      (context) => openQualityOptions(context),
      overrides: _overrides(const SubtitleTiming(), playing: playing),
    );
    final panel = find.byType(PlayerSidePanel);
    expect(find.widgetWithText(LookChoiceRow, '8 Mbps'), findsOneWidget);
    expect(find.widgetWithText(LookChoiceRow, '720 kbps'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectStartsInside(panel);
    walk.expectAllReachable(within: panel);
  });

  testWidgets('the audio picker: every track by remote, codec and channels under the language', (tester) async {
    await openDpad(
      tester,
      (context) => showAudioSelection(context),
      overrides: _overrides(const SubtitleTiming(), playing: _playingWithAudio),
    );
    final panel = find.byType(PlayerSidePanel);
    expect(find.text('Dolby Digital+ · 5.1'), findsOneWidget);
    expect(find.text('DEFAULT'), findsOneWidget);
    expect(find.text('English'), findsNWidgets(3), reason: 'the language only - in the header and both rows');
    final walk = await walkDpad(tester);
    walk.expectStartsInside(panel);
    walk.expectAllReachable(within: panel);
  });

  testWidgets('upscaling quality on Windows: by remote from the menu, and Best asks film or animation', (tester) async {
    final overrides = await _withPreferences();
    late BuildContext page;
    await openDpad(tester, (context) {
      page = context;
      showVideoPlayerOptions(context);
    }, overrides: overrides);
    final container = ProviderScope.containerOf(page);
    expect(find.text('Upscaling quality'), findsOneWidget);
    expect(find.text('Upscale for'), findsNothing, reason: 'only the trained upscaler asks');
    (await walkDpad(tester)).expectAllReachable(within: find.byType(VideoOptions));

    // OK on the row opens the tiers in the menu's place; a tier takes.
    final row = find.ancestor(of: find.text('Upscaling quality'), matching: find.byType(FocusButton)).first;
    await tester.ensureVisible(row);
    focusNodeIn(row).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final panel = find.byType(PlayerSidePanel);
    for (final tier in ['Off', 'Sharp', 'Best']) {
      expect(find.widgetWithText(LookChoiceRow, tier), findsOneWidget, reason: tier);
    }
    final walk = await walkDpad(tester);
    walk.expectStartsInside(panel);
    walk.expectAllReachable(within: panel);
    await tester.tap(find.widgetWithText(LookChoiceRow, 'Best'));
    await tester.pumpAndSettle();
    expect(container.read(videoPlayerSettingsProvider).upscaling, VideoUpscaling.best);

    // Back in the menu: film or animation, the genres' answer shown.
    container.read(upscalingSubjectProvider.notifier).state = const UpscalingSubject(genresSayAnimation: true);
    showVideoPlayerOptions(page);
    await tester.pumpAndSettle();
    expect(find.text('Upscale for'), findsOneWidget);
    expect(find.text('Automatic (Animation)'), findsOneWidget);
    (await walkDpad(tester)).expectAllReachable(within: find.byType(VideoOptions));
    await tester.tap(find.text('Upscale for'));
    await tester.pumpAndSettle();
    final subjects = await walkDpad(tester);
    subjects.expectStartsInside(panel);
    subjects.expectAllReachable(within: panel);
    await tester.tap(find.widgetWithText(LookChoiceRow, 'Film'));
    await tester.pumpAndSettle();
    expect(container.read(upscalingSubjectProvider).choice, UpscalingContent.film);
    expect(container.read(upscalingSubjectProvider).animation, isFalse, reason: 'the person goes before the genres');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('an interlaced film can have its comb lines left in, with the arrows', (tester) async {
    addTearDown(() => interlacedFilm.value = const InterlacedFilm());
    await _openOptions(tester);
    expect(find.text('Remove comb lines'), findsNothing, reason: 'nothing to remove');
    interlacedFilm.value = const InterlacedFilm(interlaced: true);
    await tester.pumpAndSettle();
    expect(find.text('Remove comb lines'), findsOneWidget);
    (await walkDpad(tester)).expectAllReachable(within: find.byType(VideoOptions));
    await tester.tap(find.text('Remove comb lines'));
    await tester.pumpAndSettle();
    expect(interlacedFilm.value.deinterlace, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a film stepped down says so in the menu, and picking a tier tries it afresh', (tester) async {
    addTearDown(() => upscalingHeldAt.value = null);
    await _openOptions(tester);
    upscalingHeldAt.value = VideoUpscaling.off;
    await tester.pumpAndSettle();
    expect(find.text('Now Off: the graphics card can\'t keep up'), findsOneWidget);
    (await walkDpad(tester)).expectAllReachable(within: find.byType(VideoOptions));
    await tester.tap(find.text('Upscaling quality'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(LookChoiceRow, 'Sharp'));
    await tester.pumpAndSettle();
    expect(upscalingHeldAt.value, isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('no upscaling quality in the menu elsewhere', (tester) async {
    await _openOptions(tester);
    expect(find.text('Reduce banding'), findsOneWidget);
    expect(find.text('Upscaling quality'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  test('debanding is stored, and settings from before it read as off', () {
    final saved = VideoPlayerSettingsModel(debanding: true).toJson();
    expect(VideoPlayerSettingsModel.fromJson(saved).debanding, isTrue);
    final old = Map<String, dynamic>.of(saved)..remove('debanding');
    expect(VideoPlayerSettingsModel.fromJson(old).debanding, isFalse);
  });

  testWidgets('the timing bar opened from the menu takes the remote', (tester) async {
    await pumpDpad(
      tester,
      child: _overPlayer,
      overrides: _overrides(const SubtitleTiming(open: true, pinned: true, delay: Duration(milliseconds: 500))),
    );
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(SubtitleTimingBar));
    walk.expectAllReachable(within: find.byType(SubtitleTimingBar));
  });

  testWidgets('finding the line: the search and every nearby line by remote', (tester) async {
    await pumpDpad(
      tester,
      child: _overPlayer,
      overrides: _overrides(
        SubtitleTiming(
          open: true,
          pinned: true,
          match: SubtitleLineMatch(heardAt: const Duration(seconds: 25), wasPlaying: true, cues: _cues),
        ),
      ),
    );
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(SubtitleTimingBar));
    walk.expectAllReachable(within: find.byType(SubtitleTimingBar));
  });

  testWidgets('tapping the line: Now has the remote, and the rest is reachable', (tester) async {
    final picked = SubtitleLineCandidate(cue: _cues.cues[3], score: 1, delay: Duration.zero);
    await pumpDpad(
      tester,
      child: _overPlayer,
      overrides: _overrides(
        SubtitleTiming(
          open: true,
          pinned: true,
          match: SubtitleLineMatch(
            heardAt: const Duration(seconds: 25),
            wasPlaying: true,
            cues: _cues,
          ).withPicked(picked),
        ),
      ),
    );
    final now = find.widgetWithText(LookButton, 'Now');
    expect(
      FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<LookButton>(),
      tester.widget(now),
    );
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(SubtitleTimingBar));
    // Back steps out of tapping, to the list of lines.
    focusNodeIn(now).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
  });

  // G and H move the subtitles from anywhere in the player - also with the
  // remote resting on one of the timing bar's own buttons, where the number
  // on the bar has to follow.
  testWidgets('G and H with the remote inside the timing bar: the timing and its number move', (tester) async {
    late WidgetRef ref;
    await pumpDpad(
      tester,
      child: Consumer(
        builder: (context, r, _) {
          ref = r;
          return _overPlayer;
        },
      ),
      overrides: _overrides(const SubtitleTiming(open: true, pinned: true)),
    );
    final inside = find.descendant(of: find.byType(SubtitleTimingBar), matching: find.byType(FocusButton));
    focusNodeIn(inside.first).requestFocus();
    await tester.pump();
    final focused = FocusManager.instance.primaryFocus!.context!.widget;
    final inBar = find.descendant(of: find.byType(SubtitleTimingBar), matching: find.byWidget(focused));
    expect(inBar, findsOneWidget, reason: 'the remote is on a button of the bar');
    final before = ref.read(subtitleTimingProvider).delay;
    String shown() => find
        .descendant(of: find.byType(SubtitleTimingBar), matching: find.byType(Text))
        .evaluate()
        .map((e) => (e.widget as Text).data ?? '')
        .join('|');
    final textBefore = shown();

    await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
    await tester.pump();
    expect(ref.read(subtitleTimingProvider).delay, greaterThan(before), reason: 'H moves them later');
    expect(shown(), isNot(textBefore), reason: 'the bar shows the new timing');

    final afterH = ref.read(subtitleTimingProvider).delay;
    await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
    await tester.pump();
    expect(ref.read(subtitleTimingProvider).delay, lessThan(afterH), reason: 'G moves them earlier');
  });
}
