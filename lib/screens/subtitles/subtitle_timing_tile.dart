import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/subtitles/subtitle_timing_fit.dart';
import 'package:chudder/providers/cultures_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_check.dart';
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
ItemAction subtitleTimingCheckAction(
  SubtitleFileRef file, {
  required void Function(SubtitleTrackAction action) onSelected,
}) => ItemActionLive(
  builder: (context, draw) => _TimingCheckEntry(file: file, draw: draw, onSelected: onSelected),
);

class _TimingCheckEntry extends ConsumerStatefulWidget {
  const _TimingCheckEntry({required this.file, required this.draw, required this.onSelected});

  final SubtitleFileRef file;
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
    }) => ItemActionButton(
      icon: icon,
      label: ConstrainedBox(
        // Two lines of words and a label, whatever it says: the rows
        // under it stay where they are as it changes.
        constraints: const BoxConstraints(minHeight: 54),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label),
            Opacity(
              opacity: 0.7,
              child: Text(
                hint,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
      action: action == null ? null : () => widget.onSelected(action),
    );

    final verdict = check?.verdict;
    final reference = language(check?.reference);
    final refused = check?.syncRefused ?? false;
    final ItemActionButton? shown = switch (check?.phase) {
      null || SubtitleTimingCheckPhase.reading || SubtitleTimingCheckPhase.comparing => entry(
        icon: const LookSpinner(size: 20),
        label: localized.subtitleTimingChecking,
        hint: check?.phase == SubtitleTimingCheckPhase.comparing
            ? localized.subtitleTimingCheckComparing(reference)
            : check?.progress != null
            ? localized.subtitleTimingCheckReadingProgress(reference, (check!.progress! * 100).floor())
            : localized.subtitleTimingCheckReading(reference),
      ),
      _ when verdict != null && verdict.off => entry(
        icon: const Icon(IconsaxPlusLinear.video_time),
        label: !verdict.best!.rate.same
            ? verdict.best!.offset.abs() >= SubtitleTimingThresholds.shiftWorthFixing
                  ? localized.subtitleTimingFixSpeedAndShift
                  : localized.subtitleTimingFixSpeed
            : localized.subtitleTimingFixShift,
        hint: subtitleTimingVerdictLine(localized, verdict)!,
        action: SubtitleTrackAction.fixTiming,
      ),
      _ when refused => entry(
        icon: const Icon(IconsaxPlusLinear.sound),
        label: localized.subtitleTimingSyncWide,
        hint: localized.subtitleTimingSyncWideHint,
        action: SubtitleTrackAction.syncWide,
      ),
      SubtitleTimingCheckPhase.noReference => null,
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
/// video that can be fixed, with a track inside the video to compare it
/// with - or one Bazarr refused to sync, for the wide sync.
bool offersSubtitleTimingCheck(WidgetRef ref, {required SubtitleFileRef file, required List<dto.MediaStream> streams}) {
  if (!file.isExternal || file.isLocalFile || file.format == null) return false;
  final refused = ref.watch(subtitleTimingChecksProvider.select((all) => all[file.fixKey]?.syncRefused ?? false));
  return refused || pickTimingReference(streams, language: file.language) != null;
}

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
