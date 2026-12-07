// Night mode and dialogue boost as mpv's properties: only filters the
// libmpv has, nothing at all on a track passed through to the receiver, and
// headroom taken for what a boost raises.

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/wrappers/players/mpv_sound.dart';

const _ac3 = SoundTrack(codec: 'ac3', channels: 6, channelLayout: '5.1');
const _dts = SoundTrack(codec: 'dts', channels: 6, channelLayout: '5.1(side)');
const _aac = SoundTrack(codec: 'aac', channels: 2, channelLayout: 'stereo');
const _all = {'equalizer', 'acompressor'};

MpvSound _sound(
  SoundTrack? track, {
  bool night = false,
  DialogueBoost boost = DialogueBoost.off,
  List<String> passthrough = const [],
  Set<String> filters = _all,
}) => mpvSoundFor(track: track, nightMode: night, dialogueBoost: boost, passthrough: passthrough, filters: filters);

void main() {
  test('everything off sets nothing', () {
    expect(_sound(_ac3), MpvSound.none);
    expect(MpvSound.none.properties, {'af': '', 'ad-lavc-ac3drc': '0.0', 'volume-gain': '0.0'});
  });

  test('music and unknown tracks are left alone', () {
    expect(_sound(null, night: true, boost: DialogueBoost.high), MpvSound.none);
  });

  test('night mode is the compressor where the libmpv has one', () {
    final sound = _sound(_dts, night: true);
    expect(sound.af, 'lavfi=[$nightCompressor]');
    expect(sound.ac3drc, 0);
  });

  test('without a compressor, a Dolby track uses its own night profile and others get nothing', () {
    const windows = <String>{};
    expect(_sound(_ac3, night: true, filters: windows), const MpvSound(ac3drc: 1));
    expect(_sound(const SoundTrack(codec: 'eac3', channels: 6), night: true, filters: windows).ac3drc, 1);
    expect(_sound(_dts, night: true, filters: windows), MpvSound.none);
    expect(nightModeWay(_dts, const [], windows), NightModeWay.none);
    expect(nightModeWay(_ac3, const [], windows), NightModeWay.dolbyDrc);
  });

  test('dialogue boost raises the centre and lowers the fronts on surround, with headroom', () {
    final low = _sound(_ac3, boost: DialogueBoost.low);
    expect(low.af, 'lavfi=[equalizer=f=1500:t=o:w=4:g=3:c=FC,equalizer=f=1500:t=o:w=4:g=-2:c=FL+FR]');
    expect(low.gainDb, -1.5);
    final high = _sound(_dts, boost: DialogueBoost.high);
    expect(high.af, 'lavfi=[equalizer=f=1500:t=o:w=4:g=6:c=FC,equalizer=f=1500:t=o:w=4:g=-4:c=FL+FR]');
    expect(high.gainDb, -3);
  });

  test('dialogue boost on stereo lifts the voice range', () {
    expect(_sound(_aac, boost: DialogueBoost.low).af, 'lavfi=[equalizer=f=2500:t=o:w=2:g=3]');
    final high = _sound(_aac, boost: DialogueBoost.high);
    expect(high.af, 'lavfi=[equalizer=f=2500:t=o:w=2:g=5,equalizer=f=120:t=o:w=2:g=-4]');
    expect(high.gainDb, -3);
  });

  test('both: the boost first, then the compressor, which holds the peaks itself', () {
    final both = _sound(_ac3, night: true, boost: DialogueBoost.high);
    expect(both.af, startsWith('lavfi=[equalizer=f=1500'));
    expect(both.af, endsWith('$nightCompressor]'));
    expect(both.gainDb, 0);
  });

  test('a track passed through gets no filter, which would cost it its sound', () {
    expect(_sound(_ac3, night: true, boost: DialogueBoost.high, passthrough: ['ac3']), MpvSound.none);
    expect(_sound(_dts, night: true, passthrough: ['dts-hd']), MpvSound.none);
    expect(_sound(const SoundTrack(codec: 'truehd'), night: true, passthrough: ['truehd']), MpvSound.none);
    // Not in the list: decoded, so the filters apply.
    expect(_sound(_dts, night: true, passthrough: ['ac3', 'eac3']).af, isNotEmpty);
    // A codec nobody named is taken as passed through when anything is.
    expect(_sound(const SoundTrack(codec: ''), night: true, passthrough: ['ac3']), MpvSound.none);
    expect(SoundAbilities.of(_ac3, const ['ac3'], _all).passedThrough, isTrue);
  });

  test('only the filters each platform\'s libmpv carries', () {
    addTearDown(() => MpvAudioFilters.probed.value = null);
    expect(mpvAudioFilters(TargetPlatform.linux), {'equalizer', 'acompressor'});
    // Android's depends on the libmpv built in (CHUDDER_LIBMPV); without it, what a probe found.
    expect(mpvAudioFilters(TargetPlatform.android), isEmpty);
    expect(mpvAudioFilters(TargetPlatform.iOS), isEmpty);
    expect(mpvAudioFilters(TargetPlatform.macOS), isEmpty);
    // Windows: none until the probe has run, then what it found.
    expect(mpvAudioFilters(TargetPlatform.windows), isEmpty);
    MpvAudioFilters.probed.value = const {'equalizer', 'acompressor'};
    expect(mpvAudioFilters(TargetPlatform.windows), {'equalizer', 'acompressor'});
    expect(nightModeWay(_dts, const [], mpvAudioFilters(TargetPlatform.windows)), NightModeWay.compressor);
    // Without the equalizer there is no dialogue boost.
    expect(_sound(_ac3, boost: DialogueBoost.high, filters: const {}), MpvSound.none);
    expect(dialogueBoostWorks(_ac3, const [], const {}), isFalse);
  });

  group('probe verdict', () {
    test('a filter that plays the tone and does its part passes', () {
      expect(filtersPassing(0.25, {'acompressor': 0.25, 'equalizer': 0.499}), {'acompressor', 'equalizer'});
    });

    test('a missing filter leaves no sound and fails', () {
      // media-kit's Windows DLL: no compressor.
      expect(filtersPassing(0.25, {'acompressor': null, 'equalizer': 0.499}), {'equalizer'});
    });

    test('an equalizer that leaves the tone as it was fails', () {
      // media-kit's Windows DLL: the equalizer is taken, the sound unchanged.
      expect(filtersPassing(0.25, {'acompressor': 0.25, 'equalizer': 0.25}), {'acompressor'});
    });

    test('nothing passes when the plain tone did not play', () {
      expect(filtersPassing(null, {'acompressor': 0.25, 'equalizer': 0.5}), isEmpty);
      expect(filtersPassing(0, {'acompressor': 0.25, 'equalizer': 0.5}), isEmpty);
    });

    test('a filter that changes the tone where it should not fails', () {
      expect(filtersPassing(0.25, {'acompressor': 0.1, 'equalizer': 1.0}), isEmpty);
    });
  });

  test('a centre channel is told from the layout, else from the count', () {
    expect(const SoundTrack(codec: 'aac', channelLayout: 'stereo').hasCentre, isFalse);
    expect(const SoundTrack(codec: 'aac', channelLayout: 'quad', channels: 4).hasCentre, isFalse);
    expect(const SoundTrack(codec: 'ac3', channelLayout: '5.1(side)').hasCentre, isTrue);
    expect(const SoundTrack(codec: 'truehd', channelLayout: '7.1').hasCentre, isTrue);
    expect(const SoundTrack(codec: 'dts', channels: 6).hasCentre, isTrue);
    expect(const SoundTrack(codec: 'opus', channels: 2).hasCentre, isFalse);
  });

  test('the "off" audio entry is no track', () {
    expect(SoundTrack.of(AudioStreamModel.no()), isNull);
    expect(SoundTrack.of(null), isNull);
  });

  test('the settings are stored, and settings from before them read as off', () {
    final saved = VideoPlayerSettingsModel(nightMode: true, dialogueBoost: DialogueBoost.high).toJson();
    final back = VideoPlayerSettingsModel.fromJson(saved);
    expect(back.nightMode, isTrue);
    expect(back.dialogueBoost, DialogueBoost.high);
    final old = Map<String, dynamic>.of(saved)
      ..remove('nightMode')
      ..remove('dialogueBoost');
    expect(VideoPlayerSettingsModel.fromJson(old).nightMode, isFalse);
    expect(VideoPlayerSettingsModel.fromJson(old).dialogueBoost, DialogueBoost.off);
    expect(VideoPlayerSettingsModel.fromJson({...saved, 'dialogueBoost': 'loudest'}).dialogueBoost, DialogueBoost.off);
  });

  test('the boost row steps off, low, high, off', () {
    expect(DialogueBoost.off.next, DialogueBoost.low);
    expect(DialogueBoost.low.next, DialogueBoost.high);
    expect(DialogueBoost.high.next, DialogueBoost.off);
  });

  test('same volume across films: the gain the server measured, raising no more than 6 dB', () {
    expect(loudnessGain(null), 0);
    expect(loudnessGain(double.nan), 0);
    expect(loudnessGain(-7.25), -7.25);
    expect(loudnessGain(-40), -15);
    expect(loudnessGain(11), 6);
    MpvSound loud(SoundTrack? track, {List<String> passthrough = const [], DialogueBoost boost = DialogueBoost.off}) =>
        mpvSoundFor(
          track: track,
          nightMode: false,
          dialogueBoost: boost,
          passthrough: passthrough,
          filters: _all,
          loudnessGainDb: 4,
        );
    expect(loud(_ac3), const MpvSound(gainDb: 4));
    // On top of a boost's headroom.
    expect(loud(_ac3, boost: DialogueBoost.high).gainDb, 1);
    // Nothing to scale in a bitstream, and music has its own (ReplayGain).
    expect(loud(_ac3, passthrough: ['ac3']), MpvSound.none);
    expect(loud(null), MpvSound.none);
  });

  test('same volume across films is off unless chosen, and stored', () {
    expect(VideoPlayerSettingsModel().matchFilmLoudness, isFalse);
    final saved = VideoPlayerSettingsModel(matchFilmLoudness: true).toJson();
    expect(VideoPlayerSettingsModel.fromJson(saved).matchFilmLoudness, isTrue);
  });
}
