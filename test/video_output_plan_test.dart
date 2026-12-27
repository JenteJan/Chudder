// Where mpv's picture goes, and how it is decoded, on each kind of device.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';
import 'package:chudder/wrappers/players/video_output_plan.dart';

VideoOutputPlan _plan({
  bool android = true,
  bool television = false,
  bool hardwareAccel = true,
  bool layerActive = false,
  bool macos = false,
}) => VideoOutputPlan.of(
  android: android,
  television: television,
  hardwareAccel: hardwareAccel,
  layerActive: layerActive,
  macos: macos,
);

void main() {
  group('VideoOutputPlan', () {
    test('desktop and web keep media_kit\'s own choices', () {
      for (final hardwareAccel in [true, false]) {
        for (final layerActive in [true, false]) {
          expect(_plan(android: false, hardwareAccel: hardwareAccel, layerActive: layerActive), VideoOutputPlan.plain);
        }
      }
      expect(VideoOutputPlan.plain.layer, isFalse);
      expect(VideoOutputPlan.plain.hwdec, isNull);
      expect(VideoOutputPlan.plain.hwdecFallback, isNull);
    });

    test('Windows with hardware acceleration off draws on the processor, without HDR', () {
      VideoOutputPlan windows({required bool hardwareAccel}) => VideoOutputPlan.of(
        android: false,
        television: false,
        windows: true,
        hardwareAccel: hardwareAccel,
        layerActive: false,
      );
      expect(windows(hardwareAccel: true).hdr, HdrRoute.texture);
      expect(windows(hardwareAccel: true).software, isFalse);
      final software = windows(hardwareAccel: false);
      expect(software.hdr, HdrRoute.none);
      expect(software.software, isTrue);
      expect(software.mpvDraws, isTrue, reason: 'libass draws there too');
    });

    test('macOS without its layer, or with the older renderer: the texture, drawn with gpu', () {
      for (final hardwareAccel in [true, false]) {
        expect(_plan(android: false, macos: true, hardwareAccel: hardwareAccel), VideoOutputPlan.macosTexture);
      }
      final older = VideoOutputPlan.of(
        android: false,
        television: false,
        hardwareAccel: true,
        layerActive: true,
        macos: true,
        renderer: 'gpu',
      );
      expect(older, VideoOutputPlan.macosTexture);
      expect(older.usesTexture, isTrue);
      expect(older.textureRenderer, 'gpu', reason: 'as the texture always was on a Mac');
      expect(older.hdr, HdrRoute.none);
    });

    test('macOS in its layer: gpu-next through MoltenVK, VideoToolbox, no size property', () {
      final plan = _plan(android: false, macos: true, layerActive: true);
      expect(plan.layer, isTrue);
      expect(plan.vo, 'gpu-next');
      expect(plan.usesTexture, isFalse);
      expect(plan.mpvDraws, isTrue);
      expect(plan.timedRelease, isFalse);
      expect(plan.hwdec, 'videotoolbox');
      expect(plan.hwdecFallback, isNull);
      expect(plan.layerOptions, {'gpu-api': 'vulkan', 'gpu-context': 'moltenvk', 'target-colorspace-hint': 'yes'});
      expect(plan.layerSizeProperty, isNull);
      expect(_plan(android: false, macos: true, layerActive: true, hardwareAccel: false).hwdec, isNull);
      expect(plan, _plan(android: false, macos: true, layerActive: true));
      expect(plan == _plan(layerActive: true), isFalse);
    });

    test('Android\'s layer keeps its size property and needs no options', () {
      final plan = _plan(layerActive: true);
      expect(plan.layerOptions, isEmpty);
      expect(plan.layerSizeProperty, 'android-surface-size');
    });

    test('a phone decodes without a copy through mpv\'s renderer', () {
      final plan = _plan();
      expect(plan.hwdec, 'mediacodec');
      expect(plan.textureVo, isNull, reason: 'media_kit\'s gpu output: the AImageReader path');
      expect(plan.hwdecFallback, 'auto-safe');
      expect(plan.mpvDraws, isTrue);
      expect(plan.usesTexture, isTrue);
    });

    test('a phone with hardware decoding off asks for no decoder', () {
      final plan = _plan(hardwareAccel: false);
      expect(plan.hwdec, isNull, reason: 'media_kit then sets hwdec=no');
      expect(plan.hwdecFallback, isNull);
    });

    test('a television hands frames straight to the screen, as before', () {
      final plan = _plan(television: true);
      expect(plan.textureVo, 'mediacodec_embed');
      expect(plan.hwdec, 'mediacodec');
      expect(plan.hwdecFallback, isNull, reason: 'mediacodec_embed has no copy path to fall to');
      expect(plan.mpvDraws, isFalse);
      expect(plan.layer, isFalse);
      expect(_plan(television: true, layerActive: true).layer, isTrue);
      expect(_plan(television: true, layerActive: true).usesTexture, isFalse);
    });

    test('frames that go straight to the screen are timed by a smoothed audio clock', () {
      // A television's mediacodec_embed: in the layer and through the texture.
      expect(_plan(television: true, layerActive: true).audioClockSmoothing, 100);
      expect(_plan(television: true).audioClockSmoothing, 100);
      // Where mpv draws, mpv's default: every reading as it comes.
      expect(_plan().audioClockSmoothing, 0);
      expect(_plan(layerActive: true).audioClockSmoothing, 0);
      expect(_plan(television: true, hardwareAccel: false).audioClockSmoothing, 0);
      expect(VideoOutputPlan.plain.audioClockSmoothing, 0);
    });

    test('frames that go straight to the screen go timed to a refresh of their own', () {
      // A television's mediacodec_embed: in the layer and through the texture.
      expect(_plan(television: true, layerActive: true).timedRelease, isTrue);
      expect(_plan(television: true).timedRelease, isTrue);
      // Where mpv draws, its own swap chain paces the frames.
      expect(_plan().timedRelease, isFalse);
      expect(_plan(layerActive: true).timedRelease, isFalse);
      expect(_plan(television: true, hardwareAccel: false).timedRelease, isFalse);
      expect(VideoOutputPlan.plain.timedRelease, isFalse);
    });

    test('the layer asks for every codec MediaCodec decodes, MPEG-2 and MPEG-4 too', () {
      // No media_kit controller there to set the list, and mpv's own leaves
      // those two out: a DVD on a television had sound and no picture.
      expect(_plan(television: true, layerActive: true).hwdecCodecs?.split(','), containsAll(hardwareDecodedCodecs));
      expect(_plan(layerActive: true).hwdecCodecs?.split(','), containsAll(['mpeg2video', 'mpeg4', 'h264', 'hevc']));
      expect(_plan(television: true).hwdecCodecs, isNull, reason: 'media_kit sets it with its texture');
      expect(VideoOutputPlan.plain.hwdecCodecs, isNull);
    });

    test('a television without hardware decoding has neither the embed nor the layer', () {
      expect(_plan(television: true, hardwareAccel: false, layerActive: true), VideoOutputPlan.plain);
    });
  });

  group('needsHwdecFallback', () {
    bool check({
      String? requested = 'mediacodec',
      String? fallback = 'auto-safe',
      String current = 'no',
      String codec = 'hevc',
      String vo = 'gpu',
    }) => needsHwdecFallback(
      requested: requested,
      fallback: fallback,
      current: current,
      codec: codec,
      vo: vo,
      expectedVo: 'gpu',
    );

    test('software decoding of a hardware codec falls back', () {
      expect(check(), isTrue);
      expect(check(codec: 'H264'), isTrue);
    });

    test('the zero-copy decoder running is left alone', () {
      expect(check(current: 'mediacodec'), isFalse);
    });

    test('no decoder at all is nothing to judge', () {
      expect(check(current: ''), isFalse);
    });

    test('a codec the hardware never takes decodes in software anyway', () {
      expect(check(codec: 'theora'), isFalse);
      expect(check(codec: 'prores'), isFalse);
    });

    test('not judged while the output has no surface yet', () {
      expect(check(vo: 'null'), isFalse);
      expect(check(vo: ''), isFalse);
    });

    test('nothing to fall back to, or already there', () {
      expect(check(fallback: null), isFalse);
      expect(check(requested: null), isFalse);
      expect(check(requested: 'auto-safe'), isFalse);
    });
  });

  group('the mpv context kept for the next file', () {
    final settings = VideoPlayerSettingsModel();

    test('kept while the picture goes where it went', () {
      for (final layerActive in [true, false]) {
        final plan = _plan(layerActive: layerActive);
        expect(LibMPV.keepsContext(settings, plan, settings, plan), isTrue);
      }
    });

    test('made again once the layer setting has been switched, either way', () {
      final inLayer = _plan(layerActive: true);
      final inTexture = _plan(layerActive: false);
      expect(inLayer.layer, isTrue);
      expect(inTexture.usesTexture, isTrue);
      // Off: the screen is made again opaque, and a context still drawing
      // into the layer drew over the app's own picture and controls.
      expect(LibMPV.keepsContext(settings, inLayer, settings, inTexture), isFalse);
      expect(LibMPV.keepsContext(settings, inTexture, settings, inLayer), isFalse);
    });
  });
}
