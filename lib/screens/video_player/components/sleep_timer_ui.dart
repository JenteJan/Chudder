import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/providers/sleep_timer_provider.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/video_player/components/player_option_glyphs.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

/// "12 min left", "When this one ends" or "Off": what the sleep timer is set to.
String sleepTimerLabel(BuildContext context, SleepTimerState? timer) {
  final localized = context.localized;
  if (timer == null) return localized.off;
  if (timer.atEndOfItem) return localized.sleepTimerEndOfItem;
  final left = timer.left ?? Duration.zero;
  // Rounded up: "0 min left" while it still plays reads as a mistake.
  final minutes = (left.inSeconds / 60).ceil();
  return localized.sleepTimerLeft(localized.minutesShort(minutes));
}

/// The sleep timer's choices: off, a length, or the end of what plays.
Future<void> showSleepTimerPicker(BuildContext context, {GlobalKey? anchorKey}) {
  final timer = ProviderScope.containerOf(context, listen: false).read(sleepTimerProvider);
  return showPlayerChoice(
    context,
    title: context.localized.sleepTimer,
    subtitle: sleepTimerLabel(context, timer),
    anchorKey: anchorKey,
    builder: (context) => const SleepTimerChoices(),
  );
}

class SleepTimerChoices extends ConsumerWidget {
  const SleepTimerChoices({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final localized = context.localized;
    final timer = ref.watch(sleepTimerProvider);
    final notifier = ref.read(sleepTimerProvider.notifier);
    final picker = ModalRoute.of(context);

    void choose(void Function() set, String? notice) {
      set();
      if (notice != null) FladderSnack.show(notice, context: context);
      if (picker != null && picker.isCurrent) picker.navigator?.pop();
    }

    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        LookChoiceRow(
          title: localized.off,
          selected: timer == null,
          onTap: () => choose(notifier.cancel, timer == null ? null : localized.sleepTimerCancelled),
        ),
        for (final minutes in sleepTimerMinutes)
          LookChoiceRow(
            title: localized.minutesShort(minutes),
            // A timer already running is none of these any more: it counts down.
            selected: false,
            onTap: () =>
                choose(() => notifier.setMinutes(minutes), localized.sleepTimerSet(localized.minutesShort(minutes))),
          ),
        LookChoiceRow(
          title: localized.sleepTimerEndOfItem,
          selected: timer?.atEndOfItem == true,
          onTap: () => choose(notifier.setEndOfItem, localized.sleepTimerSetEndOfItem),
        ),
      ],
    );
  }
}

/// The sleep timer's row in a menu, with what it is set to; the time left
/// kept current while the menu is open.
class SleepTimerRow extends ConsumerStatefulWidget {
  const SleepTimerRow({required this.onTap, super.key});

  final VoidCallback onTap;

  @override
  ConsumerState<SleepTimerRow> createState() => _SleepTimerRowState();
}

class _SleepTimerRowState extends ConsumerState<SleepTimerRow> {
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final timer = ref.watch(sleepTimerProvider);
    final counting = timer?.endsAt != null;
    if (counting && _tick == null) {
      _tick = Timer.periodic(const Duration(seconds: 15), (_) => setState(() {}));
    } else if (!counting) {
      _tick?.cancel();
      _tick = null;
    }
    return LookActionRow(
      leading: const PlayerOptionGlyph(PlayerOptionIcon.sleep),
      title: context.localized.sleepTimer,
      value: sleepTimerLabel(context, timer),
      onTap: widget.onTap,
    );
  }
}

/// "Are you still watching?", counting down; true to go on, false or nothing
/// to stop.
Future<bool?> showStillWatchingDialog(BuildContext context) =>
    showTvDialog<bool>(context: context, barrierDismissible: false, builder: (context) => const StillWatchingDialog());

class StillWatchingDialog extends StatefulWidget {
  const StillWatchingDialog({this.answerTime = stillWatchingAnswerTime, super.key});

  final Duration answerTime;

  @override
  State<StillWatchingDialog> createState() => _StillWatchingDialogState();
}

class _StillWatchingDialogState extends State<StillWatchingDialog> {
  late int _left = widget.answerTime.inSeconds;
  late final Timer _countdown = Timer.periodic(const Duration(seconds: 1), (_) {
    if (!mounted) return;
    if (_left <= 1) {
      _answer(false);
    } else {
      setState(() => _left--);
    }
  });

  bool _answered = false;

  @override
  void initState() {
    super.initState();
    _countdown;
  }

  @override
  void dispose() {
    _countdown.cancel();
    super.dispose();
  }

  void _answer(bool stillThere) {
    if (_answered) return;
    _answered = true;
    _countdown.cancel();
    Navigator.of(context).pop(stillThere);
  }

  @override
  Widget build(BuildContext context) {
    final localized = context.localized;
    return LookAlertDialog(
      icon: const Icon(IconsaxPlusLinear.moon),
      title: Text(localized.stillWatchingTitle),
      content: Text(localized.stillWatchingDesc(_left)),
      actions: [
        LookDialogAction.cancel(label: localized.stop, onTap: () => _answer(false)),
        LookDialogAction(label: localized.stillWatchingContinue, autofocus: true, onTap: () => _answer(true)),
      ],
    );
  }
}
