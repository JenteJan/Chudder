import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/subtitles/subtitle_time_map.dart';
import 'package:chudder/models/subtitles/subtitle_timing_fit.dart';
import 'package:chudder/models/subtitles/subtitle_timing_memory.dart';
import 'package:chudder/providers/cultures_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_check.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_memory.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_provider.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/subtitles/subtitle_track_actions.dart';
import 'package:chudder/screens/video_player/components/subtitle_fixes.dart';
import 'package:chudder/util/language_names.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/subtitle_track_selection.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';

/// How far off a file is, in words: "2.5 s", "72 s", "3 min 5 s".
String subtitleTimingOffsetText(AppLocalizations localized, double seconds) {
  final size = seconds.abs();
  if (size >= 120) {
    final whole = size.round();
    return localized.subtitleTimingMinutes('${whole ~/ 60}', '${whole % 60}');
  }
  return localized.subtitleTimingSeconds(size < 10 ? size.toStringAsFixed(1) : '${size.round()}');
}

/// A frame rate as people write it: 25, 23.976.
String subtitleFrameRateText(double rate) => rate == rate.roundToDouble() ? rate.toStringAsFixed(0) : '$rate';

/// What the timing check found wrong with a file, in one line: "Made for a
/// 25 fps version and 72 s off", "Every line 2.5 s late". Null for a file
/// that fits, or when the check could not tell.
String? subtitleTimingVerdictLine(AppLocalizations localized, SubtitleTimingVerdict verdict) {
  final best = verdict.best;
  if (!verdict.off || best == null) return null;
  final offset = subtitleTimingOffsetText(localized, best.offset);
  if (!best.rate.same) {
    final rate = subtitleFrameRateText(best.rate.from);
    return best.offset.abs() >= SubtitleTimingThresholds.shiftWorthFixing
        ? localized.subtitleTimingMadeForRateOff(rate, offset)
        : localized.subtitleTimingMadeForRate(rate);
  }
  // video = file + offset: a negative offset is a file whose lines come late.
  return best.offset < 0 ? localized.subtitleTimingLate(offset) : localized.subtitleTimingEarly(offset);
}

/// The timing check's entry in a subtitle file's menu (see
/// [subtitleTrackActions]). The check starts when the menu opens and stops
/// when it closes before it is done; what it found is kept, so the menu
/// opened again shows it at once. While it runs the entry says so, dimmed and
/// passed over by a remote; then, in the same place and at the same height,
/// the fix it recommends - or, calmer than a row that vanishes and moves
/// the others, a dimmed line that the timing matches.
///
/// Where the account can fix files on the server ([canFix]) the fix is
/// offered; where it cannot, "Correct while playing" is - and once a file
/// plays corrected, a dimmed line says so (the undo is
/// [subtitleTimingCorrectionAction], below it).
ItemAction subtitleTimingCheckAction(
  SubtitleFileRef file, {
  required bool canFix,
  required void Function(SubtitleTrackAction action) onSelected,
}) => ItemActionLive(
  builder: (context, draw) => _TimingCheckEntry(file: file, canFix: canFix, draw: draw, onSelected: onSelected),
);

/// The play-time correction's entry, under the timing check's: "Undo
/// correction" for a file that plays corrected; "Correct while playing" -
/// the choice that changes nothing on the server - for one that is off,
/// where the check's own entry offers the fix ([canFix]); else nothing.
ItemAction subtitleTimingCorrectionAction(
  SubtitleFileRef file, {
  required bool canFix,
  required void Function(SubtitleTrackAction action) onSelected,
}) => ItemActionLive(
  builder: (context, draw) => Consumer(
    builder: (context, ref, _) {
      final localized = context.localized;
      final corrected = ref.watch(subtitleFileCorrectedProvider(file.fixKey));
      final verdict = ref.watch(subtitleTimingChecksProvider.select((all) => all[file.fixKey]?.verdict));
      if (corrected) {
        return draw(
          _twoLineEntry(
            context,
            icon: const Icon(IconsaxPlusLinear.rotate_left),
            label: localized.subtitleCorrectionUndo,
            hint: localized.subtitleCorrectionUndoHint,
            onTap: () => onSelected(SubtitleTrackAction.undoCorrection),
          ),
        );
      }
      if (!canFix || verdict == null || !verdict.off) return draw(null);
      return draw(
        _twoLineEntry(
          context,
          icon: const Icon(IconsaxPlusLinear.timer_1),
          label: localized.subtitleCorrectWhilePlaying,
          hint: localized.subtitleCorrectWhilePlayingHint,
          onTap: () => onSelected(SubtitleTrackAction.correctWhilePlaying),
        ),
      );
    },
  ),
);

/// A menu entry of a label and a dimmed line under it, two lines tall
/// whatever it says: the rows under it stay where they are as it changes.
ItemActionButton _twoLineEntry(
  BuildContext context, {
  required Widget icon,
  required String label,
  required String hint,
  VoidCallback? onTap,
}) => ItemActionButton(
  icon: icon,
  label: ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 54),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label),
        Opacity(
          opacity: 0.7,
          child: Text(hint, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
        ),
      ],
    ),
  ),
  action: onTap,
);

class _TimingCheckEntry extends ConsumerStatefulWidget {
  const _TimingCheckEntry({required this.file, required this.canFix, required this.draw, required this.onSelected});

  final SubtitleFileRef file;
  final bool canFix;
  final Widget Function(ItemActionButton? action) draw;
  final void Function(SubtitleTrackAction action) onSelected;

  @override
  ConsumerState<_TimingCheckEntry> createState() => _TimingCheckEntryState();
}

class _TimingCheckEntryState extends ConsumerState<_TimingCheckEntry> {
  late final SubtitleTimingChecks _checks = ref.read(subtitleTimingChecksProvider.notifier);

  @override
  void initState() {
    super.initState();
    // Not while the menu builds: the check's state changes as it starts.
    scheduleMicrotask(() {
      if (mounted) unawaited(_checks.start(widget.file));
    });
  }

  @override
  void dispose() {
    // The menu closed: a check not done yet stops; a done one is kept.
    final checks = _checks;
    final key = widget.file.fixKey;
    scheduleMicrotask(() => checks.cancel(key));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final localized = context.localized;
    final check = ref.watch(subtitleTimingChecksProvider.select((all) => all[widget.file.fixKey]));
    final cultures = ref.watch(culturesProvider);
    String language(dto.MediaStream? stream) {
      final code = stream?.language ?? '';
      final name = code.isEmpty ? '' : languageName(normalizeLanguage(code), cultures);
      return name.isEmpty ? (stream?.displayTitle ?? '') : name;
    }

    ItemActionButton entry({
      required Widget icon,
      required String label,
      required String hint,
      SubtitleTrackAction? action,
    }) => _twoLineEntry(
      context,
      icon: icon,
      label: label,
      hint: hint,
      onTap: action == null ? null : () => widget.onSelected(action),
    );

    final corrected = ref.watch(subtitleFileCorrectedProvider(widget.file.fixKey));
    final verdict = check?.verdict;
    final reference = language(check?.reference);
    final refused = check?.syncRefused ?? false;
    final ItemActionButton shown = switch (check?.phase) {
      null || SubtitleTimingCheckPhase.reading || SubtitleTimingCheckPhase.comparing => entry(
        icon: const LookSpinner(size: 20),
        label: localized.subtitleTimingChecking,
        hint: check?.phase == SubtitleTimingCheckPhase.comparing
            ? localized.subtitleTimingCheckComparing(reference)
            : check?.progress != null
            ? localized.subtitleTimingCheckReadingProgress(reference, (check!.progress! * 100).floor())
            : localized.subtitleTimingCheckReading(reference),
      ),
      _ when verdict != null && verdict.off && widget.canFix => entry(
        icon: const Icon(IconsaxPlusLinear.video_time),
        label: !verdict.best!.rate.same
            ? verdict.best!.offset.abs() >= SubtitleTimingThresholds.shiftWorthFixing
                  ? localized.subtitleTimingFixSpeedAndShift
                  : localized.subtitleTimingFixSpeed
            : localized.subtitleTimingFixShift,
        hint: subtitleTimingVerdictLine(localized, verdict)!,
        action: SubtitleTrackAction.fixTiming,
      ),
      // Nobody here can fix the file: it is played right instead.
      _ when verdict != null && verdict.off && corrected => entry(
        icon: const Icon(IconsaxPlusLinear.tick_circle),
        label: localized.subtitleCorrectedWhilePlaying,
        hint: subtitleTimingVerdictLine(localized, verdict)!,
      ),
      _ when verdict != null && verdict.off => entry(
        icon: const Icon(IconsaxPlusLinear.timer_1),
        label: localized.subtitleCorrectWhilePlaying,
        hint: subtitleTimingVerdictLine(localized, verdict)!,
        action: SubtitleTrackAction.correctWhilePlaying,
      ),
      _ when refused => entry(
        icon: const Icon(IconsaxPlusLinear.sound),
        label: localized.subtitleTimingSyncWide,
        hint: localized.subtitleTimingSyncWideHint,
        action: SubtitleTrackAction.syncWide,
      ),
      SubtitleTimingCheckPhase.noReference => entry(
        icon: const Icon(IconsaxPlusLinear.info_circle),
        label: check?.hint != null
            ? localized.subtitleTimingMayBeMadeFor(subtitleFrameRateText(check!.hint!.from))
            : localized.subtitleTimingNoReference,
        hint: check?.hint != null ? localized.subtitleTimingHintOnly : localized.subtitleTimingNoReferenceHint,
      ),
      SubtitleTimingCheckPhase.picturesHeld => entry(
        icon: const Icon(IconsaxPlusLinear.info_circle),
        label: localized.subtitleTimingPicturesHeld,
        hint: localized.subtitleTimingPicturesHeldHint,
      ),
      SubtitleTimingCheckPhase.failed => entry(
        icon: const Icon(IconsaxPlusLinear.info_circle),
        label: localized.subtitleTimingCheckFailed,
        hint: localized.subtitleTimingCheckFailedHint,
      ),
      _ when verdict?.state == SubtitleTimingState.fits => entry(
        icon: const Icon(IconsaxPlusLinear.tick_circle),
        label: localized.subtitleTimingLooksRight,
        hint: localized.subtitleTimingCheckedAgainst(reference),
      ),
      _ => entry(
        icon: const Icon(IconsaxPlusLinear.info_circle),
        label: localized.subtitleTimingUnsure,
        hint: localized.subtitleTimingUnsureHint(reference),
      ),
    };
    return widget.draw(shown);
  }
}

/// Whether a file's menu has the timing check: a text file next to the
/// video on the server - checked against a track inside the video, or by
/// its length when there is none. Anyone can have it checked; what is
/// offered for a file that is off depends on whether they can fix it.
bool offersSubtitleTimingCheck({required SubtitleFileRef file}) =>
    file.isExternal && !file.isLocalFile && file.format != null;

/// The fix the timing check recommends for [file], made in the background
/// ([runSubtitleFix]); then the file checked again and what that found said.
Future<void> runSubtitleTimingFix(
  ProviderContainer container,
  AppLocalizations localized, {
  required SubtitleFileRef file,
  String? parentId,
}) async {
  final checks = container.read(subtitleTimingChecksProvider.notifier);
  final verdict = container.read(subtitleTimingChecksProvider)[file.fixKey]?.verdict;
  final fix = verdict == null ? null : speedAndShiftFixOf(verdict);
  if (fix == null) return;
  final outcome = await runSubtitleFix(container, localized, file: file, fix: fix, parentId: parentId);
  if (outcome != SubtitleFixOutcome.fixed) return;
  final after = (await checks.recheck(file))?.verdict;
  if (after == null) return;
  final still = subtitleTimingVerdictLine(localized, after);
  if (after.state == SubtitleTimingState.fits) {
    FladderSnack.show(localized.subtitleTimingNowFits);
  } else if (still != null) {
    FladderSnack.show(localized.subtitleTimingStillOff(still), duration: const Duration(seconds: 8));
  }
}

/// Plays [file] with the speed and offset its timing check measured, or as
/// the file says again ([corrected] false): remembered for the account -
/// on its other devices too, and next time the file is put on - and
/// nothing changed on the server. The file playing now is retimed at once.
/// [verdict] is what was found, where the caller has it (the notice);
/// else the check's.
Future<void> setSubtitleCorrection(
  ProviderContainer container,
  AppLocalizations localized, {
  required SubtitleFileRef file,
  required bool corrected,
  SubtitleTimingVerdict? verdict,
}) async {
  final memory = container.read(subtitleTimingMemoryProvider.notifier);
  final timing = container.read(subtitleTimingProvider.notifier);
  final playing = timing.currentFile?.fixKey == file.fixKey;
  if (!corrected) {
    final entry = memory.entryFor(file.fixKey);
    if (entry != null) memory.setCorrected(file.fixKey, entry.fingerprint, corrected: false);
    if (playing) await timing.correct(SubtitleTimeMap.identity);
    FladderSnack.show(localized.subtitleCorrectionUndone);
    return;
  }
  final check = container.read(subtitleTimingChecksProvider)[file.fixKey];
  final fingerprint = check?.fingerprint ?? await memory.fingerprintOf(file);
  final found =
      verdict ??
      check?.verdict ??
      (fingerprint == null ? null : memory.entryForVersion(file.fixKey, fingerprint)?.verdict?.asVerdict);
  if (found == null || !found.off || found.best == null || fingerprint == null) return;
  final note = SubtitleTimingNote.of(found);
  memory.setCorrected(file.fixKey, fingerprint, corrected: true, verdict: note);
  if (playing) await timing.correct(note.map);
  FladderSnack.show(localized.subtitleCorrectionOn);
}

/// What a subtitle row says of a file played corrected: that it is, and -
/// to whoever can fix the file for everyone - that it still wants fixing.
/// Null for a file that is not.
String? subtitleCorrectionTag(BuildContext context, WidgetRef ref, SubtitleFileRef file, {required bool canFix}) {
  if (!ref.watch(subtitleFileCorrectedProvider(file.fixKey))) return null;
  return canFix ? context.localized.subtitleCorrectedFixTag : context.localized.subtitleCorrectedTag;
}
