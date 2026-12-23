import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/screens/video_player/components/media_info_tag.dart';
import 'package:chudder/wrappers/players/display_hdr.dart';
import 'package:chudder/wrappers/players/mpv_colour_space_hdr_output.dart';
import 'package:chudder/wrappers/players/video_output_plan.dart';

/// A Mac's screen as the macOS host reports it: whether it can show extended
/// dynamic range, its name, and whether the picture in the layer is in EDR.
class _MacScreen extends HdrPlatform {
  HdrDisplayState state = const HdrDisplayState(hdr: true, name: 'Built-in Retina Display');
  ValueChanged<HdrDisplayState>? _onDisplay;
  ValueChanged<bool>? _onPicture;
  final window = <bool>[];

  @override
  bool get mayOffer => true;

  @override
  Future<bool> supported() async => true;

  @override
  Future<HdrDisplayState> display() async => state;

  @override
  Future<bool> reportsPicture() async => true;

  @override
  Future<bool> setWindowHdr(bool enabled) async {
    window.add(enabled);
    return true;
  }

  @override
  void listen({required ValueChanged<HdrDisplayState> onDisplay, required ValueChanged<bool> onPicture}) {
    _onDisplay = onDisplay;
    _onPicture = onPicture;
  }

  /// The window moved to [next], or its screen changed.
  void moveTo(HdrDisplayState next) {
    state = next;
    _onDisplay!(next);
  }

  /// The layer went in or out of extended dynamic range.
  void picture(bool edr) => _onPicture!(edr);
}

MediaStreamsModel _hdrStreams() => MediaStreamsModel(
  versionStreams: [
    VersionStreamModel(
      name: 'main',
      index: 0,
      id: 'source',
      defaultAudioStreamIndex: null,
      defaultSubStreamIndex: null,
      videoStreams: [
        VideoStreamModel(
          name: 'video',
          codec: 'hevc',
          isDefault: true,
          isExternal: false,
          index: 0,
          width: 3840,
          height: 2160,
          frameRate: 24,
          bitRate: null,
          videoDoViTitle: null,
          videoRangeType: VideoRangeType.hdr10,
        ),
      ],
      audioStreams: const [],
      subStreams: const [],
    ),
  ],
);

/// The HDR model on macOS: the host's facts (screen, EDR) and mpv's own
/// swapchain as the output, read by the same badge and rows as on Windows.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MacScreen screen;
  late List<String> mpv;
  late List<double> gains;
  late PlayerHdr film;
  late MpvColourSpaceHdrOutput output;

  Future<void> settle() async {
    for (var round = 0; round < 4; round++) {
      await film.settled;
      await pumpEventQueue();
    }
  }

  setUp(() async {
    screen = _MacScreen();
    DisplayHdr.debugUsePlatform(screen);
    DisplayHdr.enabled.value = true;
    DisplayHdr.paperWhiteNits.value = 203;
    mpv = [];
    gains = [];
    output = MpvColourSpaceHdrOutput(setProperty: (name, value) async => mpv.add('$name=$value'), onGain: gains.add);
    film = PlayerHdr(output: () => Future.value(output))..attach();
    film.outputReplaced(startsInHdr: output.followsContent);
    // The platform is listened to once it is first asked.
    await DisplayHdr.supported();
  });

  tearDown(() async {
    film.stop();
    await settle();
    film.detach();
    DisplayHdr.enabled.value = true;
    DisplayHdr.paperWhiteNits.value = 203;
    DisplayHdr.display.value = false;
    DisplayHdr.debugUsePlatform(null);
  });

  test('an HDR film on an EDR screen: available at once, active once the layer is in EDR', () async {
    film.content = true;
    film.update();
    await settle();
    expect(DisplayHdr.available.value, isTrue);
    expect(DisplayHdr.display.value, isTrue);
    expect(DisplayHdr.displayName.value, 'Built-in Retina Display');
    expect(mpv, contains('target-colorspace-hint=yes'));
    expect(gains.last, 1, reason: 'as mastered: no brightness shader');
    expect(DisplayHdr.active.value, isFalse, reason: 'not on screen in EDR yet');

    screen.picture(true);
    expect(DisplayHdr.active.value, isTrue);
    screen.picture(false);
    expect(DisplayHdr.active.value, isFalse);
  });

  test('brightness steps change the gain mpv draws HDR with', () async {
    film.content = true;
    film.update();
    await settle();
    screen.picture(true);

    for (final nits in [300.0, 400.0, 800.0, 203.0]) {
      DisplayHdr.paperWhiteNits.value = nits;
      await settle();
      expect(gains.last, closeTo(hdrGainFor(nits), 1e-9));
    }
    expect(hdrGainFor(300), closeTo(1.478, 0.001));
  });

  test('a new mpv context keeps the brightness and the switch as set', () async {
    DisplayHdr.paperWhiteNits.value = 400;
    film.content = true;
    film.update();
    await settle();
    expect(gains.last, closeTo(hdrGainFor(400), 1e-9));

    // The context is made again (the layer switched, a setting changed):
    // the next output starts as the settings are, before any film.
    film.stop();
    await settle();
    gains.clear();
    output = MpvColourSpaceHdrOutput(
      setProperty: (name, value) async => mpv.add('$name=$value'),
      onGain: gains.add,
      hdr: DisplayHdr.enabled.value,
      paperWhiteNits: DisplayHdr.paperWhiteNits.value,
    );
    film.outputReplaced(startsInHdr: output.hdr);
    expect(output.gain, closeTo(hdrGainFor(400), 1e-9));
    expect(output.hintValue, 'yes');

    film.content = true;
    film.update();
    await settle();
    expect(gains.last, closeTo(hdrGainFor(400), 1e-9), reason: 'the next HDR film is drawn brighter at once');

    final off = MpvColourSpaceHdrOutput(setProperty: (_, _) async {}, onGain: (_) {}, hdr: false);
    expect(off.hintValue, 'no', reason: 'a surface made with the switch off stays SDR');
    expect(off.gain, 1);
  });

  test('an SDR film goes without the colour-space hint, the next film starts with it', () async {
    mpv.clear();
    await output.setSdrFilm(true);
    expect(mpv, ['target-colorspace-hint=no']);
    expect(output.hintValue, 'no', reason: 'a surface made during the film too');
    await output.setSdrFilm(false);
    expect(mpv.last, 'target-colorspace-hint=yes');

    await output.setHdr(false);
    mpv.clear();
    await output.setSdrFilm(true);
    await output.setSdrFilm(false);
    expect(mpv, isEmpty, reason: 'HDR is switched off either way');
  });

  test('no HDR film and an output that never comes: the switches carry on', () async {
    final never = PlayerHdr(output: () => Completer<HdrVideoOutput>().future)..attach();
    addTearDown(never.detach);
    never.update();
    never.update();
    await never.settled.timeout(const Duration(seconds: 1));
  });

  test('the HDR switch off gives SDR: no colour-space hint, no gain; the switch stays', () async {
    DisplayHdr.paperWhiteNits.value = 400;
    film.content = true;
    film.update();
    await settle();
    screen.picture(true);
    expect(DisplayHdr.active.value, isTrue);

    mpv.clear();
    DisplayHdr.enabled.value = false;
    await settle();
    expect(mpv, contains('target-colorspace-hint=no'));
    expect(gains.last, 1);
    expect(DisplayHdr.active.value, isFalse, reason: 'mpv tone-maps to SDR');
    expect(DisplayHdr.available.value, isTrue, reason: 'to switch it back on');

    mpv.clear();
    DisplayHdr.enabled.value = true;
    await settle();
    expect(mpv, contains('target-colorspace-hint=yes'));
    expect(gains.last, closeTo(hdrGainFor(400), 1e-9));
  });

  test('an SDR film after an HDR one: nothing to switch, no badge, no switch', () async {
    film.content = true;
    film.update();
    await settle();
    screen.picture(true);

    mpv.clear();
    film.content = false;
    film.update();
    await settle();
    screen.picture(false);
    expect(mpv, isEmpty, reason: 'the swapchain follows the film: SDR for SDR');
    expect(screen.window.last, isFalse, reason: 'the window is let go, so the next HDR film starts afresh');
    expect(DisplayHdr.active.value, isFalse);
    expect(DisplayHdr.available.value, isFalse);
  });

  test('moved to a screen without EDR: SDR; back on the XDR: HDR again', () async {
    film.content = true;
    film.update();
    await settle();
    screen.picture(true);

    screen.moveTo(const HdrDisplayState(hdr: false, name: 'DELL U2415'));
    await settle();
    screen.picture(false);
    expect(mpv.last, isNot('target-colorspace-hint=yes'));
    expect(mpv, contains('target-colorspace-hint=no'));
    expect(DisplayHdr.displayName.value, 'DELL U2415');
    expect(DisplayHdr.available.value, isFalse);
    expect(DisplayHdr.active.value, isFalse);

    screen.moveTo(const HdrDisplayState(hdr: true, name: 'Built-in Retina Display'));
    await settle();
    expect(mpv.where((line) => line.startsWith('target-colorspace-hint')).last, 'target-colorspace-hint=yes');
    expect(DisplayHdr.available.value, isTrue);
  });

  testWidgets('the format chip turns rainbow when the Mac shows the film in EDR', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(child: MediaInfoTag(streams: _hdrStreams())),
        ),
      ),
    );
    await tester.runAsync(() async {
      film.content = true;
      film.update();
      await settle();
    });
    await tester.pump();
    expect(find.byKey(const Key('hdr-rainbow')), findsNothing, reason: 'not in EDR yet');
    screen.picture(true);
    await tester.pump();
    expect(find.byKey(const Key('hdr-rainbow')), findsOneWidget);
  });

  test('the macOS layer plan draws HDR through its own swapchain; Windows through the texture', () {
    final mac = VideoOutputPlan.of(
      android: false,
      television: false,
      hardwareAccel: true,
      layerActive: true,
      macos: true,
    );
    expect(mac.hdr, HdrRoute.colourSpace);
    expect(
      VideoOutputPlan.of(android: false, television: false, hardwareAccel: true, layerActive: false, macos: true).hdr,
      HdrRoute.none,
      reason: 'the texture on a Mac is SDR',
    );
    expect(
      VideoOutputPlan.of(android: false, television: false, hardwareAccel: true, layerActive: false, windows: true).hdr,
      HdrRoute.texture,
    );
    expect(
      VideoOutputPlan.of(android: true, television: true, hardwareAccel: true, layerActive: true).hdr,
      HdrRoute.decoderLayer,
    );
    expect(
      VideoOutputPlan.of(android: true, television: false, hardwareAccel: true, layerActive: true).hdr,
      HdrRoute.surface,
      reason: 'a phone: mpv draws PQ into its own surface',
    );
    expect(
      VideoOutputPlan.of(android: true, television: false, hardwareAccel: true, layerActive: false).hdr,
      HdrRoute.none,
      reason: 'the texture on a phone is SDR',
    );
    expect(VideoOutputPlan.plain.hdr, HdrRoute.none);
  });

  test('the brightness shader goes after the scaling shaders, with its options', () {
    const gain = MpvHdrGain(path: '/cache/mpv-hdr/b.glsl', gain: 1.4778, hlg: false);
    final withGain = mpvPictureShaders(const {'scale': 'bilinear', 'glsl-shaders': ''}, gain, separator: ':');
    expect(withGain, {
      'scale': 'bilinear',
      'glsl-shaders': '/cache/mpv-hdr/b.glsl',
      'glsl-shader-opts': 'chudder_gain=1.4778,chudder_hlg=0,chudder_peak=10000',
    });
    expect(
      withGain.keys.toList().indexOf('glsl-shader-opts'),
      lessThan(withGain.keys.toList().indexOf('glsl-shaders')),
      reason: 'the gain is set before the shader loads',
    );
    expect(
      mpvPictureShaders(const {'glsl-shaders': r'C:\s\a.glsl'}, gain, separator: ';')['glsl-shaders'],
      r'C:\s\a.glsl;/cache/mpv-hdr/b.glsl',
    );
    expect(mpvPictureShaders(const {'glsl-shaders': ''}, null, separator: ':'), {'glsl-shaders': ''});
  });

  test('a PQ film eases into what the screen can show, once that is known', () {
    expect(hdrGainPeakNits(null, 300), 10000, reason: 'no roll-off');
    expect(hdrGainPeakNits(16, 300), 1600);
    expect(hdrGainPeakNits(1.25, 300), 600, reason: 'some highlight stays above white');
    expect(hdrGainPeakNits(1000, 300), 10000);
    const gain = MpvHdrGain(path: 'b.glsl', gain: 2, hlg: false, peakNits: 1600);
    expect(gain.shaderOptions, 'chudder_gain=2.0000,chudder_hlg=0,chudder_peak=1600');
    expect(gain == const MpvHdrGain(path: 'b.glsl', gain: 2, hlg: false), isFalse);
    expect(hdrGainShaderSource, contains('//!PARAM chudder_peak'));
  });

  test('the brightness shader: never darker, and both its parameters change without a new shader', () {
    expect(hdrGainFor(100), 1, reason: 'never darker than mastered');
    expect(hdrGainShaderSource, contains('//!HOOK MAIN'));
    expect(hdrGainShaderSource, contains('//!PARAM chudder_gain'));
    expect(hdrGainShaderSource, contains('//!PARAM chudder_hlg'));
    expect(hdrGainShaderSource, isNot(contains('TYPE DEFINE')), reason: 'PQ to HLG changes only the options');
  });

  test('every platform has its source: Windows and macOS the runner, Android the screen, others none', () {
    for (final (platform, expected) in [
      (TargetPlatform.windows, ChannelHdrPlatform),
      (TargetPlatform.macOS, ChannelHdrPlatform),
      (TargetPlatform.android, AndroidHdrPlatform),
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(HdrPlatform.forThisDevice().runtimeType, expected, reason: '$platform');
    }
    for (final platform in [TargetPlatform.linux, TargetPlatform.iOS]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(identical(HdrPlatform.forThisDevice(), HdrPlatform.none), isTrue, reason: '$platform');
      expect(HdrPlatform.none.mayOffer, isFalse);
    }
    debugDefaultTargetPlatformOverride = null;
  });
}
