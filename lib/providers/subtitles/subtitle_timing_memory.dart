import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:chudder/models/subtitles/subtitle_time_map.dart';
import 'package:chudder/models/subtitles/subtitle_timing_memory.dart';
import 'package:chudder/providers/subtitles/subtitle_finder_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';
import 'package:chudder/providers/synced_memory_list.dart';
import 'package:chudder/providers/user_provider.dart';

final _log = Logger('SubtitleTimingMemory');

/// Every subtitle file's remembered timing here, every account's (see
/// [SubtitleTimingMemory]).
final subtitleTimingMemoryProvider = NotifierProvider<SubtitleTimingMemories, List<SubtitleTimingMemory>>(
  SubtitleTimingMemories.new,
);

class SubtitleTimingMemories extends SyncedMemoryList<SubtitleTimingMemory> {
  @override
  String get storageKey => subtitleTimingMemoryKey;

  @override
  int get keep => 2000;

  @override
  SubtitleTimingMemory? decode(Object? map) => SubtitleTimingMemory.fromMap(map);

  /// The fingerprint of each file's text as read this session, by file:
  /// read once, then trusted until the app hears the file changed.
  final Map<String, String> _fingerprints = {};

  @override
  List<SubtitleTimingMemory> build() {
    ref.listen(subtitleChangeProvider, (_, change) {
      if (change == null) return;
      _fingerprints.removeWhere((key, _) => key.startsWith('${change.itemId}|'));
    });
    return super.build();
  }

  /// What is remembered of [fileKey] for the account signed in, whatever
  /// version of the file it was; null when nothing is.
  SubtitleTimingMemory? entryFor(String fileKey) {
    final user = userId;
    if (user == null) return null;
    final key = '$user:$fileKey';
    return state.where((entry) => entry.key == key && !entry.forgotten).firstOrNull;
  }

  /// What is remembered of [fileKey] when it is about the version whose
  /// text has [fingerprint]; anything about another version is forgotten.
  SubtitleTimingMemory? entryForVersion(String fileKey, String fingerprint) {
    final entry = entryFor(fileKey);
    if (entry == null || entry.fingerprint == fingerprint) return entry;
    _log.info('$fileKey changed on the server: what was known of it is dropped');
    forget(fileKey);
    return null;
  }

  /// Notes the text of [fileKey] as read just now; its fingerprint.
  String noteText(String fileKey, String text) => _fingerprints[fileKey] = subtitleTextFingerprint(text);

  /// The fingerprint of [file]'s text as the server has it now - read once
  /// a session. Null when it cannot be read.
  Future<String?> fingerprintOf(SubtitleFileRef file) async {
    final known = _fingerprints[file.fixKey];
    if (known != null) return known;
    try {
      final text = await ref.read(subtitleFixServiceProvider).readText(file);
      return text == null ? null : noteText(file.fixKey, text);
    } catch (error) {
      _log.fine('Reading ${file.fileName} to know its version failed: $error');
      return null;
    }
  }

  /// What is remembered of [file] as it is on the server now; null when
  /// nothing is, or the file changed since.
  Future<SubtitleTimingMemory?> currentFor(SubtitleFileRef file) async {
    if (entryFor(file.fixKey) == null) return null;
    final fingerprint = await fingerprintOf(file);
    if (fingerprint == null) return null;
    return entryForVersion(file.fixKey, fingerprint);
  }

  /// The correction [file] plays with, when it has one and is still the
  /// version it was made for.
  Future<SubtitleTimeMap?> correctionFor(SubtitleFileRef file) async => (await currentFor(file))?.correction;

  SubtitleTimingMemory _fresh(String fileKey, String fingerprint) => SubtitleTimingMemory(
    userId: userId ?? '',
    fileKey: fileKey,
    fingerprint: fingerprint,
    at: DateTime.now().toUtc(),
  );

  /// Now, or just after what is kept of [fileKey] (a forgotten one too) when
  /// that is stamped as late: a change must be later than what it replaces,
  /// or another device keeps that.
  DateTime _stampAfter(String fileKey) {
    final now = DateTime.now().toUtc();
    final key = '$userId:$fileKey';
    final known = state.where((entry) => entry.key == key).firstOrNull;
    return known == null || now.isAfter(known.at) ? now : known.at.add(const Duration(microseconds: 1));
  }

  void _change(String fileKey, String fingerprint, SubtitleTimingMemory Function(SubtitleTimingMemory entry) change) {
    if (userId == null) return;
    final known = entryFor(fileKey);
    final base = known != null && known.fingerprint == fingerprint ? known : _fresh(fileKey, fingerprint);
    put(change(base).copyWith(at: _stampAfter(fileKey)));
  }

  /// Remembers what the check found for the version [fingerprint] of [fileKey].
  void rememberVerdict(String fileKey, String fingerprint, SubtitleTimingNote verdict) =>
      _change(fileKey, fingerprint, (entry) => entry.copyWith(verdict: verdict));

  /// Plays [fileKey] corrected by its verdict from now on, or as the file
  /// says again.
  void setCorrected(String fileKey, String fingerprint, {required bool corrected, SubtitleTimingNote? verdict}) =>
      _change(fileKey, fingerprint, (entry) => entry.copyWith(corrected: corrected, verdict: verdict));

  /// The player told the person [fileKey] is off: not again, on any device.
  void markNoticed(String fileKey, String fingerprint) =>
      _change(fileKey, fingerprint, (entry) => entry.copyWith(noticed: true));

  /// Forgets all of [fileKey]: it changed, or was fixed.
  void forget(String fileKey) {
    final user = userId;
    if (user == null) return;
    _fingerprints.remove(fileKey);
    if (entryFor(fileKey) == null) return;
    put(SubtitleTimingMemory(userId: user, fileKey: fileKey, fingerprint: '', at: _stampAfter(fileKey)));
  }
}

/// Whether the file [fileKey] plays corrected for the account signed in, as
/// remembered - not checked against the file on the server, which is done
/// when it is put on (see [SubtitleTimingMemories.correctionFor]).
final subtitleFileCorrectedProvider = Provider.family<bool, String>((ref, fileKey) {
  ref.watch(userProvider.select((user) => user?.id));
  ref.watch(subtitleTimingMemoryProvider);
  return ref.read(subtitleTimingMemoryProvider.notifier).entryFor(fileKey)?.corrected ?? false;
});
