import 'package:chudder/models/subtitles/subtitle_time_map.dart';
import 'package:chudder/models/subtitles/subtitle_timing_fit.dart';
import 'package:chudder/util/synced_memory.dart';

/// Where what is known of subtitle files' timing is kept (see
/// [SubtitleTimingMemory]). Travels with the account's memories.
const subtitleTimingMemoryKey = 'subtitleTimingMemory';

/// What the timing check found for one version of a subtitle file, and what
/// the person chose to do about it: the check's verdict, so a file is
/// checked once per account rather than per device; whether it plays
/// corrected ("Correct while playing", nothing changed on the server); and
/// whether the player has said it is off already.
///
/// A file is known by [fileKey] (its item and path, see [subtitleFixKey])
/// and [fingerprint] (its text, see [subtitleTextFingerprint]): when the
/// file on the server changes, what was known of it no longer counts.
class SubtitleTimingMemory implements SyncedMemoryEntry {
  const SubtitleTimingMemory({
    required this.userId,
    required this.fileKey,
    required this.fingerprint,
    required this.at,
    this.verdict,
    this.corrected = false,
    this.noticed = false,
  });

  final String userId;
  final String fileKey;

  /// The version of the file all this is about; empty once forgotten.
  final String fingerprint;

  @override
  final DateTime at;

  /// What the check found, when it ran.
  final SubtitleTimingNote? verdict;

  /// Played with [SubtitleTimingNote.map] applied.
  final bool corrected;

  /// The player told the person the file is off.
  final bool noticed;

  /// The item the file belongs to.
  String get itemId => fileKey.split('|').first;

  bool get forgotten => fingerprint.isEmpty;

  /// The correction to play with, when there is one.
  SubtitleTimeMap? get correction => corrected && verdict != null ? verdict!.map : null;

  @override
  String get key => '$userId:$fileKey';

  SubtitleTimingMemory copyWith({SubtitleTimingNote? verdict, bool? corrected, bool? noticed, DateTime? at}) =>
      SubtitleTimingMemory(
        userId: userId,
        fileKey: fileKey,
        fingerprint: fingerprint,
        at: at ?? this.at,
        verdict: verdict ?? this.verdict,
        corrected: corrected ?? this.corrected,
        noticed: noticed ?? this.noticed,
      );

  @override
  Map<String, Object?> toMap() => {
    'userId': userId,
    'file': fileKey,
    'fingerprint': fingerprint,
    'savedAt': at.toUtc().toIso8601String(),
    if (verdict != null) 'verdict': verdict!.toMap(),
    if (corrected) 'corrected': true,
    if (noticed) 'noticed': true,
  };

  static SubtitleTimingMemory? fromMap(Object? map) {
    if (map is! Map || map['file'] is! String) return null;
    final at = DateTime.tryParse('${map['savedAt']}');
    if (at == null) return null;
    return SubtitleTimingMemory(
      userId: '${map['userId'] ?? ''}',
      fileKey: map['file'] as String,
      fingerprint: '${map['fingerprint'] ?? ''}',
      at: at,
      verdict: SubtitleTimingNote.fromMap(map['verdict']),
      corrected: map['corrected'] == true,
      noticed: map['noticed'] == true,
    );
  }
}

/// How sure a remembered verdict is.
enum SubtitleTimingNoteKind {
  /// Checked against a track inside the video: the file lines up.
  fits,

  /// Checked against a track inside the video: the file is off by [SubtitleTimingNote.map].
  off,

  /// Checked, and nothing could be told.
  unsure,

  /// No track to check against; the file runs past the end of the video by
  /// about the stretch between two frame rates. Shown, never acted on.
  hint,
}

/// A verdict as it is remembered: what kind, and the fit.
class SubtitleTimingNote {
  const SubtitleTimingNote(this.kind, {this.map = SubtitleTimeMap.identity});

  /// What the check found, for remembering.
  factory SubtitleTimingNote.of(SubtitleTimingVerdict verdict) {
    final best = verdict.best;
    return SubtitleTimingNote(switch (verdict.state) {
      SubtitleTimingState.fits => SubtitleTimingNoteKind.fits,
      SubtitleTimingState.off => SubtitleTimingNoteKind.off,
      SubtitleTimingState.unsure => SubtitleTimingNoteKind.unsure,
    }, map: best == null ? SubtitleTimeMap.identity : SubtitleTimeMap.fromFit(best));
  }

  final SubtitleTimingNoteKind kind;
  final SubtitleTimeMap map;

  bool get off => kind == SubtitleTimingNoteKind.off;

  /// The verdict as the timing check gives it, for what shows it.
  SubtitleTimingVerdict? get asVerdict => kind == SubtitleTimingNoteKind.hint
      ? null
      : SubtitleTimingVerdict(
          state: switch (kind) {
            SubtitleTimingNoteKind.fits => SubtitleTimingState.fits,
            SubtitleTimingNoteKind.off => SubtitleTimingState.off,
            _ => SubtitleTimingState.unsure,
          },
          best: SubtitleTimingFit(map.rate, map.offset.inMicroseconds / 1e6, 0),
          cues: 0,
          referenceCues: 0,
        );

  Map<String, Object?> toMap() => {
    'kind': kind.name,
    'from': map.rate.from,
    'to': map.rate.to,
    'offset': map.offset.inMilliseconds,
  };

  static SubtitleTimingNote? fromMap(Object? map) {
    if (map is! Map) return null;
    final kind = SubtitleTimingNoteKind.values.where((k) => k.name == map['kind']).firstOrNull;
    final from = map['from'], to = map['to'], offset = map['offset'];
    if (kind == null || from is! num || to is! num || offset is! num || from <= 0 || to <= 0) return null;
    return SubtitleTimingNote(
      kind,
      map: SubtitleTimeMap(
        rate: SubtitleRatePair(from.toDouble(), to.toDouble()),
        offset: Duration(milliseconds: offset.round()),
      ),
    );
  }
}
