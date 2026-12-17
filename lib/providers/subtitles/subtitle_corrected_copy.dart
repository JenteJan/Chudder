import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/subtitles/subtitle_text_tools.dart';
import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_memory.dart';

final _log = Logger('SubtitleCorrectedCopy');

/// The text of [file] with the correction chosen for it applied (see
/// [SubtitleTimingMemories]), for a player that cannot retime subtitles
/// itself - Android's own player, a DLNA television - and so is handed a
/// corrected copy, made here and never put on the server. [startOffset]
/// is where the stream it goes with begins, for a transcode started at a
/// resume point: its clock starts there.
///
/// Null when the file has no correction, or changed on the server since it
/// was chosen (the correction is dropped then).
Future<String?> correctedSubtitleText(Ref ref, SubtitleFileRef file, {Duration startOffset = Duration.zero}) async {
  final format = file.format;
  final memory = ref.read(subtitleTimingMemoryProvider.notifier);
  if (format == null || memory.entryFor(file.fixKey)?.corrected != true) return null;
  final text = await ref.read(subtitleFixServiceProvider).readText(file);
  if (text == null) return null;
  final correction = memory.entryForVersion(file.fixKey, memory.noteText(file.fixKey, text))?.correction;
  if (correction == null) return null;
  return retimeSubtitle(text, format, correction.withDelay(-startOffset));
}

/// Corrected copies of every file of [model] that has a correction, saved
/// on this device for a player that takes subtitles by address: their
/// addresses by stream number. Files without one are left out. The copies
/// of whatever played before - or was left by a session that ended without
/// a stop - go first.
Future<Map<int, String>> correctedSubtitleFiles(Ref ref, PlaybackModel model) async {
  await clearCorrectedSubtitleCopies();
  final copies = <int, String>{};
  for (final sub in model.subStreams ?? const []) {
    if (!sub.isExternal || sub.index < 0) continue;
    final file = subtitleFileRefOf(model, sub);
    try {
      final text = await correctedSubtitleText(ref, file);
      if (text == null) continue;
      final folder = await _copiesFolder();
      await folder.create(recursive: true);
      final extension = p.extension(file.fileName).isEmpty ? '.srt' : p.extension(file.fileName);
      final copy = File(p.join(folder.path, '${file.fixKey.hashCode.toUnsigned(32)}$extension'));
      await copy.writeAsString(text);
      copies[sub.index] = copy.uri.toString();
      _log.info('${file.fileName} plays from a corrected copy');
    } catch (error) {
      _log.warning('A corrected copy of ${file.fileName} could not be made: $error');
    }
  }
  return copies;
}

Future<Directory> _copiesFolder() async =>
    Directory(p.join((await getTemporaryDirectory()).path, 'corrected-subtitles'));

/// Deletes the corrected copies [correctedSubtitleFiles] saved: playback
/// ended, or another starts.
Future<void> clearCorrectedSubtitleCopies() async {
  try {
    final folder = await _copiesFolder();
    if (await folder.exists()) await folder.delete(recursive: true);
  } catch (error) {
    _log.fine('The corrected copies could not be deleted: $error');
  }
}
