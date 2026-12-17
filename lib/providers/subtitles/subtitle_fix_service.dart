import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/subtitles/subtitle_time_map.dart';
import 'package:chudder/models/subtitles/subtitle_timing_fit.dart';
import 'package:chudder/models/subtitles/subtitle_text_tools.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/subtitles/bazarr_client.dart';
import 'package:chudder/providers/subtitles/local_subtitles_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_file_actions.dart';
import 'package:chudder/providers/subtitles/subtitle_finder_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/subtitle_names.dart';

final _log = Logger('SubtitleFix');

/// Something to put right in a subtitle file, for everyone who plays it.
sealed class SubtitleFix {
  const SubtitleFix();
}

/// Every line earlier or later; positive is later.
class ShiftFix extends SubtitleFix {
  const ShiftFix(this.offset);
  final Duration offset;
}

/// Timed for [from] frames per second, played at [to].
class FrameRateFix extends SubtitleFix {
  const FrameRateFix(this.from, this.to);
  final double from;
  final double to;
}

/// Without the lines written for the hard of hearing.
class RemoveHearingImpairedFix extends SubtitleFix {
  const RemoveHearingImpairedFix();
}

/// Lined up against the video's own audio. Bazarr does this (ffsubsync);
/// the app cannot.
class SyncToAudioFix extends SubtitleFix {
  const SyncToAudioFix({this.wide = false});

  /// Bazarr is let look further: other frame rates, and up to five minutes
  /// off ([BazarrClient.wideSyncOptions]) - after it refused the ordinary
  /// sync, for a file made for another release.
  final bool wide;
}

/// A file made for another release put right in one go: its speed changed
/// from [rate]'s `from` to its `to` frame rate, then every line moved by
/// [offset] - what the timing check ([fitSubtitleTiming]) measured.
class SpeedAndShiftFix extends SubtitleFix {
  const SpeedAndShiftFix(this.rate, this.offset);
  final SubtitleRatePair rate;
  final Duration offset;

  /// The same as a map of the file's times onto the video's.
  SubtitleTimeMap get map => SubtitleTimeMap(rate: rate, offset: offset);
}

/// Put into another language by Bazarr's translator: a new file next to the
/// old one.
class TranslateFix extends SubtitleFix {
  const TranslateFix(this.toLanguage);

  /// Two letters, as Bazarr takes it.
  final String toLanguage;
}

/// Bazarr's clean-ups for common mistakes: OCR slips (l for I, 0 for O),
/// stray spaces and punctuation.
class CommonErrorsFix extends SubtitleFix {
  const CommonErrorsFix();
}

/// Out of ALL CAPITALS into ordinary sentence case.
class UppercaseFix extends SubtitleFix {
  const UppercaseFix();
}

/// Fixes only Bazarr can make.
bool _bazarrOnly(SubtitleFix fix) =>
    fix is SyncToAudioFix || fix is TranslateFix || fix is CommonErrorsFix || fix is UppercaseFix;

/// The subtitle a fix is for, as the server lists it.
class SubtitleFileRef {
  const SubtitleFileRef({
    required this.itemId,
    required this.index,
    this.mediaSourceId,
    this.path,
    this.codec,
    this.language,
    this.forced = false,
    this.hearingImpaired = false,
    this.isExternal = true,
    this.label,
  });

  final String itemId;

  /// What the subtitle is called in the picker, for a copy made of it.
  final String? label;

  /// A file kept on this device rather than on the server.
  bool get isLocalFile => index <= kLocalSubtitleIndexBase;
  final String? mediaSourceId;
  final int index;
  final String? path;
  final String? codec;

  /// Three letters, as the server lists it.
  final String? language;
  final bool forced;
  final bool hearingImpaired;
  final bool isExternal;

  String get fileName => subtitleFileName(path);

  SubtitleTextFormat? get format =>
      subtitleTextFormatOf(codec) ?? subtitleTextFormatOf(path?.split('.').lastOrNull);

  /// The file in [subtitleFixesRunningProvider].
  String get fixKey => subtitleFixKey(itemId, path: path, index: index);
}

/// The subtitle [sub] of the playing video, in the terms the fix service
/// takes.
SubtitleFileRef subtitleFileRefOf(PlaybackModel playback, SubStreamModel sub) {
  final name = sub.fileName.toLowerCase();
  return SubtitleFileRef(
    itemId: playback.item.id,
    mediaSourceId: playback.mediaStreams?.currentVersionStream?.id,
    index: sub.index,
    path: sub.path,
    codec: sub.codec,
    language: sub.language.isEmpty || sub.language == 'Unknown' ? null : sub.language,
    forced: name.contains('.forced.') || sub.displayTitle.toLowerCase().contains('forced'),
    hearingImpaired: RegExp(r'\.(sdh|hi|cc)\.').hasMatch(name),
    isExternal: sub.isExternal,
    label: sub.displayTitle,
  );
}

/// One subtitle file of an item, wherever it is listed: by its path, by its
/// number for a track inside the video.
String subtitleFixKey(String itemId, {String? path, required int index}) =>
    '$itemId|${path != null && path.isNotEmpty ? path : '#$index'}';

/// The subtitle files a fix is under way for, by [subtitleFixKey]. Fixes
/// run in the background, minutes for some; meanwhile the file's row says
/// so and offers no second fix for it.
final subtitleFixesRunningProvider =
    NotifierProvider<SubtitleFixesRunning, Set<String>>(SubtitleFixesRunning.new);

/// How far Bazarr's job for a fix is, 0 to 1, by [subtitleFixKey]: for as
/// long as Bazarr counts it (a translation, line by line).
final subtitleFixProgressProvider =
    NotifierProvider<SubtitleFixProgress, Map<String, double>>(SubtitleFixProgress.new);

class SubtitleFixProgress extends Notifier<Map<String, double>> {
  @override
  Map<String, double> build() => const {};

  void set(String key, double? value) {
    if (state[key] == value) return;
    final next = {...state};
    if (value == null) {
      next.remove(key);
    } else {
      next[key] = value;
    }
    state = next;
  }
}

class SubtitleFixesRunning extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  /// Marks [key] as being fixed; false when it already is.
  bool start(String key) {
    if (state.contains(key)) return false;
    state = {...state, key};
    return true;
  }

  void end(String key) => state = {...state}..remove(key);
}

/// Which fixes can be made to a file, and by whom.
class SubtitleFixPlan {
  const SubtitleFixPlan({
    required this.file,
    this.bazarr,
    this.bazarrFile,
    this.canUpload = false,
    this.isAdmin = false,
  });

  final SubtitleFileRef file;
  final BazarrTarget? bazarr;

  /// The file on Bazarr's side, when Bazarr lists it.
  final BazarrSubtitleFile? bazarrFile;

  /// The app can read the file, change it and give the server the new copy.
  final bool canUpload;
  final bool isAdmin;

  bool get _bazarrMods => bazarrFile != null && (bazarrFile!.path ?? '').endsWith('.srt');

  /// Whether [fix] is Bazarr's to make rather than the app's.
  ///
  /// A move in time is the app's own whenever this account may hand the
  /// server a file: the app shifts the lines itself and the new copy is on
  /// the server when the upload returns. Asked of Bazarr, the answer came
  /// back before the file had been written and the old lines were read
  /// again as the fixed ones.
  bool throughBazarr(SubtitleFix fix) =>
      _bazarrOnly(fix) || (_bazarrMods && !(canUpload && (fix is ShiftFix || fix is FrameRateFix)));

  bool supports(SubtitleFix fix) => switch (fix) {
        SyncToAudioFix() => bazarrFile != null && !file.forced,
        TranslateFix() => bazarrFile != null,
        CommonErrorsFix() || UppercaseFix() => _bazarrMods,
        _ => _bazarrMods || canUpload || keepsLocal,
      };

  /// The app makes the fix but keeps the result on this device: the file is
  /// one kept here already, or this account may not hand the server a new
  /// one. Text subtitles only - the app cannot rewrite a picture.
  bool get keepsLocal => file.format != null && (file.isLocalFile || !canUpload);

  bool get anything => supports(const ShiftFix(Duration.zero)) || supports(const SyncToAudioFix());

  /// A fix made by the app leaves the old file next to the new one unless
  /// this account may delete it.
  bool leavesCopy(SubtitleFix fix) =>
      fix is! TranslateFix && !throughBazarr(fix) && !keepsLocal && !(isAdmin && file.isExternal);
}

class SubtitleFixResult {
  const SubtitleFixResult({
    this.path,
    this.stream,
    this.inPlace = false,
    this.oldKept = false,
    this.local = false,
    this.unchanged = false,
    this.inSync = false,
  });

  /// A sync to the audio found the lines where they belong already: the
  /// file is [unchanged] because there was nothing to move.
  final bool inSync;

  /// Bazarr was done and the file came out as it went in: there was nothing
  /// to tidy. Not "fixed", and nothing new to read.
  final bool unchanged;

  /// A new file was made, but the server does not list it (yet): there is
  /// nothing to play until it does.
  bool get notListed => !unchanged && !local && !inPlace && stream == null;

  /// The fixed subtitle is a file on this device, not on the server.
  final bool local;

  /// The fixed copy is in, but the old file could not be removed - after
  /// trying again and checking - and is still listed beside it.
  final bool oldKept;

  /// Where the fixed subtitle is now.
  final String? path;

  /// The fixed subtitle as the server lists it, once it does.
  final dto.MediaStream? stream;

  /// The file was rewritten under its own name: a player showing it has to
  /// load it again.
  final bool inPlace;
}

class SubtitleFixException implements Exception {
  const SubtitleFixException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Bazarr ran the sync and refused its own result: ffsubsync found no
/// alignment it trusted, and the file was left as it was. Most often a file
/// made for another release - another speed, or more than Bazarr's offset
/// limit off - which a [wide] sync, or the timing check, can still fix.
class SubtitleSyncRefused extends SubtitleFixException {
  const SubtitleSyncRefused(super.message, {this.wide = false});

  /// It was the wide sync that was refused: nothing further to try.
  final bool wide;
}

enum SubtitleFixPhase { working, syncing, translating, adding }

/// How long each part of a fix may take before it is given up, so the
/// notice saying it is under way never stays up for good. A Bazarr that is
/// down, or a server that never answers, used to hold it there: every poll
/// waited out its own timeout, a hundred times over.
abstract final class SubtitleFixLimits {
  /// Finding the item in Bazarr before anything is offered or asked of it.
  static const bazarrLookup = Duration(seconds: 20);

  /// Bazarr listening to a film's audio: it says a minute or two, a slow
  /// box takes longer.
  static const sync = Duration(minutes: 6);
  /// A translation whose job has not moved on for this long: the
  /// translator stopped answering (Google's "too many requests").
  static const translate = Duration(minutes: 3);

  /// A translation that keeps moving, at most: a long film is a few
  /// thousand lines.
  static const translateMost = Duration(minutes: 20);

  /// Bazarr's other tools - the clean-ups, removing hearing-impaired lines,
  /// a move in time - all the requests of one fix together. Bazarr runs
  /// them while it answers, or as jobs in its queue.
  static const tidy = Duration(minutes: 2);

  /// Bazarr's queue said its work is done: how long the server may take to
  /// hand out the new text before the file counts as unchanged.
  static const settle = Duration(seconds: 5);

  /// A Bazarr with no queue to ask (before 1.5): how long the file is
  /// watched for a change before it counts as unchanged.
  static const unconfirmed = Duration(seconds: 30);

  /// A whole fix, all its parts together: the last word, so the notice
  /// saying it is under way is never left up.
  static Duration whole(SubtitleFix fix) => switch (fix) {
        SyncToAudioFix() => sync + const Duration(minutes: 2),
        TranslateFix() => translateMost + const Duration(minutes: 2),
        _ => tidy + const Duration(minutes: 2),
      };

  /// One question to Bazarr while waiting on a job.
  static const poll = Duration(seconds: 10);

  /// Bazarr not answering this many polls in a row: it is down, not busy.
  static const pollFailures = 4;

  /// One question to the media server.
  static const server = Duration(seconds: 20);

  /// Handing the server a file.
  static const upload = Duration(seconds: 60);
}

// Kept alive for the same reason as subtitleFileActionsProvider: read, not
// watched, and busy for minutes - an auto-disposed one threw on its own ref.
final subtitleFixServiceProvider = Provider((ref) => SubtitleFixService(ref));

class SubtitleFixService {
  SubtitleFixService(this.ref);
  final Ref ref;

  bool get _isAdmin => ref.read(userProvider)?.isAdmin == true;

  Future<SubtitleFixPlan> plan(SubtitleFileRef file) async {
    final canUpload = canManageSubtitles(ref.read(userProvider)) && file.format != null;
    final bazarr = ref.read(bazarrClientProvider);
    if (bazarr == null || !file.isExternal || file.path == null || file.isLocalFile) {
      return SubtitleFixPlan(file: file, canUpload: canUpload, isAdmin: _isAdmin);
    }
    try {
      final target = await () async {
        final lookup = await loadSubtitleLookup(ref, itemId: file.itemId, mediaSourceId: file.mediaSourceId);
        final found = lookup.bazarr;
        return found == null ? null : await bazarr.reload(found) ?? found;
      }()
          .timeout(SubtitleFixLimits.bazarrLookup * 2);
      return SubtitleFixPlan(
        file: file,
        bazarr: target,
        bazarrFile: target?.fileNamed(file.fileName),
        canUpload: canUpload,
        isAdmin: _isAdmin,
      );
    } catch (error) {
      _log.warning('Asking Bazarr about ${file.path} failed: $error');
      return SubtitleFixPlan(file: file, canUpload: canUpload, isAdmin: _isAdmin);
    }
  }

  /// Makes [fix] and waits until the server lists the result.
  Future<SubtitleFixResult> apply(
    SubtitleFixPlan plan,
    SubtitleFix fix, {
    void Function(SubtitleFixPhase phase)? onPhase,
  }) async {
    if (!plan.supports(fix)) throw const SubtitleFixException('This fix is not available for this subtitle.');
    _currentItemId = plan.file.itemId;
    _currentSourceId = plan.file.mediaSourceId;
    try {
      if (plan.throughBazarr(fix)) return await _throughBazarr(plan, fix, onPhase);
      if (plan.keepsLocal) return await _keepLocal(plan, fix, onPhase);
      return await _inApp(plan, fix, onPhase);
    } finally {
      ref.read(subtitleFixProgressProvider.notifier).set(plan.file.fixKey, null);
    }
  }

  Future<SubtitleFixResult> _throughBazarr(
    SubtitleFixPlan plan,
    SubtitleFix fix,
    void Function(SubtitleFixPhase phase)? onPhase,
  ) async {
    final bazarr = ref.read(bazarrClientProvider);
    final target = plan.bazarr;
    final file = plan.bazarrFile;
    if (bazarr == null || target == null || file == null) throw const SubtitleFixException('Bazarr is not connected');

    final actions = switch (fix) {
      ShiftFix(:final offset) => [BazarrClient.shiftAction(offset)],
      FrameRateFix(:final from, :final to) => [BazarrClient.frameRateAction(from, to)],
      // The speed first: the offset was measured on the file at the
      // video's speed.
      SpeedAndShiftFix(:final rate, :final offset) => [
          if (!rate.same) BazarrClient.frameRateAction(rate.from, rate.to),
          if (offset != Duration.zero) BazarrClient.shiftAction(offset),
        ],
      RemoveHearingImpairedFix() => ['remove_HI'],
      SyncToAudioFix() => ['sync'],
      CommonErrorsFix() => ['OCR_fixes', 'common'],
      UppercaseFix() => ['fix_uppercase'],
      TranslateFix() => const <String>[],
    };

    // Translating writes a new file; so does removing the hearing-impaired
    // lines from a file named for them (the new one without the tag). The
    // rest rewrite the file under its own name.
    final original = plan.file.path ?? file.path ?? '';
    final withoutHi = fix is RemoveHearingImpairedFix ? _withoutHearingImpairedTag(original) : null;
    final newFile = fix is TranslateFix || (withoutHi != null && withoutHi != original);

    // What the file says before Bazarr is asked, to know when it says
    // something else. Bazarr answers a tool request before the file has
    // necessarily been written, and nothing below used to check: the file
    // was read again at once, the old lines came back, and the timing the
    // viewer had just set was taken off the player as "in the file now".
    String? before;
    final format = plan.file.format;
    if (!newFile && format != null) {
      try {
        before = await _download(plan.file, format);
      } catch (error) {
        _log.warning('Reading the subtitle before the fix failed: $error');
      }
    }
    // A move in time always changes the file; the tidying fixes may find
    // nothing to tidy.
    final mustChange = fix is ShiftFix || fix is FrameRateFix || fix is SpeedAndShiftFix || fix is SyncToAudioFix;
    var text = before;
    var confirmed = true;
    _JobWatch? translation;
    String? wroteElsewhere;
    var inSync = false;

    if (fix is SyncToAudioFix) {
      onPhase?.call(SubtitleFixPhase.syncing);
      final synced = await _awaitSync(bazarr, target, plan.file, file, format, before, wide: fix.wide);
      if (synced.path != null && !_sameFile(synced.path, original)) {
        // Written beside the old file rather than over it.
        wroteElsewhere = synced.path;
        text = null;
      } else {
        text = synced.text ?? text;
      }
      inSync = synced.inSync;
    } else if (fix is TranslateFix) {
      onPhase?.call(SubtitleFixPhase.translating);
      translation = await _JobWatch.start(bazarr, plan.file, ref, relevant: (j) => _named(j, 'translat'));
      await _bazarr(() => bazarr.translate(target, file, fix.toLanguage));
    } else {
      onPhase?.call(SubtitleFixPhase.working);
      // One request after the other, each waited for: common errors is two
      // tools on the same file, and the second asked while the first was
      // still writing read the old lines, or the first one's change was
      // taken for the whole fix.
      final until = clock.now().add(SubtitleFixLimits.tidy);
      for (final action in actions) {
        final jobs = await _JobWatch.start(bazarr, plan.file, ref);
        await _bazarr(() => bazarr.subtitleTool(target, file, action));
        final work = await _awaitJobs(jobs, until: until);
        if (work != _BazarrWork.done) confirmed = false;
        if (text != null) {
          final after = await _settledText(
            plan.file,
            format!,
            text,
            patience: work == _BazarrWork.done ? SubtitleFixLimits.settle : SubtitleFixLimits.unconfirmed,
          );
          if (after == text && work == _BazarrWork.stillRunning) throw _stillWorking;
          text = after;
        } else if (work == _BazarrWork.stillRunning) {
          throw _stillWorking;
        }
      }
    }

    if (wroteElsewhere == null && before != null && text == before) {
      _log.warning('The subtitle came out of Bazarr as it went in');
      // A sync that found the lines where they belong moves nothing.
      if (inSync) return SubtitleFixResult(path: original, inPlace: true, unchanged: true, inSync: true);
      if (mustChange) throw const SubtitleFixException("Bazarr didn't change the subtitle file.");
      return SubtitleFixResult(path: original, inPlace: true, unchanged: true);
    }

    String? path = original;
    if (wroteElsewhere != null) {
      onPhase?.call(SubtitleFixPhase.adding);
      path = wroteElsewhere;
    } else if (translation != null) {
      path = await _awaitTranslation(bazarr, target, translation);
      onPhase?.call(SubtitleFixPhase.adding);
    } else if (newFile) {
      onPhase?.call(SubtitleFixPhase.adding);
      // Done once Bazarr lists the new file; the work itself was done when
      // Bazarr (or its queue) said so.
      final known = target.subtitles.map((s) => s.path).toSet();
      final created = await _pollBazarr(
        every: const Duration(seconds: 2),
        patience: confirmed ? SubtitleFixLimits.settle : SubtitleFixLimits.unconfirmed,
        immediately: true,
        check: () async {
          final listed =
              (await bazarr.reload(target, timeout: SubtitleFixLimits.poll))?.subtitles.map((s) => s.path).nonNulls;
          if (listed == null) return null;
          // Written over a file of that name already there: not new, but
          // the old one is gone.
          if (withoutHi != null && listed.contains(withoutHi) && !listed.contains(original)) return withoutHi;
          return listed.firstWhereOrNull((p) => !known.contains(p));
        },
      );
      if (created == null) {
        _log.warning('Bazarr wrote no file without the hearing-impaired lines');
        return SubtitleFixResult(path: original, inPlace: true, unchanged: true);
      }
      path = created;
    } else {
      onPhase?.call(SubtitleFixPhase.adding);
    }
    await _refreshServer(plan.file.itemId);
    final stream = await _awaitStream(plan.file, (s) => _sameFile(s.path, path), attempts: 8);
    return SubtitleFixResult(path: stream?.path ?? path, stream: stream, inPlace: !newFile && wroteElsewhere == null);
  }

  /// Follows Bazarr's sync of [file] to its end, and says how it ended.
  ///
  /// A sync is a queued job, and its "completed" says only that the job
  /// stopped: Bazarr 1.5 marks a sync it rejected - ffsubsync's answer not
  /// trusted, the file left as it was - completed too, renamed "Sync failed
  /// ..." with the reason as its message, and writes no history entry. The
  /// app waited for that entry for the whole six minutes after a sync that
  /// had ended in under one. So the job's end is the end: a history entry,
  /// a changed file or a new one is a sync made; Bazarr's reason for
  /// refusing is the error; a job done with none of those found the lines
  /// where they were. Without a queue to ask (before 1.5), only the history
  /// entry tells, as before.
  Future<_SyncEnd> _awaitSync(
    BazarrClient bazarr,
    BazarrTarget target,
    SubtitleFileRef sub,
    BazarrSubtitleFile file,
    SubtitleTextFormat? format,
    String? before, {
    bool wide = false,
  }) async {
    final seen = (await _bazarr(() => bazarr.history(target, timeout: SubtitleFixLimits.poll)))
        .map((e) => e.identity)
        .toSet();
    final known = target.subtitles.map((s) => s.path).nonNulls.toSet();
    final jobs = await _JobWatch.start(bazarr, sub, ref, relevant: (j) => _named(j, 'sync'));
    await _bazarr(
        () => bazarr.subtitleTool(target, file, 'sync', options: wide ? BazarrClient.wideSyncOptions : const {}));
    DateTime? endedAt;
    final end = await _pollBazarr<_SyncEnd>(
      every: const Duration(seconds: 3),
      patience: SubtitleFixLimits.sync,
      check: () async {
        await jobs.read(failure: _syncFailed);
        final entry = (await bazarr.history(target, timeout: SubtitleFixLimits.poll))
            .firstWhereOrNull((e) => !seen.contains(e.identity) && e.action == 5);
        if (entry != null) {
          // Written, but perhaps not yet to be read: the file is looked at
          // below, as before.
          String? text;
          if (before != null && format != null && _sameFile(entry.path ?? file.path, file.path)) {
            // The job is done when its entry is written; without a queue
            // the file may still be on its way.
            final patience = jobs.available ? SubtitleFixLimits.settle : SubtitleFixLimits.unconfirmed;
            text = await _settledText(sub, format, before, patience: patience);
          }
          return _SyncEnd(path: entry.path, text: text, inSync: before != null && text == before);
        }
        if (!(jobs.available && jobs.seen && jobs.finished)) return null;
        final job = jobs.current!;
        final refused = _syncRefusal(job);
        if (refused != null) throw SubtitleSyncRefused('$_syncFailed: $refused', wide: wide);
        endedAt ??= clock.now();
        // The file may be written a moment after the job says it is done.
        if (before != null && format != null) {
          final now = await _download(sub, format, timeout: const Duration(seconds: 8));
          if (now != before) return _SyncEnd(text: now);
        }
        final listed = (await bazarr.reload(target, timeout: SubtitleFixLimits.poll))?.subtitles.map((s) => s.path);
        final created = listed?.nonNulls.firstWhereOrNull((p) => !known.contains(p) && _sameVideo(p, file.path));
        if (created != null) return _SyncEnd(path: created);
        if (clock.now().difference(endedAt!) < SubtitleFixLimits.settle) return null;
        _log.info('Bazarr finished the sync and changed nothing: ${_bazarrWords(job.message)}');
        return _SyncEnd(text: before, inSync: true);
      },
    );
    if (end != null) return end;
    final job = jobs.current;
    if (job != null && !job.finished) {
      final done = job.fraction == null ? '' : ' (${(job.fraction! * 100).round()}%)';
      throw SubtitleFixException('Bazarr is still syncing this subtitle$done. The synced file is there the next time '
          'it is switched on, once Bazarr is done.');
    }
    throw const SubtitleFixException(
        "Bazarr didn't finish syncing this subtitle in time. If it still does, the synced file shows up "
        'after a refresh; otherwise its log says why.');
  }

  static const _syncFailed = "Bazarr couldn't sync this subtitle";

  /// Bazarr's reason for refusing a sync it marked completed (see
  /// [_awaitSync]), or null when it did not refuse: "English subtitles
  /// synchronization was rejected, original subtitles left untouched."
  static String? _syncRefusal(BazarrJob job) {
    final name = job.name?.toLowerCase() ?? '';
    final message = _bazarrWords(job.message);
    final said = message.toLowerCase();
    final refused = name.contains('fail') ||
        said.contains('reject') ||
        said.contains('fail') ||
        said.contains('unable') ||
        said.contains('error');
    if (!refused) return null;
    return message.isEmpty ? 'it gave no reason; its log (System > Logs) says why.' : message;
  }

  /// Whether [path] is a subtitle for the same video as [original]: a sync
  /// written under another name keeps the video's part of it.
  static bool _sameVideo(String path, String? original) {
    final name = subtitleFileName(original);
    final dot = name.indexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    return stem.isNotEmpty && subtitleFileName(path).startsWith(stem);
  }

  static const _stillWorking = SubtitleFixException(
      'Bazarr is still working on this subtitle. If it finishes, the fixed file is there the next time it is '
      'switched on.');

  /// [path] without the tag that marks a file as for the hard of hearing
  /// (`.en.hi.srt` to `.en.srt`), the name Bazarr writes the lines without
  /// them to.
  static String _withoutHearingImpairedTag(String path) =>
      path.replaceFirst(RegExp(r'\.(hi|sdh|cc)(\.[^.\\/]+)$', caseSensitive: false), r'$2');

  /// Whether Bazarr's [job] is one of the kind [word] names ("Translating
  /// from EN to NL", "Syncing ..."); one without a name might be.
  static bool _named(BazarrJob job, String word) => job.name?.toLowerCase().contains(word) ?? true;

  /// Bazarr's own word on the work a request started: the request's answer
  /// when it ran the tool while answering, every job it queued since
  /// [jobs] started finished when it queued one. Throws when one of those
  /// failed.
  Future<_BazarrWork> _awaitJobs(_JobWatch jobs, {required DateTime until}) async {
    if (!jobs.available) return _BazarrWork.unconfirmed;
    final left = until.difference(clock.now());
    final settled = await _pollBazarr<bool>(
      every: const Duration(seconds: 2),
      patience: left.isNegative ? Duration.zero : left,
      immediately: true,
      check: () async {
        await jobs.read(failure: "Bazarr couldn't do this");
        return !jobs.available || jobs.finished ? true : null;
      },
    );
    if (settled == null) return _BazarrWork.stillRunning;
    return jobs.available ? _BazarrWork.done : _BazarrWork.unconfirmed;
  }

  /// Waits for Bazarr's translation to be a file it lists, following its
  /// job: its progress goes to the notice, its error is the fix's. It is
  /// given up once the job has not moved for [SubtitleFixLimits.translate]
  /// - a translator that stopped answering - or after
  /// [SubtitleFixLimits.translateMost] in all. The new file's path.
  Future<String> _awaitTranslation(BazarrClient bazarr, BazarrTarget target, _JobWatch jobs) async {
    final known = target.subtitles.map((s) => s.path).toSet();
    final started = clock.now();
    var moved = started;
    int? lastProgress;
    DateTime? finishedAt;
    var failures = 0;
    while (true) {
      try {
        final listed =
            (await bazarr.reload(target, timeout: SubtitleFixLimits.poll))?.subtitles.map((s) => s.path).nonNulls;
        final created = listed?.firstWhereOrNull((p) => !known.contains(p));
        if (created != null) return created;
        await jobs.read(failure: "Bazarr couldn't translate this subtitle");
        failures = 0;
      } on SubtitleFixException {
        rethrow;
      } catch (error) {
        _log.fine('Waiting on the translation failed: $error');
        if (++failures >= SubtitleFixLimits.pollFailures) throw const SubtitleFixException('Bazarr stopped answering.');
      }
      final now = clock.now();
      final job = jobs.current;
      if (job != null && job.progress != lastProgress) {
        lastProgress = job.progress;
        moved = now;
      }
      if (jobs.seen && jobs.finished) {
        // Its job is done; the file may take a moment to be listed.
        finishedAt ??= now;
        if (now.difference(finishedAt) >= SubtitleFixLimits.settle) {
          throw const SubtitleFixException(
              'Bazarr finished translating but wrote no file. Its log (System > Logs) says why.');
        }
      } else if (now.difference(moved) >= SubtitleFixLimits.translate ||
          now.difference(started) >= SubtitleFixLimits.translateMost) {
        break;
      }
      await Future<void>.delayed(const Duration(seconds: 3));
    }
    final job = jobs.current;
    if (job != null && !job.finished) {
      final why = _bazarrWords(job.message);
      if (job.progress == 0) {
        throw SubtitleFixException("Bazarr's translator isn't answering${why.isEmpty ? '' : ' ($why)'}. Bazarr keeps "
            'trying; the translation shows up if it finishes.');
      }
      final done = job.fraction == null ? '' : ' (${(job.fraction! * 100).round()}%)';
      throw SubtitleFixException('Bazarr is still translating$done. The translation shows up when it is done.');
    }
    // No job to follow, and no file: most likely no translator at all.
    throw const SubtitleFixException("Bazarr couldn't translate this subtitle. Check that a translator is set up "
        'in Bazarr (Settings > Subtitles > Translating).');
  }

  Future<T> _bazarr<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on BazarrException catch (error) {
      throw SubtitleFixException(error.message ?? error.error.name);
    } on TimeoutException {
      throw const SubtitleFixException("Bazarr didn't answer in time.");
    } on IOException {
      throw const SubtitleFixException("Bazarr couldn't be reached.");
    } on http.ClientException {
      throw const SubtitleFixException("Bazarr couldn't be reached.");
    }
  }

  /// Asks [check] [every] so often until it has an answer, for at most
  /// [patience]. Null when the time ran out; throws when Bazarr stopped
  /// answering altogether, rather than waiting out the rest of the time.
  Future<T?> _pollBazarr<T>({
    required Duration every,
    required Duration patience,
    required Future<T?> Function() check,
    bool immediately = false,
  }) async {
    var expired = false;
    final deadline = Timer(patience, () => expired = true);
    var failures = 0;
    var first = true;
    try {
      while (!expired) {
        if (!first || !immediately) await Future<void>.delayed(every);
        first = false;
        try {
          final found = await check();
          failures = 0;
          if (found != null) return found;
        } on SubtitleFixException {
          // Bazarr's own answer that it failed: not a missed poll.
          rethrow;
        } catch (error) {
          _log.fine('Waiting on Bazarr failed: $error');
          if (++failures >= SubtitleFixLimits.pollFailures) {
            throw const SubtitleFixException('Bazarr stopped answering.');
          }
        }
      }
    } finally {
      deadline.cancel();
    }
    _log.warning('Gave up waiting on Bazarr after ${patience.inSeconds}s');
    return null;
  }

  Future<SubtitleFixResult> _inApp(
    SubtitleFixPlan plan,
    SubtitleFix fix,
    void Function(SubtitleFixPhase phase)? onPhase,
  ) async {
    final file = plan.file;
    final format = file.format;
    if (format == null) throw const SubtitleFixException('Only text subtitles (SRT, VTT, ASS) can be changed.');
    onPhase?.call(SubtitleFixPhase.working);

    final text = await _download(file, format);
    final fixed = _fixText(text, format, fix);
    onPhase?.call(SubtitleFixPhase.adding);

    // The fixed file keeps the old one's name - its language as written
    // (en stays en, not eng), its forced and hearing-impaired tags - so it
    // is the same file to everyone after. Removing the hearing-impaired
    // lines drops that tag. A name another file already has is not used:
    // Jellyfin adds to a folder, it never writes over a file.
    final source = await _source();
    final listed = _subtitlesOf(source) ?? const <dto.MediaStream>[];
    final kept = _uploadName(file, videoPath: source?.path, format: format, dropHearingImpaired: fix is RemoveHearingImpairedFix);
    bool sameName(String? path, String name) => subtitleFileName(path).toLowerCase() == name.toLowerCase();
    final inPlace = kept != null && sameName(file.path, kept.fileName);
    final taken = kept != null && !inPlace && listed.any((s) => sameName(s.path, kept.fileName));
    final canDelete = _isAdmin && file.isExternal && file.path != null;
    final name = kept == null || taken || (inPlace && !canDelete)
        ? (
            language: file.language ?? 'und',
            forced: file.forced,
            hearingImpaired: fix is RemoveHearingImpairedFix ? false : file.hearingImpaired,
            fileName: '',
          )
        : kept;
    Future<dto.MediaStream?> send(String body) => upload(
          itemId: file.itemId,
          mediaSourceId: file.mediaSourceId,
          text: body,
          format: format,
          language: name.language,
          forced: name.forced,
          hearingImpaired: name.hearingImpaired,
        );

    if (inPlace && canDelete) {
      // Under its own name: the old file goes first, since Jellyfin would
      // only add the new one beside it. Should the upload fail, the old
      // text goes back under that name.
      await _removeOld(file, listed, failure: "The old file couldn't be removed, so nothing was changed.");
      try {
        final stream = await send(fixed);
        return SubtitleFixResult(path: stream?.path ?? file.path, stream: stream, inPlace: stream != null);
      } catch (error) {
        _log.warning('Uploading the fixed subtitle failed ($error); putting the old one back');
        try {
          await send(text);
        } catch (again) {
          _log.severe('Putting the old subtitle back failed too: $again');
        }
        rethrow;
      }
    }

    final stream = await send(fixed);
    // The new copy is in; the old one goes when this account may delete it.
    var oldKept = false;
    if (stream != null && canDelete) {
      try {
        await _removeOld(file, _subtitlesOf(await _source()) ?? listed, failure: '');
      } catch (error) {
        _log.warning('Removing the old copy failed: $error');
        oldKept = true;
      }
    }
    return SubtitleFixResult(path: stream?.path, stream: stream, oldKept: oldKept);
  }

  /// Removes [file] from the server, the way any removal goes: tried again
  /// on trouble, and checked. [listed] is what the server lists now, for
  /// the file's current number. Throws [failure] when it stays.
  Future<void> _removeOld(SubtitleFileRef file, List<dto.MediaStream> listed, {required String failure}) async {
    final old = listed.firstWhereOrNull((s) => s.path == file.path);
    if (old?.index == null) return;
    try {
      await ref.read(subtitleFileActionsProvider).remove(SubtitleRemoval(
            itemId: file.itemId,
            index: old!.index!,
            path: file.path,
            jellyfinCanDelete: true,
          ));
    } catch (error) {
      if (failure.isEmpty) rethrow;
      _log.warning('Removing ${file.fileName} failed: $error');
      throw SubtitleFixException(failure);
    }
  }

  /// What Jellyfin's upload needs to write [file]'s name again. Jellyfin
  /// names an upload `<video>.<language>[.forced][.sdh].<format>`, the
  /// language as sent; so the part of the old name between the video's and
  /// the format is sent back as the language, its trailing forced and sdh
  /// as the flags. Null when the file is not named after the video.
  static ({String language, bool forced, bool hearingImpaired, String fileName})? _uploadName(
    SubtitleFileRef file, {
    required String? videoPath,
    required SubtitleTextFormat format,
    bool dropHearingImpaired = false,
  }) {
    final video = subtitleFileName(videoPath);
    final dot = video.lastIndexOf('.');
    final stem = dot > 0 ? video.substring(0, dot) : video;
    final name = file.fileName;
    final ext = _extension(format);
    final lower = name.toLowerCase();
    if (stem.isEmpty || !lower.startsWith('${stem.toLowerCase()}.') || !lower.endsWith('.$ext')) return null;
    if (name.length <= stem.length + ext.length + 2) return null;
    var parts = name.substring(stem.length + 1, name.length - ext.length - 1).split('.');
    if (dropHearingImpaired) parts = parts.where((p) => !{'hi', 'sdh', 'cc'}.contains(p.toLowerCase())).toList();
    var hearingImpaired = false;
    var forced = false;
    if (parts.length > 1 && parts.last.toLowerCase() == 'sdh') {
      hearingImpaired = true;
      parts.removeLast();
    }
    if (parts.length > 1 && parts.last.toLowerCase() == 'forced') {
      forced = true;
      parts.removeLast();
    }
    if (parts.isEmpty || parts.any((p) => p.isEmpty)) return null;
    final language = parts.join('.');
    return (
      language: language,
      forced: forced,
      hearingImpaired: hearingImpaired,
      fileName: '$stem.$language${forced ? '.forced' : ''}${hearingImpaired ? '.sdh' : ''}.$ext',
    );
  }

  /// Makes [fix] here and keeps the result on this device: the file itself
  /// rewritten when it is one kept here, a fixed copy beside the server's
  /// otherwise.
  Future<SubtitleFixResult> _keepLocal(
    SubtitleFixPlan plan,
    SubtitleFix fix,
    void Function(SubtitleFixPhase phase)? onPhase,
  ) async {
    final file = plan.file;
    final format = file.format!;
    onPhase?.call(SubtitleFixPhase.working);
    final text = await _download(file, format);
    final fixed = _fixText(text, format, fix);
    final store = ref.read(localSubtitlesProvider.notifier);
    final existing = file.isLocalFile ? store.byIndex(file.index) : null;
    final kept = await store.add(
      sourceId: existing?.sourceId ?? file.mediaSourceId ?? file.itemId,
      text: fixed,
      format: _extension(format),
      label: existing?.label ?? file.label ?? file.fileName,
      language: existing?.language ?? file.language ?? '',
      forced: file.forced,
      hearingImpaired: fix is RemoveHearingImpairedFix ? false : file.hearingImpaired,
      replacing: existing,
    );
    return SubtitleFixResult(path: kept.path, inPlace: existing != null, local: true);
  }

  String _fixText(String text, SubtitleTextFormat format, SubtitleFix fix) => switch (fix) {
        ShiftFix(:final offset) => shiftSubtitle(text, format, offset),
        FrameRateFix(:final from, :final to) => changeSubtitleFrameRate(text, format, from, to),
        SpeedAndShiftFix(:final map) => retimeSubtitle(text, format, map),
        RemoveHearingImpairedFix() => removeHearingImpaired(text, format),
        _ => throw const SubtitleFixException('This needs Bazarr.'),
      };

  static String _extension(SubtitleTextFormat format) => switch (format) {
        SubtitleTextFormat.srt => 'srt',
        SubtitleTextFormat.vtt => 'vtt',
        SubtitleTextFormat.ass => 'ass',
      };

  /// Hands the server a subtitle file for [itemId], for everyone, and waits
  /// until it lists it. The new stream, or null when it never showed.
  Future<dto.MediaStream?> upload({
    required String itemId,
    String? mediaSourceId,
    required String text,
    required SubtitleTextFormat format,
    required String language,
    bool forced = false,
    bool hearingImpaired = false,
  }) async {
    _currentItemId = itemId;
    _currentSourceId = mediaSourceId;
    final before = (await _streams() ?? const <dto.MediaStream>[]).map((s) => s.path).nonNulls.toSet();
    final response = await ref.read(jellyApiProvider).api.videosItemIdSubtitlesPost(
          itemId: itemId,
          body: dto.UploadSubtitleDto(
            language: language.isEmpty ? 'und' : language,
            format: _extension(format),
            isForced: forced,
            isHearingImpaired: hearingImpaired,
            data: base64Encode(utf8.encode(text)),
          ),
        )
        .timeout(SubtitleFixLimits.upload, onTimeout: () => throw _serverSlow);
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const SubtitleFixException('The server does not allow this account to change subtitles.');
    }
    if (!response.isSuccessful) throw SubtitleFixException('The server refused the file (${response.statusCode}).');
    return _awaitStream(
      SubtitleFileRef(itemId: itemId, index: -1, mediaSourceId: mediaSourceId),
      (s) => s.isExternal == true && s.path != null && !before.contains(s.path),
      attempts: 12,
    );
  }

  /// [file]'s text as the server has it, or as this device keeps it; null
  /// for a subtitle that is not text. [as] asks the server for it in that
  /// format rather than the file's own - it converts any text subtitle.
  Future<String?> readText(
    SubtitleFileRef file, {
    SubtitleTextFormat? as,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final format = as ?? file.format;
    return format == null ? null : _download(file, format, timeout: timeout);
  }

  /// The subtitle's text as the server has it, or as this device keeps it.
  Future<String> _download(
    SubtitleFileRef file,
    SubtitleTextFormat format, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (file.isLocalFile && file.path != null) {
      return decodeSubtitleBytes(await File(file.path!).readAsBytes());
    }
    final extension = switch (format) {
      SubtitleTextFormat.srt => 'srt',
      SubtitleTextFormat.vtt => 'vtt',
      SubtitleTextFormat.ass => 'ass',
    };
    final url = subtitleStreamUrl(
      ref,
      itemId: file.itemId,
      mediaSourceId: file.mediaSourceId,
      index: file.index,
      extension: extension,
    );
    final response = await http.get(Uri.parse(url)).timeout(timeout, onTimeout: () => throw _serverSlow);
    if (response.statusCode != 200) {
      throw SubtitleFixException('Could not read the subtitle from the server (${response.statusCode}).');
    }
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }

  /// The file's text once Bazarr's work on it has had [patience] to show:
  /// the first that differs from [before], or [before] when nothing
  /// changed in that time.
  Future<String> _settledText(
    SubtitleFileRef file,
    SubtitleTextFormat format,
    String before, {
    required Duration patience,
  }) async {
    // The clock's stopwatch, so a test on fake time sees the wait end.
    final timer = clock.stopwatch()..start();
    while (true) {
      try {
        final now = await _download(file, format, timeout: const Duration(seconds: 8));
        if (now != before) {
          _log.info('The rewritten subtitle was there after ${timer.elapsedMilliseconds}ms');
          return now;
        }
      } catch (error) {
        _log.fine('Reading the subtitle after the fix failed: $error');
      }
      if (timer.elapsed >= patience) break;
      await Future<void>.delayed(const Duration(milliseconds: 700));
    }
    _log.info('The subtitle had not changed ${timer.elapsedMilliseconds}ms after the fix');
    return before;
  }

  /// Asks the server to look at the item's folder again. Only a nudge: the
  /// wait for the file to be listed follows either way.
  Future<void> _refreshServer(String itemId) async {
    if (!_isAdmin) return;
    try {
      await ref
          .read(jellyApiProvider)
          .api
          .itemsItemIdRefreshPost(
            itemId: itemId,
            metadataRefreshMode: dto.ItemsItemIdRefreshPostMetadataRefreshMode.$default,
            imageRefreshMode: dto.ItemsItemIdRefreshPostImageRefreshMode.$default,
          )
          .timeout(SubtitleFixLimits.server);
    } catch (error) {
      _log.warning('Asking the server to refresh the item failed: $error');
    }
  }

  static const _serverSlow = SubtitleFixException("The server didn't answer in time.");

  String? _currentItemId;
  String? _currentSourceId;

  /// The playing version of the item, as the server has it now; null when
  /// it could not be asked.
  Future<dto.MediaSourceInfo?> _source() async {
    final itemId = _currentItemId;
    if (itemId == null) return null;
    try {
      final response = await ref
          .read(jellyApiProvider)
          .api
          .itemsItemIdGet(itemId: itemId, userId: ref.read(userProvider)?.id)
          .timeout(SubtitleFixLimits.server);
      return response.body?.mediaSources.sourceFor(_currentSourceId);
    } catch (error) {
      _log.fine('Listing subtitles failed: $error');
      return null;
    }
  }

  static List<dto.MediaStream>? _subtitlesOf(dto.MediaSourceInfo? source) =>
      source?.mediaStreams?.where((s) => s.type == dto.MediaStreamType.subtitle).toList();

  Future<List<dto.MediaStream>?> _streams() async => _subtitlesOf(await _source());

  Future<dto.MediaStream?> _awaitStream(
    SubtitleFileRef file,
    bool Function(dto.MediaStream stream) wanted, {
    required int attempts,
  }) async {
    for (var attempt = 0; attempt < attempts; attempt++) {
      await Future<void>.delayed(Duration(milliseconds: attempt == 0 ? 600 : 1500));
      final found = (await _streams())?.firstWhereOrNull(wanted);
      if (found != null) return found;
    }
    return null;
  }

  static bool _sameFile(String? a, String? b) => a != null && b != null && subtitleFileName(a) == subtitleFileName(b);
}

/// A subtitle file's text: UTF-8 when it is, Windows-1252/Latin-1 when it is
/// not - the older .srt files found next to films often are.
String decodeSubtitleBytes(List<int> bytes) {
  var start = 0;
  if (bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) start = 3;
  final body = bytes.sublist(start);
  try {
    return utf8.decode(body);
  } on FormatException {
    return latin1.decode(body);
  }
}

/// How Bazarr's sync of a file ended (see [SubtitleFixService._awaitSync]).
class _SyncEnd {
  const _SyncEnd({this.path, this.text, this.inSync = false});

  /// The file Bazarr wrote, when it says or lists one.
  final String? path;

  /// The file's text after the sync, when it was read.
  final String? text;

  /// Done, and nothing moved.
  final bool inSync;
}

/// What Bazarr said of the work a request started.
enum _BazarrWork {
  /// Done: it ran the tool while it answered, or its queue says so.
  done,

  /// No queue to ask: only the file can tell.
  unconfirmed,

  /// Its queue still had it running when the time was up.
  stillRunning,
}

/// Bazarr's queue, followed for the work one request asked of it: the jobs
/// that appeared since [start], their progress for the fix's notice
/// ([subtitleFixProgressProvider]), and their failure as the fix's error, in
/// Bazarr's own words.
class _JobWatch {
  _JobWatch._(this._bazarr, this._before, this._file, this._ref, this._relevant);

  /// What is in the queue before the request; a Bazarr without one (before
  /// 1.5) is followed by its files only. With [relevant], a job of that
  /// kind already at work is followed as well: Bazarr starts no second job
  /// for the same work - a translation asked again while the last one is
  /// still retrying gets none of its own - and that job's fate is this
  /// request's.
  static Future<_JobWatch> start(
    BazarrClient bazarr,
    SubtitleFileRef file,
    Ref ref, {
    bool Function(BazarrJob job)? relevant,
  }) async {
    Set<int>? before;
    try {
      final jobs = await bazarr.jobs(timeout: SubtitleFixLimits.poll);
      before = jobs?.where((j) => relevant == null || j.finished || !relevant(j)).map((j) => j.id).toSet();
    } catch (error) {
      _log.fine("Reading Bazarr's queue failed: $error");
    }
    return _JobWatch._(bazarr, before, file, ref, relevant);
  }

  final BazarrClient _bazarr;
  final Set<int>? _before;
  final SubtitleFileRef _file;
  final Ref _ref;
  final bool Function(BazarrJob job)? _relevant;
  var _lost = false;

  /// The jobs that appeared since [start], as last read.
  List<BazarrJob> ours = const [];

  bool get available => _before != null && !_lost;
  bool get seen => ours.isNotEmpty;
  bool get finished => ours.every((j) => j.finished);

  /// The one still at work, or the last one.
  BazarrJob? get current => ours.firstWhereOrNull((j) => !j.finished) ?? ours.lastOrNull;

  /// Reads the queue once. Throws a [SubtitleFixException] - [failure],
  /// then Bazarr's message - when one of the jobs failed.
  Future<void> read({required String failure}) async {
    final before = _before;
    if (before == null || _lost) return;
    final jobs = await _bazarr.jobs(timeout: SubtitleFixLimits.poll);
    if (jobs == null) {
      _lost = true;
      return;
    }
    ours = jobs.where((j) => !before.contains(j.id) && (_relevant?.call(j) ?? true)).toList();
    final working = current;
    _ref
        .read(subtitleFixProgressProvider.notifier)
        .set(_file.fixKey, working == null || working.finished ? null : working.fraction);
    final failed = ours.firstWhereOrNull((j) => j.failed);
    if (failed != null) {
      final why = _bazarrWords(failed.message);
      throw SubtitleFixException('$failure${why.isEmpty ? '.' : ': $why'}');
    }
  }
}

/// Bazarr's own message on one line, short enough for a notice.
String _bazarrWords(String? message) {
  final words = (message ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  return words.length <= 180 ? words : '${words.substring(0, 179).trimRight()}…';
}
