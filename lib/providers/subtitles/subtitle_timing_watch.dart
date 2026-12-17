import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:chudder/models/subtitles/subtitle_timing_fit.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_finder_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_check.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_memory.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';

final _log = Logger('SubtitleTimingWatch');

/// What the player's timing notice says (see [SubtitleTimingWatch]).
enum SubtitleTimingNoticeKind {
  /// The file is off; this account can fix it on the server.
  offCanFix,

  /// The file is off; this account cannot fix it, only correct it while
  /// playing.
  offCannotFix,

  /// The file plays corrected, but this account could fix it for everyone.
  correctedCanFix,
}

/// The timing notice up in the player now.
class SubtitleTimingNotice {
  const SubtitleTimingNotice({required this.kind, required this.file, required this.verdict});

  final SubtitleTimingNoticeKind kind;
  final SubtitleFileRef file;
  final SubtitleTimingVerdict verdict;
}

/// Checks the timing of the subtitle file playing, in the background, and
/// says so in the player when it is confidently off.
///
/// Once per file: the check runs when an external text file has played
/// [settle] without a pause, a seek or a stall - never while the film
/// starts - and what it finds is remembered for the account (see
/// [SubtitleTimingMemories]), so it is not run again on this device or any
/// other. It compares with a text track inside the video, which is cheap;
/// a Blu-ray picture track (tens of megabytes, after half a minute of the
/// server's work) only with the server on the home network
/// ([serverOnLocalNetworkProvider]) - never on mobile data or a café's wifi.
/// Another item or file, or the player closing, stops it.
///
/// The notice comes once per file and account; for a file that only plays
/// corrected, to someone who can fix it, once per session.
final subtitleTimingWatchProvider = NotifierProvider.autoDispose<SubtitleTimingWatch, SubtitleTimingNotice?>(
  SubtitleTimingWatch.new,
);

class SubtitleTimingWatch extends Notifier<SubtitleTimingNotice?> {
  /// How long a file plays undisturbed before it is checked.
  static const settle = Duration(seconds: 20);

  /// How long the notice stays up unanswered.
  static const showFor = Duration(seconds: 15);

  /// A position further than this from where playing on would have put it
  /// is a seek.
  static const _jump = Duration(seconds: 3);

  /// Files whose "fix it for everyone" reminder came up this session.
  static final Set<String> _remindedThisSession = {};

  /// Forgets the session's reminders, as a restart would.
  static void resetSession() => _remindedThisSession.clear();

  /// The file playing, and whether it was looked at already.
  String? _fileKey;
  bool _done = false;
  bool _running = false;

  /// Since when the film has played undisturbed; null while it does not.
  DateTime? _steadySince;
  Duration? _lastPosition;
  DateTime? _lastAt;
  Timer? _hide;

  /// The notice found while the timing bar was up, where it would go, and
  /// the version of the file it is about.
  ({SubtitleTimingNotice notice, String fingerprint})? _waiting;

  @override
  SubtitleTimingNotice? build() {
    ref.listen(
      playBackModel.select(
        (p) => p == null
            ? null
            : '${p.item.id}|${p.mediaStreams?.currentSubStream?.index}|${p.mediaStreams?.currentSubStream?.path}',
      ),
      (_, _) => _restart(),
    );
    ref.listen(mediaPlaybackProvider.select((p) => (p.position, p.playing, p.buffering)), (_, next) {
      _onPlayback(next.$1, playing: next.$2, buffering: next.$3);
    });
    // A notice held back while the timing bar was up comes once it is down.
    ref.listen(subtitleTimingProvider.select((t) => t.open), (_, open) {
      final waiting = _waiting;
      if (!open && waiting != null) _show(waiting.notice, waiting.fingerprint);
    });
    ref.onDispose(() {
      _hide?.cancel();
      _stopCheck();
    });
    return null;
  }

  void _restart() {
    _stopCheck();
    _fileKey = null;
    _done = false;
    _steadySince = null;
    _lastPosition = null;
    _waiting = null;
    _hide?.cancel();
    state = null;
  }

  void _stopCheck() {
    final key = _fileKey;
    if (key != null && _running) {
      ref.read(subtitleTimingChecksProvider.notifier).cancel(key, background: true);
    }
    _running = false;
  }

  void _onPlayback(Duration position, {required bool playing, required bool buffering}) {
    final now = clock.now();
    final last = _lastPosition, lastAt = _lastAt;
    _lastPosition = position;
    _lastAt = now;
    final expected = last == null || lastAt == null ? null : last + now.difference(lastAt);
    final jumped = expected != null && (position - expected).abs() > _jump;
    if (!playing || buffering || jumped) {
      _steadySince = null;
      return;
    }
    final since = _steadySince ??= now;
    if (_done || _running || now.difference(since) < settle) return;
    unawaited(_check());
  }

  Future<void> _check() async {
    final file = ref.read(subtitleTimingProvider.notifier).currentFile;
    if (file == null || ref.read(videoPlayerProvider).isCasting) {
      _done = true;
      return;
    }
    _fileKey = file.fixKey;
    _running = true;
    final checks = ref.read(subtitleTimingChecksProvider.notifier);
    try {
      await checks.start(file, background: true);
    } catch (error) {
      _log.fine('Checking ${file.fileName} in the background failed: $error');
    }
    if (!ref.mounted || _fileKey != file.fixKey || !_running) return;
    _running = false;
    _done = true;
    final check = ref.read(subtitleTimingChecksProvider)[file.fixKey];
    final verdict = check?.verdict;
    final fingerprint = check?.fingerprint;
    if (verdict == null || !verdict.off || fingerprint == null) return;
    final memory = ref.read(subtitleTimingMemoryProvider.notifier);
    final entry = memory.entryForVersion(file.fixKey, fingerprint);
    final canFix = canFixSubtitlesOnServer(ref.read(userProvider), external: true, text: true);
    final SubtitleTimingNoticeKind kind;
    if (entry?.corrected ?? false) {
      // Played right already; who could fix it for everyone hears so once
      // a session.
      if (!canFix || _remindedThisSession.contains(file.fixKey)) return;
      kind = SubtitleTimingNoticeKind.correctedCanFix;
    } else {
      if (entry?.noticed ?? false) return;
      kind = canFix ? SubtitleTimingNoticeKind.offCanFix : SubtitleTimingNoticeKind.offCannotFix;
    }
    _show(SubtitleTimingNotice(kind: kind, file: file, verdict: verdict), fingerprint);
  }

  /// Puts [notice] up - and only then counts it as told: while the timing
  /// bar is up, where the notice goes, it waits for the bar to close.
  void _show(SubtitleTimingNotice notice, String fingerprint) {
    if (ref.read(subtitleTimingProvider).open) {
      _waiting = (notice: notice, fingerprint: fingerprint);
      return;
    }
    _waiting = null;
    final file = notice.file;
    if (notice.kind == SubtitleTimingNoticeKind.correctedCanFix) {
      _remindedThisSession.add(file.fixKey);
    } else {
      ref.read(subtitleTimingMemoryProvider.notifier).markNoticed(file.fixKey, fingerprint);
    }
    _log.info('${file.fileName} is off (${notice.verdict}): telling the viewer');
    state = notice;
    _hide?.cancel();
    _hide = Timer(showFor, dismiss);
  }

  /// Takes the notice down: answered, dismissed, or its time up.
  void dismiss() {
    _hide?.cancel();
    if (ref.mounted) state = null;
  }
}
