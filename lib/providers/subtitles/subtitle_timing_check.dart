import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:pgs_subtitles/pgs_subtitles.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:chudder/models/subtitles/subtitle_cues.dart';
import 'package:chudder/models/subtitles/subtitle_text_tools.dart';
import 'package:chudder/models/subtitles/subtitle_time_map.dart';
import 'package:chudder/models/subtitles/subtitle_timing_fit.dart';
import 'package:chudder/models/subtitles/subtitle_timing_memory.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/subtitles/pgs_subtitles_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_finder_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_memory.dart';
import 'package:chudder/util/background_work.dart';
import 'package:chudder/util/recent_cache.dart';

final _log = Logger('SubtitleTimingCheck');

/// The subtitle track inside the video a file's timing is checked against:
/// a text track if there is one (cheap to read), the file's own language
/// first; else a Blu-ray PGS track of that language, else any PGS track.
/// Forced tracks - a few lines for the foreign bits - tell too little, and
/// DVD pictures are not read. Null when nothing fits.
dto.MediaStream? pickTimingReference(List<dto.MediaStream> streams, {String? language}) {
  final inside = streams
      .where(
        (s) => s.type == dto.MediaStreamType.subtitle && s.isExternal != true && s.isForced != true && s.index != null,
      )
      .toList();
  bool sameLanguage(dto.MediaStream s) =>
      language != null && language.isNotEmpty && s.language?.toLowerCase() == language.toLowerCase();
  final text = inside.where((s) => subtitleTextFormatOf(s.codec) != null).toList();
  final pgs = inside.where((s) => isPgsSubtitleCodec(s.codec ?? '')).toList();
  return text.firstWhereOrNull(sameLanguage) ??
      text.firstOrNull ??
      pgs.firstWhereOrNull(sameLanguage) ??
      pgs.firstOrNull;
}

enum SubtitleTimingCheckPhase {
  /// Reading the track inside the video; the server may be extracting it.
  reading,

  /// Comparing the two.
  comparing,
  done,

  /// No track inside the video to compare with.
  noReference,

  /// The track to compare with is a picture track, not downloaded on this
  /// connection (mobile data); checked on another.
  picturesHeld,
  failed,
}

/// How the timing check of one subtitle file stands.
class SubtitleTimingCheck {
  const SubtitleTimingCheck({
    required this.phase,
    this.progress,
    this.verdict,
    this.reference,
    this.error,
    this.syncRefused = false,
    this.hint,
    this.fingerprint,
  });

  final SubtitleTimingCheckPhase phase;

  /// With no track to compare with: the speed the file may have been made
  /// for, by its length against the video's ([guessSubtitleRateFromRuntime]).
  /// Shown, never acted on.
  final SubtitleRatePair? hint;

  /// The version of the file checked ([subtitleTextFingerprint]).
  final String? fingerprint;

  /// How much of the reference track is read, 0 to 1; null while the server
  /// has not started sending it (extracting it from the video).
  final double? progress;
  final SubtitleTimingVerdict? verdict;

  /// The track compared with.
  final dto.MediaStream? reference;
  final String? error;

  /// Bazarr refused to sync this file to the audio this session: the wide
  /// sync is worth offering.
  final bool syncRefused;

  bool get running => phase == SubtitleTimingCheckPhase.reading || phase == SubtitleTimingCheckPhase.comparing;

  SubtitleTimingCheck copyWith({
    SubtitleTimingCheckPhase? phase,
    double? progress,
    bool clearProgress = false,
    SubtitleTimingVerdict? verdict,
    dto.MediaStream? reference,
    String? error,
    bool? syncRefused,
    SubtitleRatePair? hint,
    String? fingerprint,
  }) => SubtitleTimingCheck(
    phase: phase ?? this.phase,
    progress: clearProgress ? null : progress ?? this.progress,
    verdict: verdict ?? this.verdict,
    reference: reference ?? this.reference,
    error: error ?? this.error,
    syncRefused: syncRefused ?? this.syncRefused,
    hint: hint ?? this.hint,
    fingerprint: fingerprint ?? this.fingerprint,
  );
}

/// The timing checks of this session, by [SubtitleFileRef.fixKey]. A check
/// runs while someone looks at its file's menu ([start] when it opens,
/// [cancel] when it closes), or in the background while the file plays
/// ([SubtitleTimingWatch]), and is kept once done: the menu opened again
/// shows it at once. What it found is remembered for the account too
/// ([SubtitleTimingMemories]), so a file is checked once, not once per
/// device and session. A fix to the file, or any change to the item's
/// subtitles, forgets it.
final subtitleTimingChecksProvider = NotifierProvider<SubtitleTimingChecks, Map<String, SubtitleTimingCheck>>(
  SubtitleTimingChecks.new,
);

class SubtitleTimingChecks extends Notifier<Map<String, SubtitleTimingCheck>> {
  /// The start times of the tracks inside videos, by item, version and
  /// track: reading one can make the server extract every track of the
  /// video, half a minute for a Blu-ray remux. Never asked twice.
  final RecentCache<String, List<double>> _references = RecentCache(12);

  /// Reads under way, by the same key: a second check waits for the first.
  final Map<String, _Read> _reading = {};

  /// Checks under way, by file.
  final Map<String, _Run> _runs = {};

  @override
  Map<String, SubtitleTimingCheck> build() {
    // Any change to an item's subtitles - a fix, a download, a removal -
    // and its files are checked anew next time.
    ref.listen(subtitleChangeProvider, (_, change) {
      if (change != null) forgetItem(change.itemId);
    });
    ref.onDispose(() {
      for (final run in _runs.values) {
        run.cancelled = true;
      }
      for (final read in _reading.values) {
        read.client.close();
      }
    });
    return const {};
  }

  void _set(String key, SubtitleTimingCheck? check) {
    final next = {...state};
    if (check == null) {
      next.remove(key);
    } else {
      next[key] = check;
    }
    state = next;
  }

  /// Checks [file] unless that is done or under way. Text files only: there
  /// are no lines to compare in a picture. Resolves when the check is over
  /// (done, failed or cancelled).
  ///
  /// Each [start] is one viewer of the check - a menu open on the file, or
  /// with [background] the player while the file plays - and each [cancel]
  /// takes its own back: the check stops only when nobody wants it any
  /// more. A Blu-ray picture track to compare with (tens of megabytes, after
  /// the server has spent half a minute taking it out of the video) is read
  /// only as [_picturesAllowed] says; else the check stops short.
  Future<void> start(SubtitleFileRef file, {bool background = false}) async {
    final key = file.fixKey;
    final now = state[key];
    final running = _runs[key];
    if (running != null) {
      running.join(background: background);
      return running.done;
    }
    // Done already: kept for the session.
    if (now != null && (now.verdict != null || now.phase == SubtitleTimingCheckPhase.noReference)) return;
    if (file.format == null) return;
    final run = _Run()..join(background: background);
    _runs[key] = run;
    _set(key, SubtitleTimingCheck(phase: SubtitleTimingCheckPhase.reading, syncRefused: now?.syncRefused ?? false));
    return run.done = _check(file, key, run);
  }

  /// Checks [file] again from its current text - after a fix to it - and
  /// says what was found. The track inside the video is not read again.
  Future<SubtitleTimingCheck?> recheck(SubtitleFileRef file) async {
    forget(file.fixKey);
    await start(file);
    return state[file.fixKey];
  }

  /// One viewer of [key]'s check is gone: a menu closed, or with
  /// [background] the player moved on. The check stops, and is forgotten,
  /// once it has no viewer left; a read of the reference that no other
  /// check waits for stops too.
  void cancel(String key, {bool background = false}) {
    // The app closing takes the menu and this together.
    if (!ref.mounted) return;
    final run = _runs[key];
    if (run == null) return;
    if (!run.leave(background: background)) return;
    _stop(key, run);
  }

  void _stop(String key, _Run run) {
    _runs.remove(key);
    run.cancelled = true;
    for (final entry in [..._reading.entries]) {
      if (entry.value.waiting.remove(run) && entry.value.waiting.isEmpty) {
        entry.value.client.close();
        _reading.remove(entry.key);
      }
    }
    final now = state[key];
    _set(
      key,
      now != null && now.syncRefused
          ? const SubtitleTimingCheck(phase: SubtitleTimingCheckPhase.done, syncRefused: true)
          : null,
    );
  }

  /// Forgets what was found for [key]: the file changed.
  void forget(String key) {
    final run = _runs[key];
    if (run != null && ref.mounted) _stop(key, run);
    final refused = state[key]?.syncRefused ?? false;
    _set(key, refused ? const SubtitleTimingCheck(phase: SubtitleTimingCheckPhase.done, syncRefused: true) : null);
  }

  void forgetItem(String itemId) {
    for (final key in state.keys.where((k) => k.startsWith('$itemId|')).toList()) {
      forget(key);
    }
  }

  /// Bazarr refused to sync [key]'s file ([SubtitleSyncRefused]): its menu
  /// offers the wide sync from now on.
  void syncRefused(String key) {
    final now = state[key];
    _set(
      key,
      now?.copyWith(syncRefused: true) ??
          const SubtitleTimingCheck(phase: SubtitleTimingCheckPhase.done, syncRefused: true),
    );
  }

  Future<void> _check(SubtitleFileRef file, String key, _Run run) async {
    void update(SubtitleTimingCheck Function(SubtitleTimingCheck now) change) {
      if (run.cancelled) return;
      final now = state[key];
      if (now != null) _set(key, change(now));
    }

    try {
      // Held while it is read: the item's lookup goes away with its last
      // listener.
      final item = ref.listen(
        subtitleItemProvider((itemId: file.itemId, mediaSourceId: file.mediaSourceId)).future,
        (_, _) {},
      );
      final lookup = await item.read().whenComplete(item.close);
      if (run.cancelled) return;
      final reference = pickTimingReference(lookup.item.subtitleStreams, language: file.language);
      if (reference != null) update((now) => now.copyWith(reference: reference));
      final text = await ref.read(subtitleFixServiceProvider).readText(file);
      if (run.cancelled || text == null) return;
      final memory = ref.read(subtitleTimingMemoryProvider.notifier);
      final fingerprint = memory.noteText(key, text);
      update((now) => now.copyWith(fingerprint: fingerprint));
      // Checked before, on any of the account's devices: not again.
      final known = memory.entryForVersion(key, fingerprint)?.verdict;
      if (known != null) {
        update(
          (now) => known.kind == SubtitleTimingNoteKind.hint
              ? now.copyWith(phase: SubtitleTimingCheckPhase.noReference, hint: known.map.rate)
              : now.copyWith(phase: SubtitleTimingCheckPhase.done, verdict: known.asVerdict),
        );
        return;
      }
      if (reference == null) {
        // Nothing to compare with: the file's length against the video's
        // is all there is - a hint at most.
        final runtime = lookup.item.mediaSource?.runTimeTicks;
        final hint = runtime == null
            ? null
            : guessSubtitleRateFromRuntime(
                lastEnd: await subtitleLastEndInBackground(text),
                runtime: Duration(microseconds: runtime ~/ 10),
              );
        if (hint != null) {
          final note = SubtitleTimingNote(SubtitleTimingNoteKind.hint, map: SubtitleTimeMap(rate: hint));
          memory.rememberVerdict(key, fingerprint, note);
        }
        update((now) => now.copyWith(phase: SubtitleTimingCheckPhase.noReference, hint: hint));
        return;
      }
      if (isPgsSubtitleCodec(reference.codec ?? '') && !await _picturesAllowed(run)) {
        if (run.cancelled) return;
        // Not worth the download here: a menu says so, the player says
        // nothing; checked again on another connection.
        _log.info('${file.fileName}: the track to compare with is a picture track, not downloaded here');
        if (identical(_runs[key], run)) _runs.remove(key);
        run.cancelled = true;
        _set(key, run.viewers > 0 ? state[key]?.copyWith(phase: SubtitleTimingCheckPhase.picturesHeld) : null);
        return;
      }
      if (run.cancelled) return;
      final cues = await subtitleCueStartsInBackground(text);
      final times = await _referenceTimes(file, reference, run, (progress) {
        update((now) => now.copyWith(progress: progress, clearProgress: progress == null));
      });
      if (run.cancelled) return;
      update((now) => now.copyWith(phase: SubtitleTimingCheckPhase.comparing, clearProgress: true));
      final watch = Stopwatch()..start();
      final verdict = await fitSubtitleTimingInBackground(cues, times);
      _log.info(
        '${file.fileName} against track #${reference.index} (${reference.codec}, ${reference.language}): '
        '$verdict, ${watch.elapsedMilliseconds} ms',
      );
      update((now) => now.copyWith(phase: SubtitleTimingCheckPhase.done, verdict: verdict));
      if (!run.cancelled) memory.rememberVerdict(key, fingerprint, SubtitleTimingNote.of(verdict));
    } catch (error) {
      if (run.cancelled) return;
      _log.warning('Checking the timing of ${file.fileName} failed: $error');
      update((now) => now.copyWith(phase: SubtitleTimingCheckPhase.failed, error: '$error'));
    } finally {
      if (identical(_runs[key], run)) _runs.remove(key);
    }
  }

  /// Whether [run] may download a Blu-ray picture track to compare with.
  /// Someone looking at the file's menu asked for the check: anywhere but on
  /// mobile data, where tens of megabytes are not spent unasked for a line
  /// in a menu. The player's own check, which nobody asked for: only with
  /// the server on the home network ([serverOnLocalNetworkProvider]) - it
  /// is the server's half minute of work as much as the download.
  Future<bool> _picturesAllowed(_Run run) async {
    if (run.viewers > 0 && ref.read(connectivityStatusProvider) != ConnectionState.mobile) return true;
    if (!run.background) return false;
    return ref.read(serverOnLocalNetworkProvider)();
  }

  /// The start times of [reference], read once per session.
  Future<List<double>> _referenceTimes(
    SubtitleFileRef file,
    dto.MediaStream reference,
    _Run run,
    void Function(double? progress) onProgress,
  ) async {
    final key = '${file.itemId}|${file.mediaSourceId}|${reference.index}';
    final known = _references.get(key);
    if (known != null) return known;
    final read = _reading[key] ??= (_Read()..start((read) => _read(file, reference, key, read)));
    read.waiting.add(run);
    read.listeners.add(onProgress);
    try {
      return await read.future;
    } finally {
      read.listeners.remove(onProgress);
      read.waiting.remove(run);
    }
  }

  Future<List<double>> _read(SubtitleFileRef file, dto.MediaStream reference, String key, _Read read) async {
    final pgs = isPgsSubtitleCodec(reference.codec ?? '');
    final watch = Stopwatch()..start();
    try {
      if (pgs) {
        // The very track the player draws: its pictures are read already,
        // or being read - not downloaded a second time.
        final drawn = ref
            .read(pgsSubtitlesProvider.notifier)
            .readAlready(file.itemId, file.mediaSourceId, reference.index!);
        if (drawn != null) {
          try {
            final timeline = await drawn;
            final times = [for (final set in timeline.sets) set.start.inMicroseconds / 1e6];
            _log.info('Track #${reference.index} taken from the player: ${times.length} lines');
            _references[key] = times;
            return times;
          } catch (error) {
            _log.fine('The player\'s read of track #${reference.index} failed, reading it here: $error');
          }
        }
      }
      final url = subtitleStreamUrl(
        ref,
        itemId: file.itemId,
        mediaSourceId: file.mediaSourceId,
        index: reference.index!,
        extension: pgs ? 'pgssub' : 'srt',
      );
      // No answer until the server has the track out of the video; then the
      // bytes, counted when it says how many.
      final response = await read.client.send(http.Request('GET', Uri.parse(url))).timeout(const Duration(minutes: 3));
      if (response.statusCode != 200) throw Exception('The server could not read the track (${response.statusCode})');
      final total = response.contentLength;
      // A picture track is scanned for its start times as it comes, never
      // held: tens of megabytes at once, and the pictures a full parse keeps
      // on top, are too much on a television. A text track is small; it is
      // read whole.
      final scanner = pgs ? PgsStartScanner() : null;
      final text = pgs ? null : BytesBuilder(copy: false);
      var received = 0;
      var last = -1;
      // No limit of its own: the menu it is for closes the client.
      await for (final chunk in response.stream) {
        received += chunk.length;
        if (scanner != null) {
          scanner.add(chunk);
        } else {
          text!.add(chunk);
        }
        if (total != null && total > 0) {
          final percent = received * 100 ~/ total;
          if (percent != last) {
            last = percent;
            read.tell(received / total);
          }
        }
      }
      final times = scanner != null
          ? [for (final start in scanner.starts) start.inMicroseconds / 1e6]
          : await subtitleCueStartsInBackground(utf8.decode(text!.takeBytes(), allowMalformed: true));
      _log.info(
        'Track #${reference.index} read: $received bytes, ${times.length} lines, ${watch.elapsedMilliseconds} ms',
      );
      _references[key] = times;
      return times;
    } finally {
      read.client.close();
      if (identical(_reading[key], read)) _reading.remove(key);
    }
  }
}

/// The start of every line of a text subtitle, in seconds: read away from
/// the UI thread, or a step at a time on the web ([runSteppedWork]).
Future<List<double>> subtitleCueStartsInBackground(String text) =>
    runSteppedWork(() => _CueStarts(text), debugName: 'subtitle cue starts');

/// When the last line of a text subtitle ends, read as
/// [subtitleCueStartsInBackground] reads it.
Future<Duration> subtitleLastEndInBackground(String text) =>
    runSteppedWork(() => _LastEnd(text), debugName: 'subtitle last end');

/// A text subtitle's lines, read a block at a time, then [finish]ed.
abstract class _CueScan<T> extends SteppedWork<T> {
  _CueScan(this._text);
  final String _text;
  final List<SubtitleCue> _cues = [];

  @override
  Iterable<void> steps() => SubtitleCueList.parseSteps(_text, _cues);

  @override
  T get result => finish(_cues);

  T finish(List<SubtitleCue> cues);
}

class _CueStarts extends _CueScan<List<double>> {
  _CueStarts(super.text);

  @override
  List<double> finish(List<SubtitleCue> cues) => [for (final cue in cues) cue.start.inMicroseconds / 1e6];
}

class _LastEnd extends _CueScan<Duration> {
  _LastEnd(super.text);

  @override
  Duration finish(List<SubtitleCue> cues) => cues.fold(Duration.zero, (last, cue) => cue.end > last ? cue.end : last);
}

class _Run {
  bool cancelled = false;

  /// Whether the player wants it, and how many menus look at it.
  bool background = false;
  int viewers = 0;
  Future<void> done = Future.value();

  void join({required bool background}) {
    if (background) {
      this.background = true;
    } else {
      viewers++;
    }
  }

  /// Takes one viewer away; true when none is left.
  bool leave({required bool background}) {
    if (background) {
      this.background = false;
    } else if (viewers > 0) {
      viewers--;
    }
    return !this.background && viewers == 0;
  }
}

/// One read of a reference track, shared by every check that waits for it.
class _Read {
  void start(Future<List<double>> Function(_Read read) read) => future = read(this);

  final http.Client client = http.Client();
  late final Future<List<double>> future;
  final Set<_Run> waiting = {};
  final List<void Function(double?)> listeners = [];

  void tell(double? progress) {
    for (final listener in [...listeners]) {
      listener(progress);
    }
  }
}

/// The fix for what [verdict] found: the speed changed to the video's, then
/// every line moved by the offset measured. Null for a file that fits, or
/// when the check could not tell.
SpeedAndShiftFix? speedAndShiftFixOf(SubtitleTimingVerdict verdict) {
  final best = verdict.best;
  if (!verdict.off || best == null) return null;
  return SpeedAndShiftFix(best.rate, Duration(milliseconds: (best.offset * 1000).round()));
}
