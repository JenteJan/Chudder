// What mpv is told as items and settings change, with a player that only
// takes note: ReplayGain per song and never for a film, the watch over
// upscaling, and a browser's player, which cannot pick an audio track.

import 'package:flutter/foundation.dart';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mpv;

import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';
import 'package:chudder/wrappers/players/mpv_sound.dart';
import 'package:chudder/wrappers/players/video_output_plan.dart';

class _Native implements mpv.NativePlayer {
  final told = <String, String>{};
  final asked = <String>[];

  @override
  Future<void> setProperty(String property, String value, {bool waitForInitialization = true}) async =>
      told[property] = value;

  @override
  Future<String> getProperty(String property, {bool waitForInitialization = true}) async {
    asked.add(property);
    return '';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// Not mpv, as in a browser: no list of tracks, and none can be picked.
class _Browser implements mpv.PlatformPlayer {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Player implements mpv.Player {
  _Player(this.platform);

  @override
  final mpv.PlatformPlayer platform;

  @override
  mpv.PlayerState state = const mpv.PlayerState(duration: Duration(hours: 2));

  @override
  Future<void> setAudioTrack(mpv.AudioTrack track) async => throw UnsupportedError('only with AudioTrack.uri on web');

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

AudioModel _song(String id, double? gain) => AudioModel(
  name: id,
  id: id,
  normalizationGain: gain,
  overview: const OverviewModel(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: const UserData(),
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
);

AudioStreamModel _audio(int index) => AudioStreamModel(
  displayTitle: 'Audio $index',
  name: '',
  codec: 'aac',
  isDefault: index == 1,
  isExternal: false,
  index: index,
  language: 'eng',
  channelLayout: 'stereo',
  sampleRate: 48000,
  channels: 2,
  bitRate: null,
  bitDepth: null,
  profile: null,
  spatialFormat: null,
);

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  ({LibMPV player, _Native native}) withMpv() {
    final native = _Native();
    return (player: LibMPV()..debugMpv = _Player(native), native: native);
  }

  group('ReplayGain', () {
    (String?, String?, String?) gainOf(_Native native) => (
      native.told['replaygain'],
      native.told['replaygain-fallback'],
      native.told['replaygain-preamp'],
    );
    const none = ('no', '0.0', '0.0');
    final loud = VideoPlayerSettingsModel(replayGainVolumeLevel: ReplayGainVolumeLevel.loud);

    test('is set for each song, and off for a film whatever the level', () async {
      final (:player, :native) = withMpv();
      player.refreshSettings(loud);
      await player.applyReplayGainForItem(_song('quiet', -9));
      expect(gainOf(native), ('track', '-1.0', '8.0'));
      await player.applyReplayGainForItem(_song('unmeasured', null));
      expect(gainOf(native), ('track', '8.0', '8.0'));
      await player.applyReplayGainForItem(_song('broken', double.nan));
      expect(gainOf(native), ('track', '8.0', '8.0'));
      await player.applyReplayGain(null);
      expect(gainOf(native), none, reason: 'the level is for music');
    });

    test('switched off, or to another level, is heard in the song playing', () async {
      final (:player, :native) = withMpv();
      await player.applyReplayGainForItem(_song('one', -9));
      expect(gainOf(native), ('track', '-9.0', '0.0'));
      await player.applySoundSettings(loud);
      expect(gainOf(native), ('track', '-1.0', '8.0'));
      await player.applySoundSettings(loud.copyWith(enableReplayGain: false));
      expect(gainOf(native), none);
    });

    test('a changed level leaves the film playing alone', () async {
      final (:player, :native) = withMpv();
      await player.applyReplayGain(null);
      await player.applySoundSettings(loud);
      expect(gainOf(native), none);
      expect(mpvReplayGain(loud), containsPair('replaygain-fallback', '0.0'));
    });
  });

  test('upscaling put on in the middle of a film is watched as well', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    fakeAsync((async) {
      final (:player, :native) = withMpv();
      player.setUpscaling(VideoUpscaling.off, animation: false, poorFile: false);
      async.elapse(const Duration(seconds: 3));
      expect(native.asked, isNot(contains('frame-drop-count')));
      player.setUpscaling(VideoUpscaling.best, animation: false, poorFile: false);
      async.elapse(const Duration(seconds: 3));
      expect(native.asked, contains('frame-drop-count'));

      // Off and on again.
      player.setUpscaling(VideoUpscaling.off, animation: false, poorFile: false);
      async.elapse(const Duration(seconds: 1));
      native.asked.clear();
      async.elapse(const Duration(seconds: 3));
      expect(native.asked, isNot(contains('frame-drop-count')));
      player.setUpscaling(VideoUpscaling.best, animation: false, poorFile: false);
      async.elapse(const Duration(seconds: 3));
      expect(native.asked, contains('frame-drop-count'));
    });
  });

  test('upscaling put on with nothing open watches nothing', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    fakeAsync((async) {
      final native = _Native();
      final player = LibMPV()..debugMpv = (_Player(native)..state = const mpv.PlayerState());
      player.setUpscaling(VideoUpscaling.best, animation: false, poorFile: false);
      async.elapse(const Duration(seconds: 3));
      expect(native.asked, isEmpty);
    });
  });

  test('a browser is left to play the track the server sends', () async {
    final player = LibMPV()..debugMpv = _Player(_Browser());
    final streams = [_audio(1), _audio(2)];
    final model = DirectPlaybackModel(
      item: _song('film', null),
      media: const Media(url: 'film'),
      mediaStreams: MediaStreamsModel(
        versionStreamIndex: 0,
        versionStreams: [
          VersionStreamModel(
            name: 'film',
            index: 0,
            defaultAudioStreamIndex: 1,
            defaultSubStreamIndex: -1,
            videoStreams: const [],
            audioStreams: streams,
            subStreams: const [],
          ),
        ],
      ),
    );
    expect(await player.setAudioTrack(streams.last, model), 2);
    expect(await player.setAudioTrack(AudioStreamModel.no(), model), -1);
  });

  test('a setting the player is made with does not hold the others back', () async {
    final (:player, :native) = withMpv();
    // libass waits for the next player; the level is heard in the next song.
    player.refreshSettings(
      VideoPlayerSettingsModel(useLibass: true, replayGainVolumeLevel: ReplayGainVolumeLevel.loud),
    );
    await player.applyReplayGainForItem(_song('one', -9));
    expect(native.told['replaygain-preamp'], '8.0');
  });

  test('without hardware decoding the layer is told so', () {
    VideoOutputPlan plan({required bool hardwareAccel, bool macos = false}) => VideoOutputPlan.of(
      android: !macos,
      macos: macos,
      television: false,
      hardwareAccel: hardwareAccel,
      layerActive: true,
    );
    for (final macos in [false, true]) {
      final off = plan(hardwareAccel: false, macos: macos);
      expect(off.layer, isTrue);
      expect(off.layerHwdec, 'no');
      expect(plan(hardwareAccel: true, macos: macos).layerHwdec, isNot('no'));
    }
  });
}
