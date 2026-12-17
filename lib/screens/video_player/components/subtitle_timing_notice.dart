import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/providers/subtitles/subtitle_timing_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_watch.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/subtitles/subtitle_timing_tile.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/input_handler.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';

/// The player's word that the subtitles playing are out of sync (see
/// [SubtitleTimingWatch]): what was found, and what can be done - fixing
/// the file for everyone, where this account can, and correcting it while
/// playing. Small, above the middle of the picture: clear of the subtitles
/// at the bottom and the controls' top row. It goes by itself after
/// [SubtitleTimingWatch.showFor].
///
/// Pointers simply tap it; nothing else is held up. A remote is brought to
/// its harmless answer while it is up - the way the skip-intro button holds
/// it - and Back sends it away.
class SubtitleTimingNoticeLayer extends ConsumerWidget {
  const SubtitleTimingNoticeLayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notice = ref.watch(subtitleTimingWatchProvider);
    // Not over the timing bar, which sits in the same place.
    final barOpen = ref.watch(subtitleTimingProvider.select((t) => t.open));
    final shown = notice != null && !barOpen;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      child: shown
          ? Align(
              key: ValueKey(notice.file.fixKey),
              alignment: const Alignment(0, -0.62),
              child: SubtitleTimingNoticeCard(notice: notice),
            )
          : const SizedBox.shrink(key: ValueKey('none')),
    );
  }
}

class SubtitleTimingNoticeCard extends ConsumerWidget {
  const SubtitleTimingNoticeCard({required this.notice, super.key});

  final SubtitleTimingNotice notice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final localized = context.localized;
    final watch = ref.read(subtitleTimingWatchProvider.notifier);
    final container = ProviderScope.containerOf(context, listen: false);
    final remote = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    final line = subtitleTimingVerdictLine(localized, notice.verdict) ?? '';

    void fix() {
      watch.dismiss();
      runSubtitleTimingFix(
        container,
        localized,
        file: notice.file,
        parentId: container.read(playBackModel)?.item.parentId,
      );
    }

    void correct() {
      watch.dismiss();
      setSubtitleCorrection(container, localized, file: notice.file, corrected: true, verdict: notice.verdict);
    }

    // The answer that does no harm first, and the one a remote lands on:
    // a stray OK must not rewrite the file on the server. Where fixing is
    // all there is, the remote lands on the close.
    final (title, answers) = switch (notice.kind) {
      SubtitleTimingNoticeKind.offCanFix => (
        localized.subtitleTimingNoticeTitle,
        [
          (label: localized.subtitleCorrectWhilePlaying, onTap: correct, safe: true),
          (label: localized.subtitleTimingNoticeFix, onTap: fix, safe: false),
        ],
      ),
      SubtitleTimingNoticeKind.offCannotFix => (
        localized.subtitleTimingNoticeTitle,
        [(label: localized.subtitleCorrectWhilePlaying, onTap: correct, safe: true)],
      ),
      SubtitleTimingNoticeKind.correctedCanFix => (
        localized.subtitleTimingNoticeCorrectedTitle,
        [(label: localized.subtitleTimingNoticeFix, onTap: fix, safe: false)],
      ),
    };
    final held = answers.indexWhere((answer) => answer.safe);

    return KeyGuard(
      active: remote,
      child: Focus(
        skipTraversal: true,
        canRequestFocus: false,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
            watch.dismiss();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: FocusTraversalGroup(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Material(
                color: scheme.surfaceContainerHigh.withValues(alpha: 0.96),
                elevation: 8,
                shadowColor: Colors.black54,
                borderRadius: BorderRadius.circular(24),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 10,
                    children: [
                      Row(
                        spacing: 10,
                        children: [
                          Icon(IconsaxPlusLinear.video_time, size: 20, color: scheme.primary),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(title, style: theme.textTheme.titleSmall),
                                if (line.isNotEmpty)
                                  Text(
                                    line,
                                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                                  ),
                              ],
                            ),
                          ),
                          LookCloseButton(
                            key: const ValueKey('subtitle-timing-notice-close'),
                            autofocus: remote && held < 0,
                            onTap: watch.dismiss,
                          ),
                        ],
                      ),
                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final (index, answer) in answers.indexed)
                            LookButton(
                              key: ValueKey('subtitle-timing-notice-$index'),
                              role: index == 0 ? LookRole.primary : LookRole.secondary,
                              autofocus: remote && index == held,
                              onTap: answer.onTap,
                              child: Text(answer.label),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
