import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/util/subtitle_track_selection.dart';

/// Whether [model]'s stream has the item's tracks as the server lists them,
/// each in its place, for a pick to find by position once mpv has read them.
/// A transcode does not: it carries the one audio track the server was asked
/// for and none of the film's subtitles (a text one comes as a file, a
/// picture one is drawn into the video), so the track asked for never turns
/// up and waiting for it only holds the pick up. Picking another track there
/// is asking the server for another stream.
bool listsServerTracks(PlaybackModel model) => model is! TranscodePlaybackModel;

/// The audio and subtitle track mpv opens a file on (its `aid` and `sid`),
/// worked out from the streams the server listed before the file is opened.
///
/// Picked only once mpv had read the file, the audio track was a switch: mpv
/// started the file on its own default, then rebuilt the sound for the one
/// asked for - on a phone or a television half a second at the front of the
/// film, or a moment of the wrong language - and a subtitle mpv chose by
/// itself showed until the app's pick turned it off.
///
/// mpv counts each kind of track from 1 in the file's own order, which is the
/// order the server lists a file's streams in. The pick made once the file is
/// read still runs and puts right anything this got wrong; [auto] leaves the
/// choice to mpv, as before, wherever the file is not the one the server
/// described.
class MpvStartTracks {
  const MpvStartTracks({required this.aid, required this.sid});

  /// mpv's own choice: a file nothing is known about.
  static const auto = MpvStartTracks(aid: 'auto', sid: 'auto');

  /// `auto`, `no`, or mpv's track id (1 and up).
  final String aid;
  final String sid;

  /// The tracks to open with.
  ///
  /// [originalFile]: the stream is the file the server described, track for
  /// track - a direct play. A transcode carries other tracks than the
  /// server's list, or fewer of them; there mpv chooses, as it did.
  ///
  /// [audioStreams] and [subStreams] are the playback model's lists, each
  /// with its "off" entry; [wantedAudio] and [wantedSub] the model's picks.
  /// A subtitle file is loaded next to the stream once it is open, so the
  /// stream itself opens with none: a subtitle of its own mpv took would show
  /// until then.
  static MpvStartTracks resolve({
    required bool originalFile,
    required List<AudioStreamModel>? audioStreams,
    required AudioStreamModel? wantedAudio,
    required List<SubStreamModel>? subStreams,
    required SubStreamModel? wantedSub,
  }) {
    if (!originalFile) return auto;
    return MpvStartTracks(
      aid: _audio(audioStreams, wantedAudio),
      sid: _subtitle(subStreams, wantedSub),
    );
  }

  static String _audio(
    List<AudioStreamModel>? streams,
    AudioStreamModel? wanted,
  ) {
    if (streams == null || wanted == null) return 'auto';
    if (wanted.index == AudioStreamModel.no().index) return 'no';
    final fileTracks = streams
        .where((stream) => stream.index != AudioStreamModel.no().index)
        .toList();
    final position = fileTracks.indexWhere(
      (stream) => stream.index == wanted.index,
    );
    return position < 0 ? 'auto' : '${position + 1}';
  }

  static String _subtitle(
    List<SubStreamModel>? streams,
    SubStreamModel? wanted,
  ) {
    if (streams == null) return 'auto';
    if (wanted == null || wanted.index == SubStreamModel.no().index) {
      return 'no';
    }
    final position = containerIndexOf(
      containerSubtitleStreams(streams),
      wanted,
    );
    // A subtitle file, or one the list does not hold: none until it is there.
    return position < 0 ? 'no' : '${position + 1}';
  }

  @override
  bool operator ==(Object other) =>
      other is MpvStartTracks && other.aid == aid && other.sid == sid;

  @override
  int get hashCode => Object.hash(aid, sid);

  @override
  String toString() => 'aid=$aid sid=$sid';
}
