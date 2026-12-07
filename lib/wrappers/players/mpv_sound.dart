import 'package:flutter/foundation.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';

/// The libavfilter audio filters the app's libmpv carries on [platform],
/// by FFmpeg's names. Only these may go into `af`: mpv given a filter its
/// FFmpeg lacks opens the file with no sound at all.
///
/// Measured (chudder-lab/bench/sound_filters/which_filters.py) and read from
/// the build scripts:
/// - Windows: media-kit's libmpv-2.dll (md5 5a49df87) has no audio filter
///   that works. Its `equalizer` is taken, and the sound comes out of it
///   unchanged (levels.py: +6 dB asked, 0 dB measured; the same FFmpeg 9.1
///   built with the filters, bench/sound_filters/build-win64.sh, gives the
///   +6). No compressor, no volume, no pan. Night mode works there through
///   the Dolby night profile only, until a libmpv with the filters ships.
/// - Android with Chudder's own libmpv: equalizer, acompressor, dynaudnorm,
///   loudnorm (buildscripts ffmpeg.sh). media-kit's stock one: unknown, so
///   none.
/// - Linux plays on the system's libmpv, whose FFmpeg has them all.
/// - Apple and the web: none known.
Set<String> mpvAudioFilters([TargetPlatform? platform]) {
  if (kIsWeb) return const {};
  return switch (platform ?? defaultTargetPlatform) {
    TargetPlatform.android =>
      const bool.fromEnvironment('CHUDDER_LIBMPV') ? const {'equalizer', 'acompressor'} : const {},
    TargetPlatform.linux => const {'equalizer', 'acompressor'},
    _ => const {},
  };
}

/// The audio track playing, as far as the sound settings care: its codec
/// (Jellyfin's name: ac3, eac3, dts, truehd, aac...) and its channels.
@immutable
class SoundTrack {
  const SoundTrack({required this.codec, this.channels, this.channelLayout = ''});

  /// [stream] as the server describes it; the "off" entry is no track.
  static SoundTrack? of(AudioStreamModel? stream) {
    if (stream == null || stream.index == AudioStreamModel.no().index) return null;
    return SoundTrack(
      codec: stream.codec.toLowerCase(),
      channels: stream.channels,
      channelLayout: stream.channelLayout,
    );
  }

  final String codec;
  final int? channels;
  final String channelLayout;

  /// Whether the track has a centre channel, where films put the voices:
  /// 3.0, 5.0, 5.1, 6.1, 7.1. Quad (4.0 as four corners) has none; a layout
  /// Jellyfin did not name goes by the count.
  bool get hasCentre {
    final layout = channelLayout.toLowerCase();
    if (layout.isNotEmpty) {
      if (layout == 'quad' || layout.startsWith('stereo') || layout == 'mono' || layout == '2.1') return false;
      if (RegExp(r'^[3-7]\.[01]').hasMatch(layout)) return true;
    }
    return switch (channels) {
      3 || 5 || 6 || 7 || 8 => true,
      _ => false,
    };
  }

  /// The FFmpeg decoders that carry Dolby's own night profile (DRC).
  bool get hasDolbyDrc => codec == 'ac3' || codec == 'eac3';

  /// Whether mpv passes this track through to the receiver as it is, with
  /// [formats] (mpv's audio-spdif names) in effect. A passed-through track
  /// is a bitstream: nothing can be done to its sound, and mpv refuses any
  /// filter on it - with one in `af` it opens the track with no sound.
  bool passedThrough(List<String> formats) {
    if (formats.isEmpty) return false;
    return switch (codec) {
      'ac3' => formats.contains('ac3'),
      'eac3' => formats.contains('eac3'),
      'dts' || 'dca' => formats.contains('dts') || formats.contains('dts-hd'),
      'truehd' || 'mlp' => formats.contains('truehd'),
      // Not known: taken as passed through, so no filter can cost the sound.
      '' => true,
      _ => false,
    };
  }

  @override
  bool operator ==(Object other) =>
      other is SoundTrack && other.codec == codec && other.channels == channels && other.channelLayout == channelLayout;

  @override
  int get hashCode => Object.hash(codec, channels, channelLayout);

  @override
  String toString() => 'SoundTrack($codec, $channels, $channelLayout)';
}

/// How the night mode works on a track, if it can.
enum NightModeWay {
  /// A compressor (acompressor) over every channel.
  compressor,

  /// The Dolby stream's own night profile, applied by its decoder: AC-3 and
  /// E-AC-3, where the libmpv has no compressor.
  dolbyDrc,

  /// Not here: passed through, or nothing in this libmpv that can.
  none,
}

/// Night mode for [track] with [filters] (see [mpvAudioFilters]) when
/// [passthrough] formats are in effect.
NightModeWay nightModeWay(SoundTrack track, List<String> passthrough, Set<String> filters) {
  if (track.passedThrough(passthrough)) return NightModeWay.none;
  if (filters.contains('acompressor')) return NightModeWay.compressor;
  if (track.hasDolbyDrc) return NightModeWay.dolbyDrc;
  return NightModeWay.none;
}

/// Whether dialogue boost can work on [track] here.
bool dialogueBoostWorks(SoundTrack track, List<String> passthrough, Set<String> filters) =>
    !track.passedThrough(passthrough) && filters.contains('equalizer');

/// What mpv is given for the sound settings on one track: the `af` chain,
/// the AC-3 decoder's DRC level (`ad-lavc-ac3drc`, 0 none - mpv's default -
/// to 1 the stream's full night profile) and a gain in dB (`volume-gain`,
/// on top of the user's own volume) that keeps a boost from clipping.
@immutable
class MpvSound {
  const MpvSound({this.af = '', this.ac3drc = 0, this.gainDb = 0});

  final String af;
  final double ac3drc;
  final double gainDb;

  static const none = MpvSound();

  Map<String, String> get properties => {
    'af': af,
    'ad-lavc-ac3drc': ac3drc.toStringAsFixed(1),
    'volume-gain': gainDb.toStringAsFixed(1),
  };

  @override
  bool operator ==(Object other) =>
      other is MpvSound && other.af == af && other.ac3drc == ac3drc && other.gainDb == gainDb;

  @override
  int get hashCode => Object.hash(af, ac3drc, gainDb);

  @override
  String toString() => 'MpvSound(af: "$af", ac3drc: $ac3drc, gain: $gainDb dB)';
}

/// Night mode's compressor, tuned for film (chudder-lab/bench/sound_filters):
/// everything over -24 dBFS (RMS, all channels linked, so the sound does not
/// lean to one side) squeezed 4:1 with a soft knee, then 6 dB back on top.
/// Dialogue, mostly at or under the threshold, comes up about 6 dB; a
/// passage at -10 dBFS comes down about 4.5. 10 ms attack lets the first
/// click of a transient through without pumping; 250 ms release is longer
/// than a syllable, so voices do not breathe.
const nightCompressor =
    'acompressor=threshold=0.063:ratio=4:attack=10:release=250:knee=2.8:makeup=2:link=maximum:detection=rms';

/// Dialogue boost on a track with a centre channel: the voice band of the
/// centre raised, the same band of front left and right lowered - the music
/// and effects that cover the voices. One wide peaking filter each (375 Hz to
/// 6 kHz, around 1.5 kHz): two biquads on three channels, next to nothing.
String _centreBoost(double up, double down) =>
    'equalizer=f=1500:t=o:w=4:g=${_db(up)}:c=FC,equalizer=f=1500:t=o:w=4:g=${_db(-down)}:c=FL+FR';

/// On stereo and mono, where the voices are not apart from the rest: the
/// presence band (around 2.5 kHz) raised, and at high the low rumble under
/// the voices taken down as well.
String _presenceBoost(DialogueBoost boost) => switch (boost) {
  DialogueBoost.off => '',
  DialogueBoost.low => 'equalizer=f=2500:t=o:w=2:g=3',
  DialogueBoost.high => 'equalizer=f=2500:t=o:w=2:g=5,equalizer=f=120:t=o:w=2:g=-4',
};

String _db(double value) => value == value.roundToDouble() ? value.toInt().toString() : value.toStringAsFixed(1);

/// The sound settings as mpv's properties for [track] (null: nothing known
/// about it - music, a file the server told nothing about - and nothing is
/// done), with [passthrough] formats in effect and [filters] in the libmpv.
///
/// Boosting raises peaks, and mpv clips what goes past full scale: each
/// boost takes as much gain off the whole as it adds at its peak, in
/// `volume-gain`, which costs nothing and needs no restart of the chain.
MpvSound mpvSoundFor({
  required SoundTrack? track,
  required bool nightMode,
  required DialogueBoost dialogueBoost,
  required List<String> passthrough,
  required Set<String> filters,
  double? loudnessGainDb,
}) {
  if (track == null || track.passedThrough(passthrough)) return MpvSound.none;
  final chain = <String>[];
  var gain = 0.0;
  if (dialogueBoost != DialogueBoost.off && dialogueBoostWorks(track, passthrough, filters)) {
    if (track.hasCentre) {
      final (up, down) = dialogueBoost == DialogueBoost.high ? (6.0, 4.0) : (3.0, 2.0);
      chain.add(_centreBoost(up, down));
      gain -= up / 2;
    } else {
      chain.add(_presenceBoost(dialogueBoost));
      gain -= dialogueBoost == DialogueBoost.high ? 3 : 1.5;
    }
  }
  var drc = 0.0;
  if (nightMode) {
    switch (nightModeWay(track, passthrough, filters)) {
      case NightModeWay.compressor:
        // After the boost, so it also catches what the boost raised.
        chain.add(nightCompressor);
        // The compressor already holds the peaks down.
        gain = 0;
      case NightModeWay.dolbyDrc:
        drc = 1;
      case NightModeWay.none:
        break;
    }
  }
  gain += loudnessGain(loudnessGainDb);
  return MpvSound(
    af: chain.isEmpty ? '' : 'lavfi=[${chain.join(',')}]',
    ac3drc: drc,
    gainDb: gain.clamp(-96.0, 12.0).toDouble(),
  );
}

/// The gain that brings an item to the loudness every other one is at:
/// Jellyfin's NormalizationGain, measured against -18 LUFS. Lowering goes as
/// far as it says (to -15 dB); raising stops at +6 dB. Films sit well under
/// -18 LUFS and peak near full scale, and mpv clips what a gain pushes past
/// it: +6 is what a film's headroom takes without the explosions breaking up.
double loudnessGain(double? normalizationGain) {
  if (normalizationGain == null || !normalizationGain.isFinite) return 0;
  return normalizationGain.clamp(-15.0, 6.0).toDouble();
}

/// What the sound settings can do on the track playing now, for the
/// player's controls: null while nothing plays through mpv.
@immutable
class SoundAbilities {
  const SoundAbilities({required this.passedThrough, required this.nightMode, required this.dialogueBoost});

  /// The track is bitstreamed to the receiver: nothing touches its sound.
  final bool passedThrough;
  final NightModeWay nightMode;
  final bool dialogueBoost;

  factory SoundAbilities.of(SoundTrack track, List<String> passthrough, Set<String> filters) => SoundAbilities(
    passedThrough: track.passedThrough(passthrough),
    nightMode: nightModeWay(track, passthrough, filters),
    dialogueBoost: dialogueBoostWorks(track, passthrough, filters),
  );

  @override
  bool operator ==(Object other) =>
      other is SoundAbilities &&
      other.passedThrough == passedThrough &&
      other.nightMode == nightMode &&
      other.dialogueBoost == dialogueBoost;

  @override
  int get hashCode => Object.hash(passedThrough, nightMode, dialogueBoost);
}

/// The track playing through mpv, and what can be done to it. Set by the
/// player as tracks and settings change.
abstract final class SoundNow {
  static final abilities = ValueNotifier<SoundAbilities?>(null);
}
