import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';

/// Where the server hands out a subtitle track of what plays as a file of
/// its own; null when it does not.
typedef SubtitleCopyAddress = String? Function(PlaybackModel playback, SubStreamModel stream);

/// The text formats that are the same as a file: lines and their times. A
/// styled (ASS) track may need the fonts inside the film, and a picture track
/// is the app's to read (see PgsSubtitlesNotifier).
const _plainTextCodecs = {'srt', 'subrip', 'mov_text'};

/// Whether the server's copy of [stream] can stand in for the track inside
/// the film: a plain text track of a film played as it is from the server.
bool hasSubtitleServerCopy(PlaybackModel playback, SubStreamModel stream) =>
    playback is DirectPlaybackModel &&
    (Uri.tryParse(playback.media?.url ?? '')?.isScheme('http') == true ||
        Uri.tryParse(playback.media?.url ?? '')?.isScheme('https') == true) &&
    stream.index >= 0 &&
    !stream.isExternal &&
    _plainTextCodecs.contains(stream.codec.toLowerCase());

/// How a pick through [pickSubtitleServerCopy] ended.
enum SubtitleCopyPick {
  /// The copy is on.
  selected,

  /// Another pick was made meanwhile.
  overtaken,

  /// No copy, or not in time: the track inside the film is to be picked.
  notUsed,
}

/// Switches a playing film to a text track inside it by way of the server's
/// copy of that track.
///
/// mpv keeps no packets of a track that is off. Switched on, it throws away
/// all it has buffered, goes back in the film (ten seconds, for a subtitle)
/// and reads it again, sound and picture too: measured, the film stood still
/// for half a second on a local network and up to five on a slower line. A
/// file is read next to the film, which plays on.
///
/// Only while the film plays ([started]): before that nothing stands still,
/// and the film opens on its track. Not when mpv is on the track already, nor
/// when the film's own times do not start at zero ([startTime]), which the
/// copy's would be off by.
///
/// The first time a track of a film is asked for the server may have to read
/// the whole film for it. After [patience] the track inside the film is picked
/// after all; [load] goes on, so that a later pick finds the copy in.
Future<SubtitleCopyPick> pickSubtitleServerCopy({
  required String? address,
  required bool started,
  required String trackId,
  required Future<String?> Function(String property) property,
  required Future<String?> Function(String address) load,
  required Future<void> Function(String id) select,
  required bool Function() overtaken,
  Duration patience = const Duration(seconds: 3),
}) async {
  if (address == null || address.isEmpty || !started) return SubtitleCopyPick.notUsed;
  if (await property('sid') == trackId) return SubtitleCopyPick.notUsed;
  final startTime = double.tryParse(await property('demuxer-start-time') ?? '');
  if (startTime == null || startTime.abs() > 0.1) return SubtitleCopyPick.notUsed;
  if (overtaken()) return SubtitleCopyPick.overtaken;
  // Awaited in a future of its own: one that is a Future<String> underneath
  // takes no null from onTimeout.
  Future<String?> loading() async => await load(address);
  final id = await loading().timeout(patience, onTimeout: () => null);
  if (overtaken()) return SubtitleCopyPick.overtaken;
  if (id == null) return SubtitleCopyPick.notUsed;
  await select(id);
  return SubtitleCopyPick.selected;
}
