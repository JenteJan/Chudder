import 'package:collection/collection.dart';

import 'package:chudder/models/items/media_streams_model.dart';

/// An audio-description track: a narrator describing the picture, for blind
/// and partially sighted viewers. Releases name it rather than flag it.
bool isDescribedAudio(AudioAndSubStreamModel stream) {
  final text = '${stream.name} ${stream.displayTitle}'.toLowerCase();
  return text.contains('descriptive') ||
      text.contains('description') ||
      text.contains('described') ||
      RegExp(r'\b(ad|dvs)\b').hasMatch(text);
}

/// [defaultIndex], unless that is an audio-description track and another in
/// the same language is there to play instead.
///
/// Some releases flag the described track as the file's default, and the
/// server follows the flag: a show then started narrated, and every episode
/// after it carried the narration on. Nobody gets one without asking for it.
int? avoidDescribedAudio(List<AudioAndSubStreamModel>? streams, int? defaultIndex) {
  if (streams == null) return defaultIndex;
  final chosen = streams.firstWhereOrNull((stream) => stream.index == defaultIndex);
  if (chosen == null || !isDescribedAudio(chosen)) return defaultIndex;
  final plain = streams.where((stream) => !isDescribedAudio(stream));
  // Only a track that may be in the described one's language: a plain track
  // in another language (the Japanese original under an English described
  // default) is not a stand-in for it. A track that names no language might
  // be the same one, so it may stand in when no named match is there.
  bool unnamed(String? language) => language == null || language.isEmpty || language == 'und';
  return (plain.firstWhereOrNull((stream) => stream.language == chosen.language) ??
              plain.firstWhereOrNull((stream) => unnamed(stream.language) || unnamed(chosen.language)))
          ?.index ??
      defaultIndex;
}

int? selectAudioStream(
  bool rememberAudioSelection,
  AudioAndSubStreamModel? previousStream,
  List<AudioAndSubStreamModel>? currentStream,
  int? defaultStream,
) {
  if (!rememberAudioSelection) {
    return defaultStream;
  }
  return _selectStream(previousStream, currentStream, defaultStream);
}

int? selectSubStream(
  bool rememberSubSelection,
  AudioAndSubStreamModel? previousStream,
  List<AudioAndSubStreamModel>? currentStream,
  int? defaultStream,
) {
  if (!rememberSubSelection) {
    return defaultStream;
  }
  return _selectStream(previousStream, currentStream, defaultStream);
}

int? _selectStream(
  AudioAndSubStreamModel? previousStream,
  List<AudioAndSubStreamModel>? currentStream,
  int? defaultStream,
) {
  if (currentStream == null || previousStream == null) {
    return defaultStream;
  }

  int? bestStreamIndex;
  int bestStreamScore = 0;

  // Find the relative index of the previous stream
  int prevRelIndex = 0;
  for (var stream in currentStream) {
    if (stream.index == previousStream.index) break;
    prevRelIndex += 1;
  }

  int newRelIndex = 0;
  for (var stream in currentStream) {
    int score = 0;

    if (previousStream.codec == stream.codec) score += 1;
    if (prevRelIndex == newRelIndex) score += 1;
    if (previousStream.displayTitle == stream.displayTitle) {
      score += 2;
    }
    if (previousStream.language != 'und' && previousStream.language == stream.language) {
      score += 2;
    }

    if (score > bestStreamScore && score >= 3) {
      bestStreamScore = score;
      bestStreamIndex = stream.index;
    }

    newRelIndex += 1;
  }
  return bestStreamIndex ?? defaultStream;
}
