import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:chudder/models/items/media_source_choice.dart';
import 'package:chudder/models/subtitles/subtitle_text_tools.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/subtitles/bazarr_client.dart';
import 'package:chudder/providers/subtitles/local_subtitles_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_file_actions.dart';
import 'package:chudder/providers/subtitles/subtitle_finder_provider.dart';
import 'package:chudder/providers/user_provider.dart';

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
  const SyncToAudioFix();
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

  String get fileName {
    final value = path ?? '';
    final separator = value.lastIndexOf(RegExp(r'[\\/]'));
    return separator == -1 ? value : value.substring(separator + 1);
  }

  SubtitleTextFormat? get format =>
      subtitleTextFormatOf(codec) ?? subtitleTextFormatOf(path?.split('.').lastOrNull);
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
  const SubtitleFixResult({this.path, this.stream, this.inPlace = false, this.oldKept = false, this.local = false});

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
  static const translate = Duration(minutes: 3);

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
    if (plan.throughBazarr(fix)) return _throughBazarr(plan, fix, onPhase);
    if (plan.keepsLocal) return _keepLocal(plan, fix, onPhase);
    return _inApp(plan, fix, onPhase);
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
      RemoveHearingImpairedFix() => ['remove_HI'],
      SyncToAudioFix() => ['sync'],
      CommonErrorsFix() => ['OCR_fixes', 'common'],
      UppercaseFix() => ['fix_uppercase'],
      TranslateFix() => const <String>[],
    };

    // What the file says before Bazarr is asked, to know when it says
    // something else. Bazarr answers a tool request before the file has
    // necessarily been written, and nothing below used to check: the file
    // was read again at once, the old lines came back, and the timing the
    // viewer had just set was taken off the player as "in the file now".
    final rewrites = !(fix is RemoveHearingImpairedFix || fix is TranslateFix);
    String? before;
    final format = plan.file.format;
    if (rewrites && format != null) {
      try {
        before = await _download(plan.file, format);
      } catch (error) {
        _log.warning('Reading the subtitle before the fix failed: $error');
      }
    }

    if (fix is SyncToAudioFix) {
      // A sync is a queued job that reports "completed" even when it gave
      // up; the only sure sign it worked is the history entry it writes.
      onPhase?.call(SubtitleFixPhase.syncing);
      final seen = (await _bazarr(() => bazarr.history(target, timeout: SubtitleFixLimits.poll)))
          .map((e) => e.identity)
          .toSet();
      await _bazarr(() => bazarr.subtitleTool(target, file, actions.single));
      final done = await _pollBazarr(
        every: const Duration(seconds: 3),
        patience: SubtitleFixLimits.sync,
        check: () async => (await bazarr.history(target, timeout: SubtitleFixLimits.poll))
            .firstWhereOrNull((e) => !seen.contains(e.identity) && e.action == 5),
      );
      if (done == null) {
        throw const SubtitleFixException(
            "Bazarr didn't finish syncing this subtitle in time. If it still does, the synced file shows up "
            'after a refresh; otherwise its log says why.');
      }
    } else if (fix is TranslateFix) {
      onPhase?.call(SubtitleFixPhase.translating);
      await _bazarr(() => bazarr.translate(target, file, fix.toLanguage));
    } else {
      onPhase?.call(SubtitleFixPhase.working);
      for (final action in actions) {
        await _bazarr(() => bazarr.subtitleTool(target, file, action));
      }
    }

    if (before != null && format != null) {
      // A move in time always changes the file; the tidying fixes may find
      // nothing to tidy.
      await _awaitRewrite(
        plan.file,
        format,
        before,
        mustChange: fix is ShiftFix || fix is FrameRateFix || fix is SyncToAudioFix,
      );
    }

    onPhase?.call(SubtitleFixPhase.adding);
    // Removing the hearing-impaired lines and translating write to a new
    // name; everything else rewrites the file under its own. A translation
    // can take a while to appear.
    String? path = plan.file.path;
    final newFile = fix is RemoveHearingImpairedFix || fix is TranslateFix;
    if (newFile) {
      final known = target.subtitles.map((s) => s.path).toSet();
      final created = await _pollBazarr(
        every: const Duration(seconds: 2),
        patience: fix is TranslateFix ? SubtitleFixLimits.translate : const Duration(seconds: 10),
        immediately: true,
        check: () async => (await bazarr.reload(target, timeout: SubtitleFixLimits.poll))
            ?.subtitles
            .map((s) => s.path)
            .nonNulls
            .firstWhereOrNull((p) => !known.contains(p)),
      );
      if (created != null) {
        path = created;
      } else if (fix is TranslateFix) {
        throw const SubtitleFixException("Bazarr couldn't translate this subtitle. Check that a translator is set up "
            'in Bazarr (Settings > Subtitles > Translating).');
      }
    }
    await _refreshServer(plan.file.itemId);
    final stream = await _awaitStream(plan.file, (s) => _sameFile(s.path, path), attempts: 8);
    return SubtitleFixResult(path: stream?.path ?? path, stream: stream, inPlace: !newFile);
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
    final fixed = switch (fix) {
      ShiftFix(:final offset) => shiftSubtitle(text, format, offset),
      FrameRateFix(:final from, :final to) => changeSubtitleFrameRate(text, format, from, to),
      RemoveHearingImpairedFix() => removeHearingImpaired(text, format),
      _ => throw const SubtitleFixException('This needs Bazarr.'),
    };

    final before = (await _streams() ?? const <dto.MediaStream>[]).map((s) => s.path).nonNulls.toSet();
    onPhase?.call(SubtitleFixPhase.adding);
    final response = await ref.read(jellyApiProvider).api.videosItemIdSubtitlesPost(
          itemId: file.itemId,
          body: dto.UploadSubtitleDto(
            language: file.language ?? 'und',
            format: switch (format) {
              SubtitleTextFormat.srt => 'srt',
              SubtitleTextFormat.vtt => 'vtt',
              SubtitleTextFormat.ass => 'ass',
            },
            isForced: file.forced,
            isHearingImpaired: fix is RemoveHearingImpairedFix ? false : file.hearingImpaired,
            data: base64Encode(utf8.encode(fixed)),
          ),
        )
        .timeout(SubtitleFixLimits.upload, onTimeout: () => throw _serverSlow);
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const SubtitleFixException('The server does not allow this account to change subtitles.');
    }
    if (!response.isSuccessful) throw SubtitleFixException('The server refused the new file (${response.statusCode}).');

    final stream = await _awaitStream(file, (s) => s.isExternal == true && s.path != null && !before.contains(s.path),
        attempts: 12);

    // The new copy is in; the old one goes when this account may delete it -
    // the way any removal goes: tried again on trouble, and checked.
    var oldKept = false;
    if (stream != null && _isAdmin && file.isExternal && file.path != null) {
      final old = (await _streams())?.firstWhereOrNull((s) => s.path == file.path);
      if (old?.index != null) {
        try {
          await ref.read(subtitleFileActionsProvider).remove(SubtitleRemoval(
                itemId: file.itemId,
                index: old!.index!,
                path: file.path,
                jellyfinCanDelete: true,
              ));
        } catch (error) {
          _log.warning('Removing the old copy failed: $error');
          oldKept = true;
        }
      }
    }
    return SubtitleFixResult(path: stream?.path, stream: stream, oldKept: oldKept);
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
    final url = buildServerUrl(
      ref,
      pathSegments: [
        'Videos',
        file.itemId,
        file.mediaSourceId ?? file.itemId,
        'Subtitles',
        '${file.index}',
        '0',
        'Stream.$extension',
      ],
      queryParameters: authQueryParameters(ref.read(userProvider)?.credentials.token),
    );
    final response = await http.get(Uri.parse(url)).timeout(timeout, onTimeout: () => throw _serverSlow);
    if (response.statusCode != 200) {
      throw SubtitleFixException('Could not read the subtitle from the server (${response.statusCode}).');
    }
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }

  /// Waits until the server hands out something other than [before] for
  /// [file]: the rewrite has landed and can be played.
  Future<void> _awaitRewrite(
    SubtitleFileRef file,
    SubtitleTextFormat format,
    String before, {
    required bool mustChange,
  }) async {
    // The clock's stopwatch, so a test on fake time sees the wait end.
    final timer = clock.stopwatch()..start();
    final patience = mustChange ? const Duration(seconds: 30) : const Duration(seconds: 4);
    while (timer.elapsed < patience) {
      try {
        if (await _download(file, format, timeout: const Duration(seconds: 8)) != before) {
          _log.info('The rewritten subtitle was there after ${timer.elapsedMilliseconds}ms');
          return;
        }
      } catch (error) {
        _log.fine('Reading the subtitle after the fix failed: $error');
      }
      await Future<void>.delayed(const Duration(milliseconds: 700));
    }
    _log.warning('The subtitle had not changed ${timer.elapsedMilliseconds}ms after the fix');
    if (mustChange) throw const SubtitleFixException("Bazarr didn't change the subtitle file.");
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

  Future<List<dto.MediaStream>?> _streams() async {
    final itemId = _currentItemId;
    if (itemId == null) return null;
    try {
      final response = await ref
          .read(jellyApiProvider)
          .api
          .itemsItemIdGet(itemId: itemId, userId: ref.read(userProvider)?.id)
          .timeout(SubtitleFixLimits.server);
      final source = response.body?.mediaSources.sourceFor(_currentSourceId);
      return (source?.mediaStreams ?? const []).where((s) => s.type == dto.MediaStreamType.subtitle).toList();
    } catch (error) {
      _log.fine('Listing subtitles failed: $error');
      return null;
    }
  }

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

  static bool _sameFile(String? a, String? b) {
    if (a == null || b == null) return false;
    String name(String p) => p.substring(p.lastIndexOf(RegExp(r'[\\/]')) + 1);
    return name(a) == name(b);
  }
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
