import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/widgets/shared/anchored_surface.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/models/playback/offline_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/subtitles/subtitle_line_match.dart';
import 'package:chudder/models/subtitles/subtitle_text_tools.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/subtitles/bazarr_client.dart';
import 'package:chudder/providers/subtitles/local_subtitles_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_finder_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_check.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_memory.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/screens/subtitles/subtitle_track_actions.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/video_player_options_sheet.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/duration_extensions.dart';
import 'package:chudder/util/input_handler.dart';
import 'package:chudder/util/player_shortcuts.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/subtitle_names.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
/// Whether the fix menu is worth showing for [sub] at all - cheap checks
/// only; what is really possible is worked out when a fix is picked.
bool mightFixSubtitle(WidgetRef ref, SubStreamModel sub) {
  if (sub.index == -1) return false;
  final user = ref.read(userProvider);
  final bazarr = user?.bazarrCredentials?.isConfigured ?? false;
  final text = subtitleTextFormatOf(sub.codec) != null;
  // A text subtitle is always the app's to fix: for everyone where this
  // account may change the server's files, as a copy on this device where
  // not.
  return text || (bazarr && sub.isExternal);
}

/// Whether [sub]'s file can be fixed on the server for everyone (see
/// [canFixSubtitlesOnServer]); where not, the timing check offers to
/// correct it while playing.
bool canFixSubtitleFileOnServer(WidgetRef ref, SubStreamModel sub) =>
    sub.index != -1 &&
    canFixSubtitlesOnServer(
      ref.read(userProvider),
      external: sub.isExternal,
      text: subtitleTextFormatOf(sub.codec) != null,
    );

/// What Bazarr lists for [sub]'s file, once a connected Bazarr has answered
/// about the playing item and knows it - the Bazarr fixes are offered only
/// then. Nothing is asked when no Bazarr is connected.
BazarrSubtitleFile? watchBazarrFile(WidgetRef ref, PlaybackModel? playback, SubStreamModel sub) {
  if (playback == null || playback is OfflinePlaybackModel) return null;
  if (sub.index == -1 || !sub.isExternal || sub.isLocalFile || sub.fileName.isEmpty) return null;
  if (ref.watch(bazarrClientProvider) == null) return null;
  final key = (itemId: playback.item.id, mediaSourceId: playback.mediaStreams?.currentVersionStream?.id);
  return ref.watch(subtitleItemProvider(key)).value?.bazarr?.fileNamed(sub.fileName);
}

/// How a fix picked somewhere in the app ended.
enum SubtitleFixOutcome {
  /// Made, and the result is listed: selectable, and on where the old one was.
  fixed,

  /// Bazarr was done and there was nothing to change.
  unchanged,

  /// Made into a new file the server does not list yet.
  notListed,
  failed,

  /// A fix for the same file was still under way; this one was not started.
  alreadyRunning,
}

/// Makes [fix] to [file] in the background. The menu it was picked from is
/// closed already: a small notice at the top says it is under way and how it
/// ended, and the file's row says "fixing" meanwhile
/// ([subtitleFixesRunningProvider]), with nothing held - Bazarr listening to
/// a film's audio takes minutes.
///
/// It runs on the app's [container], not on a widget's ref, so it outlives
/// the menu, the subtitle manager and the player. When [file]'s video still
/// plays at the end, the player's list is read again with the result in it,
/// switched on in place of the old one if that was the track on; otherwise
/// the next playback reads it from the server. Either way the copies the
/// player read before are forgotten, and pages showing the item reload.
///
/// With [bakesPlayerTiming] the fix is the timing the player plays the file
/// with ([keptSubtitleTimingFix]): once in the file, the player plays it as
/// the file says.
Future<SubtitleFixOutcome> runSubtitleFix(
  ProviderContainer container,
  AppLocalizations localized, {
  required SubtitleFileRef file,
  required SubtitleFix fix,
  String? parentId,
  bool bakesPlayerTiming = false,
}) async {
  final running = container.read(subtitleFixesRunningProvider.notifier);
  final key = file.fixKey;
  if (!running.start(key)) {
    FladderSnack.show(localized.subtitleFixAlreadyRunning);
    return SubtitleFixOutcome.alreadyRunning;
  }
  final service = container.read(subtitleFixServiceProvider);

  String label(SubtitleFixPhase phase) => switch (phase) {
        SubtitleFixPhase.syncing => localized.subtitleFixSyncing,
        SubtitleFixPhase.translating => localized.subtitleFixTranslating,
        SubtitleFixPhase.adding => localized.subtitleFinderPhaseAdding,
        SubtitleFixPhase.working => localized.subtitleFixWorking,
      };
  final notice = FladderSnack.progress(label(SubtitleFixPhase.working));
  // The timing bar holds still while the timing it shows goes into the
  // file; nothing else waits on a fix.
  final bakes = fix is ShiftFix || bakesPlayerTiming;
  final timing = bakes && _playing(container, file) ? container.read(subtitleTimingProvider.notifier) : null;
  // What is happening, and how far along when Bazarr counts it: a
  // translation goes line by line.
  var now = SubtitleFixPhase.working;
  double? done;
  String saying() =>
      done == null ? label(now) : localized.subtitleFixWithProgress(label(now), (done! * 100).floor());
  void phase(SubtitleFixPhase phase) {
    now = phase;
    notice.message = saying();
    timing?.setBusy(label(phase));
  }

  final progress = container.listen(subtitleFixProgressProvider.select((all) => all[key]), (_, value) {
    done = value;
    notice.message = saying();
  });

  try {
    phase(SubtitleFixPhase.working);
    final plan = await service.plan(file);
    if (!plan.supports(fix)) throw SubtitleFixException(localized.subtitleFixUnavailable);
    // Every wait inside has its own limit; this one is the last word, so
    // the notice is never left up.
    final result = await service
        .apply(plan, fix, onPhase: phase)
        .timeout(SubtitleFixLimits.whole(fix), onTimeout: () => throw SubtitleFixException(localized.subtitleFixTimedOut));

    if (result.unchanged) {
      notice.done(result.inSync ? localized.subtitleFixAlreadyInSync : localized.subtitleFixNothingChanged);
      return SubtitleFixOutcome.unchanged;
    }
    // The player keeps the files it has read by name and number; the fixed
    // one can have both of the old one's (rewritten in place, or given the
    // old number once that was removed), so it has to be read anew - now,
    // or the next time the video plays.
    if (_playing(container, file) || container.read(videoPlayerProvider.exists)) {
      container.read(videoPlayerProvider).forgetLoadedSubtitles();
    }
    // Speed and offset in the file: the file is right now, and a correction
    // while playing - the one it had, or the one just kept - is not wanted
    // any more.
    if (fix is SpeedAndShiftFix) container.read(subtitleTimingMemoryProvider.notifier).forget(key);
    container.invalidate(subtitleItemProvider((itemId: file.itemId, mediaSourceId: file.mediaSourceId)));
    markSubtitlesChanged(container.read(subtitleChangeProvider.notifier), file.itemId, parentId);
    if (result.notListed) {
      final name = subtitleFileName(result.path);
      notice.done(
        name.isEmpty ? localized.subtitleSavedPending : localized.subtitleFixDonePending(name),
        duration: const Duration(seconds: 10),
      );
      return SubtitleFixOutcome.notListed;
    }
    await _pickUpFix(container, file, result, bakes: bakes);
    notice.done(result.local && !result.inPlace
        ? localized.subtitleFixDoneLocal
        : result.oldKept
            ? localized.subtitleFixDoneOldKept
            : plan.leavesCopy(fix)
                ? localized.subtitleFixDoneCopy
                : localized.subtitleFixDone);
    return SubtitleFixOutcome.fixed;
  } on SubtitleSyncRefused catch (error) {
    // Most often a file made for another release: its menu offers the
    // wide sync from now on, and so does the notice, at once.
    container.read(subtitleTimingChecksProvider.notifier).syncRefused(key);
    final message = localized.subtitleFixFailed(subtitleFixErrorText(localized, error));
    if (error.wide) {
      notice.done(message, duration: const Duration(seconds: 8));
    } else {
      notice.close();
      FladderSnack.show(
        message,
        duration: const Duration(seconds: 12),
        showCloseButton: true,
        actionLabel: localized.subtitleTimingSyncWide,
        onActionPressed: () => runSubtitleFix(
          container,
          localized,
          file: file,
          fix: const SyncToAudioFix(wide: true),
          parentId: parentId,
        ),
      );
    }
    return SubtitleFixOutcome.failed;
  } catch (error) {
    notice.done(localized.subtitleFixFailed(subtitleFixErrorText(localized, error)), duration: const Duration(seconds: 8));
    return SubtitleFixOutcome.failed;
  } finally {
    progress.close();
    timing?.setBusy(null);
    running.end(key);
  }
}

/// Whether [file]'s video is the one playing.
bool _playing(ProviderContainer container, SubtitleFileRef file) =>
    container.read(playBackModel)?.item.id == file.itemId;

/// The fix's [result] into the player, when [file]'s video still plays: its
/// list read again, and the result switched on if [file] is the track on.
Future<void> _pickUpFix(
  ProviderContainer container,
  SubtitleFileRef file,
  SubtitleFixResult result, {
  required bool bakes,
}) async {
  final current = container.read(playBackModel);
  if (current == null || !_playing(container, file)) return;
  bool isFile(SubStreamModel? sub) =>
      sub != null && sub.index != -1 && (file.path != null ? sub.path == file.path : sub.index == file.index);
  final wasOn = isFile(current.mediaStreams?.currentSubStream);
  await container.read(playbackModelHelper).refreshSubtitleStreams(
        current,
        attempts: 3,
        retryDelay: const Duration(milliseconds: 1200),
      );
  final timing = container.read(subtitleTimingProvider.notifier)..fileChanged();
  if (!wasOn) return;
  final name = subtitleFileName(result.path);
  final listed = container.read(playBackModel)?.subStreams ?? const <SubStreamModel>[];
  final target = listed.firstWhereOrNull((s) => name.isNotEmpty && s.fileName == name) ?? listed.firstWhereOrNull(isFile);
  if (target == null) return;
  // Off and on again: the fixed file can be the very track that is on.
  if (container.read(playBackModel)?.mediaStreams?.defaultSubStreamIndex == target.index) {
    await selectSubtitleIn(container, SubStreamModel.no());
  }
  await selectSubtitleIn(container, target);
  // The timing is in the file now - only once the fixed file is on, or the
  // old one plays unmoved in between.
  if (bakes) await timing.baked();
}

/// The fix that puts the timing the player plays [timing]'s file with into
/// the file: the viewer's move alone, or - for a file played corrected - the
/// speed change and offset with the move on top, so the file comes out as
/// it plays now and not only moved.
SubtitleFix keptSubtitleTimingFix(SubtitleTiming timing) {
  if (timing.correction.isIdentity) return ShiftFix(timing.delay);
  final map = timing.map;
  return SpeedAndShiftFix(map.rate, map.offset);
}

/// Puts [fix] into the file behind [sub], the playing video's, in the
/// background ([runSubtitleFix]). Resolves, when it is over, with whether
/// the fixed subtitle is in the player's list.
Future<bool> applySubtitleFixInPlayer(
  ProviderContainer container,
  AppLocalizations localized,
  SubStreamModel sub,
  SubtitleFix fix, {
  bool bakesPlayerTiming = false,
}) async {
  final playback = container.read(playBackModel);
  if (playback == null) return false;
  final outcome = await runSubtitleFix(
    container,
    localized,
    file: subtitleFileRefOf(playback, sub),
    fix: fix,
    parentId: playback.item.parentId,
    bakesPlayerTiming: bakesPlayerTiming,
  );
  return outcome == SubtitleFixOutcome.fixed;
}

/// Whether a fix is under way for [sub] of the playing video, for its row.
bool watchSubtitleFixRunning(WidgetRef ref, PlaybackModel? playback, SubStreamModel sub) {
  if (playback == null || sub.index == -1) return false;
  final key = subtitleFixKey(playback.item.id, path: sub.path, index: sub.index);
  return ref.watch(subtitleFixesRunningProvider.select((running) => running.contains(key)));
}

/// [error] from a fix, in words: the fix's own message, never an exception's
/// dump.
String subtitleFixErrorText(AppLocalizations localized, Object error) => switch (error) {
      SubtitleFixException(:final message) => message,
      TimeoutException() => localized.subtitleFixTimedOut,
      _ => '$error',
    };

/// Asks which frame rate the subtitle was made for and which it should play
/// at. The video's own rate is the default target.
Future<FrameRateFix?> askFrameRate(BuildContext context, {double? videoRate}) {
  const rates = [23.976, 24.0, 25.0, 29.97, 30.0, 50.0, 59.94];
  double nearest(double value) => rates.reduce((a, b) => (a - value).abs() <= (b - value).abs() ? a : b);
  final to = nearest(videoRate ?? 23.976);
  var from = to == 25.0 ? 23.976 : (to < 25 ? 25.0 : 23.976);
  var target = to;

  String label(double rate) => rate == rate.roundToDouble() ? rate.toStringAsFixed(0) : '$rate';

  return showAnchoredDialog<FrameRateFix>(
    context: context,
    width: 440,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => LookAlertDialog(
        icon: const Icon(IconsaxPlusLinear.timer_1),
        title: Text(context.localized.subtitleFixFrameRateTitle),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Text(context.localized.subtitleFixFrameRateBody),
              // Every rate on show, a press each: the app's chips, where a
              // dropdown hid them behind a second step on a remote.
              LookSectionLabel(context.localized.subtitleFixFrameRateFrom, padding: const EdgeInsets.only(top: 4)),
              LookChoiceChips<double>(
                options: {for (final r in rates) r: '${label(r)} fps'},
                selected: from,
                onSelected: (value) => setState(() => from = value),
              ),
              LookSectionLabel(context.localized.subtitleFixFrameRateTo, padding: const EdgeInsets.only(top: 4)),
              LookChoiceChips<double>(
                options: {for (final r in rates) r: '${label(r)} fps'},
                selected: target,
                onSelected: (value) => setState(() => target = value),
              ),
            ],
          ),
        ),
        actions: [
          LookDialogAction.cancel(label: context.localized.cancel, onTap: () => Navigator.of(context).pop()),
          LookDialogAction(
            label: context.localized.subtitleFixApply,
            onTap: from == target ? null : () => Navigator.of(context).pop(FrameRateFix(from, target)),
          ),
        ],
      ),
    ),
  );
}

/// The subtitle timing bar: move the lines earlier or later while watching,
/// then keep the timing that fits. It sits at the top of the picture, clear
/// of the subtitles being lined up, and suits the hand it is used with:
/// large buttons that repeat while held for touch, the bound keys shown on
/// a desktop, focus on a button straight away for a remote.
///
/// Opened to work in - from the menu, the chip, or to match a line - it keeps
/// the keys to itself: space and the arrows press and walk its buttons rather
/// than pausing and seeking the film behind it, back and Escape step out of
/// it, and only the timing keys themselves still reach the timing.
class SubtitleTimingBar extends ConsumerStatefulWidget {
  /// Whether the player's controls are up; while they are, a moved timing is
  /// shown as a small chip even when the bar is closed.
  final bool controlsVisible;

  const SubtitleTimingBar({this.controlsVisible = false, super.key});

  @override
  ConsumerState<SubtitleTimingBar> createState() => _SubtitleTimingBarState();
}

class _SubtitleTimingBarState extends ConsumerState<SubtitleTimingBar> {
  /// Holds the keys while nothing inside the bar is selected - with a mouse,
  /// nothing ever is.
  final _home = FocusNode(debugLabel: 'Subtitle timing', skipTraversal: true);

  @override
  void dispose() {
    _home.dispose();
    super.dispose();
  }

  bool _onTimingKey(VideoHotKeys key) {
    final notifier = ref.read(subtitleTimingProvider.notifier);
    switch (key) {
      case VideoHotKeys.subtitlesEarlier:
        notifier.nudge(-1);
        return true;
      case VideoHotKeys.subtitlesLater:
        notifier.nudge(1);
        return true;
      default:
        return false;
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
      return ref.read(subtitleTimingProvider.notifier).back() ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final controlsVisible = widget.controlsVisible;
    final timing = ref.watch(subtitleTimingProvider);
    final keys = ref.watch(videoPlayerSettingsProvider.select((s) => s.currentShortcuts));
    final timingKeys = {
      for (final key in const [VideoHotKeys.subtitlesEarlier, VideoHotKeys.subtitlesLater])
        key: ?keys[key],
    }.withoutPlainArrows();
    return KeyGuard(
      active: timing.open && (timing.pinned || timing.match != null),
      home: _home,
      child: InputHandler<VideoHotKeys>(
        autoFocus: false,
        focusNode: _home,
        keyMap: timingKeys,
        keyMapResult: _onTimingKey,
        onKeyEvent: _onKey,
        child: FocusTraversalGroup(child: _bar(context, timing, controlsVisible)),
      ),
    );
  }

  Widget _bar(BuildContext context, SubtitleTiming timing, bool controlsVisible) {
    final notifier = ref.read(subtitleTimingProvider.notifier);
    ref.watch(playBackModel.select((p) => p?.mediaStreams?.defaultSubStreamIndex));
    ref.watch(videoPlayerProvider.select((p) => p.isCasting));
    final mode = notifier.mode;

    final chip = !timing.open && timing.moved && controlsVisible;
    // The chip stands in the controls' top row, level with the SyncPlay pill
    // and in the middle of it: that row's own offsets - the title bar, the
    // inset under it, a button's height to centre in. Lower down it lay over
    // the picture for as long as the controls were up.
    final platform = Theme.of(context).platform;
    final titleBar = ref.watch(argumentsStateProvider.select((value) => value.htpcMode))
        ? 0.0
        : platform == TargetPlatform.android || platform == TargetPlatform.iOS
            ? MediaQuery.paddingOf(context).top
            : defaultTitleBarHeight;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      switchInCurve: Curves.easeOutCubic,
      child: timing.open
          ? Align(
              key: const ValueKey('panel'),
              alignment: const Alignment(0, -0.8),
              child: _TimingPanel(timing: timing, mode: mode),
            )
          : chip
              ? Align(
                  key: const ValueKey('chip'),
                  alignment: Alignment.topCenter,
                  child: Padding(
                    padding: EdgeInsets.only(top: titleBar + 6),
                    child: SizedBox(
                      height: 48,
                      child: Center(child: _TimingChip(delay: timing.delay, onTap: notifier.show)),
                    ),
                  ),
                )
              : const SizedBox.shrink(key: ValueKey('none')),
    );
  }
}

String _seconds(Duration delay) {
  final ms = delay.inMilliseconds.abs();
  final digits = ms % 100 == 0 ? 1 : 2;
  return (ms / 1000).toStringAsFixed(digits);
}

class _TimingChip extends StatelessWidget {
  const _TimingChip({required this.delay, required this.onTap});
  final Duration delay;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final later = delay > Duration.zero;
    final classic = ButtonLookData.of(context).look == ButtonLook.classic;
    // The app's chip, on the picture; classic keeps its grey.
    return LookChip(
      overMedia: true,
      onTap: onTap,
      fill: classic ? scheme.surfaceContainerHigh.withValues(alpha: 0.9) : null,
      content: classic ? scheme.onSurface : null,
      icon: Builder(
        builder: (context) =>
            Icon(IconsaxPlusLinear.timer_1, size: 16, color: lookButtonLit(context) ? null : scheme.primary),
      ),
      label: Text(
        later
            ? context.localized.subtitleTimingChipLater(_seconds(delay))
            : context.localized.subtitleTimingChipEarlier(_seconds(delay)),
      ),
    );
  }
}

class _TimingPanel extends ConsumerWidget {
  const _TimingPanel({required this.timing, required this.mode});
  final SubtitleTiming timing;
  final SubtitleTimingMode mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final notifier = ref.read(subtitleTimingProvider.notifier);
    final playback = ref.watch(playBackModel);
    final sub = playback?.mediaStreams?.currentSubStream;
    final input = AdaptiveLayout.inputDeviceOf(context);
    final keys = ref.watch(videoPlayerSettingsProvider.select((s) => s.currentShortcuts));
    final stepMs = ref.watch(videoPlayerSettingsProvider.select((s) => s.subtitleDelayStepMs));
    final canMove = mode == SubtitleTimingMode.player || mode == SubtitleTimingMode.app;
    final busy = timing.busy != null;
    final hasSub = sub != null && sub.index != -1;
    // A fix already under way for the file: no second one on top of it.
    final fixing = hasSub && watchSubtitleFixRunning(ref, playback, sub);
    final canKeep = canMove && hasSub && !fixing && timing.moved && mightFixSubtitle(ref, sub);
    final canSync = hasSub &&
        !fixing &&
        bazarrTrackActions(watchBazarrFile(ref, playback, sub)).contains(SubtitleTrackAction.sync);
    final canMatch = notifier.canMatchLine;
    final match = timing.match;
    final showKeys = input == InputDevice.pointer;

    final readout = switch (timing.delay) {
      Duration.zero => context.localized.subtitleTimingAsFile,
      final d when d > Duration.zero => context.localized.subtitleTimingLaterBy(_seconds(d)),
      final d => context.localized.subtitleTimingEarlierBy(_seconds(d)),
    };

    final message = switch (mode) {
      SubtitleTimingMode.picture => context.localized.subtitleTimingPicture,
      SubtitleTimingMode.casting => context.localized.subtitleTimingCasting,
      SubtitleTimingMode.none => context.localized.subtitleTimingNoTrack,
      _ => null,
    };

    return MouseRegion(
      onEnter: (_) => notifier.hold(),
      onExit: (_) => notifier.release(),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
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
                      Icon(IconsaxPlusLinear.timer_1, size: 20, color: scheme.primary),
                      Expanded(child: Text(context.localized.subtitleTimingTitle, style: theme.textTheme.titleMedium)),
                      // The app's one close: a circled cross in a round
                      // focus mark read as two rings.
                      LookCloseButton(onTap: notifier.close),
                    ],
                  ),
                  if (match?.picked != null)
                    _LineTapView(key: ValueKey(match!.picked!.cue), candidate: match.picked!)
                  else if (match != null)
                    Flexible(child: _LineMatchView(key: ValueKey(match.heardAt), match: match, delay: timing.delay))
                  else if (message != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 8, bottom: 4),
                      child: Text(message, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                    )
                  else ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _StepButton(
                          icon: Icons.remove_rounded,
                          tooltip: context.localized.subtitleTimingEarlier,
                          keyHint: showKeys ? keys[VideoHotKeys.subtitlesEarlier]?.label : null,
                          enabled: !busy,
                          onStep: () => notifier.nudge(-1),
                        ),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _DelayReadout(
                                readout: readout,
                                delay: timing.delay,
                                enabled: !busy,
                                onSet: notifier.set,
                              ),
                              Text(
                                timing.loadingCues
                                    ? context.localized.subtitleTimingPreparing
                                    : context.localized.subtitleTimingStep('${stepMs / 1000}'),
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        _StepButton(
                          icon: Icons.add_rounded,
                          tooltip: context.localized.subtitleTimingLater,
                          keyHint: showKeys ? keys[VideoHotKeys.subtitlesLater]?.label : null,
                          enabled: !busy,
                          autofocus: input == InputDevice.dPad && timing.pinned,
                          onStep: () => notifier.nudge(1),
                        ),
                      ],
                    ),
                  ],
                  if (match != null)
                    const SizedBox.shrink()
                  else if (busy)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: 10,
                      children: [
                        const SizedBox.square(dimension: 16, child: LookSpinner()),
                        Flexible(child: Text(timing.busy!, style: theme.textTheme.bodyMedium)),
                      ],
                    )
                  else if (timing.moved || canSync || canMatch)
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        // The look's buttons, as the rest of the panel's are.
                        if (canMatch)
                          LookButton(
                            role: LookRole.secondary,
                            height: 36,
                            tooltip: context.localized.subtitleMatchLineHint,
                            onTap: notifier.startLineMatch,
                            icon: const Icon(IconsaxPlusLinear.message_search, size: 18),
                            child: Text(context.localized.subtitleMatchLine),
                          ),
                        if (timing.moved)
                          LookButton(
                            role: LookRole.plain,
                            height: 36,
                            onTap: notifier.reset,
                            icon: const Icon(IconsaxPlusLinear.refresh_left_square, size: 18),
                            child: Text(context.localized.subtitleTimingReset),
                          ),
                        if (canKeep)
                          LookButton(
                            role: LookRole.secondary,
                            height: 36,
                            tooltip: context.localized.subtitleTimingKeepHint,
                            onTap: () => applySubtitleFixInPlayer(
                              ProviderScope.containerOf(context, listen: false),
                              context.localized,
                              sub,
                              keptSubtitleTimingFix(timing),
                              bakesPlayerTiming: true,
                            ),
                            icon: const Icon(IconsaxPlusLinear.tick_circle, size: 18),
                            child: Text(context.localized.subtitleTimingKeep),
                          ),
                        if (canSync)
                          LookButton(
                            role: LookRole.secondary,
                            height: 36,
                            tooltip: context.localized.subtitleFixSyncHint,
                            onTap: () => applySubtitleFixInPlayer(
                              ProviderScope.containerOf(context, listen: false),
                              context.localized,
                              sub,
                              const SyncToAudioFix(),
                            ),
                            icon: const Icon(IconsaxPlusLinear.sound, size: 18),
                            child: Text(context.localized.subtitleFixSync),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _signedSeconds(BuildContext context, Duration delay) {
  // A line minutes away is a different part of the film, not a fine timing.
  if (delay.abs() >= const Duration(minutes: 1)) {
    final minutes = '${(delay.abs().inSeconds / 60).round()}';
    return delay.isNegative
        ? context.localized.subtitleMatchMinutesEarlier(minutes)
        : context.localized.subtitleMatchMinutesLater(minutes);
  }
  return switch (delay) {
    Duration.zero => context.localized.subtitleTimingAsFile,
    final d when d > Duration.zero => context.localized.subtitleTimingLaterBy(_seconds(d)),
    final d => context.localized.subtitleTimingEarlierBy(_seconds(d)),
  };
}

/// The timing as it is, which turns into a field on a tap: the exact number
/// is quicker typed than stepped to.
class _DelayReadout extends StatefulWidget {
  const _DelayReadout({required this.readout, required this.delay, required this.onSet, this.enabled = true});
  final String readout;
  final Duration delay;
  final bool enabled;
  final Future<void> Function(Duration) onSet;

  @override
  State<_DelayReadout> createState() => _DelayReadoutState();
}

class _DelayReadoutState extends State<_DelayReadout> {
  final _text = TextEditingController();
  bool _editing = false;
  bool _invalid = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _edit() {
    final ms = widget.delay.inMilliseconds;
    _text.text = ms == 0 ? '' : '${ms > 0 ? '+' : '-'}${_seconds(widget.delay)}';
    _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
    setState(() {
      _editing = true;
      _invalid = false;
    });
  }

  void _submit() {
    final value = _text.text.trim().isEmpty ? Duration.zero : parseSubtitleDelay(_text.text);
    if (value == null) {
      setState(() => _invalid = true);
      return;
    }
    setState(() => _editing = false);
    widget.onSet(value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final style = (theme.textTheme.headlineSmall ?? const TextStyle()).copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
      color: widget.delay != Duration.zero ? scheme.primary : scheme.onSurface,
      fontWeight: FontWeight.w600,
    );
    if (_editing) {
      return Focus(
        skipTraversal: true,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
            setState(() => _editing = false);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          // The app's one field, its box the look's; a tap anywhere else
          // sets what was typed, as the bare field's own tap-outside did.
          child: TapRegion(
            onTapOutside: (_) => _submit(),
            child: OutlinedTextField(
              controller: _text,
              autoFocus: true,
              textAlign: TextAlign.center,
              style: style,
              keyboardType: const TextInputType.numberWithOptions(signed: true, decimal: true),
              textInputAction: TextInputAction.done,
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+\-.,:s ]'))],
              onChanged: (_) {
                if (_invalid) setState(() => _invalid = false);
              },
              onSubmitted: (_) => _submit(),
              errorText: _invalid ? context.localized.subtitleTimingTypeInvalid : null,
              subLabel: _invalid ? null : context.localized.subtitleTimingTypeHint,
              decoration: const InputDecoration(isDense: true, hintText: '+1.5', suffixText: 's'),
            ),
          ),
        ),
      );
    }
    return Tooltip(
      message: context.localized.subtitleTimingTypeTooltip,
      // The look's button: the ring (or light) for a remote, not only a wash.
      child: LookButton(
        role: LookRole.plain,
        onTap: widget.enabled ? _edit : null,
        height: null,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        child: Builder(builder: (context) {
          final lit = lookButtonLit(context);
          final ink = DefaultTextStyle.of(context).style.color;
          return Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Flexible(
                child: AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 150),
                  style: lit ? style.copyWith(color: ink) : style,
                  child: Text(widget.readout, textAlign: TextAlign.center),
                ),
              ),
              Icon(IconsaxPlusLinear.edit_2, size: 16, color: lit ? ink : scheme.onSurfaceVariant),
            ],
          );
        }),
      ),
    );
  }
}

/// Finding the line just heard: a search field over the subtitle's lines,
/// with the lines around the paused moment below it for when the words do
/// not find one - a translation, most often.
class _LineMatchView extends ConsumerStatefulWidget {
  const _LineMatchView({required this.match, required this.delay, super.key});
  final SubtitleLineMatch match;
  final Duration delay;

  @override
  ConsumerState<_LineMatchView> createState() => _LineMatchViewState();
}

class _LineMatchViewState extends ConsumerState<_LineMatchView> {
  final _query = TextEditingController();

  @override
  void initState() {
    super.initState();
    _query.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
      ref.read(subtitleTimingProvider.notifier).cancelLineMatch();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final notifier = ref.read(subtitleTimingProvider.notifier);
    final dPad = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    final cues = widget.match.cues;
    final search = cues == null
        ? null
        : searchSubtitleLines(cues, _query.text, heardAt: widget.match.heardAt, currentDelay: widget.delay);
    final typed = _query.text.trim().isNotEmpty;
    final showNearby = search != null && (!typed || search.matches.isEmpty);

    // Room for the list above a phone's keyboard: the panel sits near the top.
    // Read from the window, since a page that makes room for the keyboard
    // hides it from those below.
    final window = MediaQueryData.fromView(View.of(context));
    final free = window.size.height - window.viewInsets.bottom;
    // A phone on its side with the keyboard up: only the lines themselves.
    final compact = free < 360;
    final listHeight = (free - (compact ? 120 : 170)).clamp(56.0, 380.0);

    Widget header(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
          child: Text(text, style: theme.textTheme.labelLarge?.copyWith(color: scheme.primary)),
        );

    return Focus(
      onKeyEvent: _onKey,
      skipTraversal: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          Row(
            spacing: 4,
            children: [
              IconButton(
                tooltip: context.localized.cancel,
                onPressed: notifier.cancelLineMatch,
                icon: const Icon(IconsaxPlusLinear.arrow_left),
              ),
              Expanded(
                // The app's own field: on a remote a stop the arrows pass
                // through, typed into with the on-screen keyboard - a bare
                // field kept the arrows for its caret and walled the remote
                // in with the lines below it.
                child: OutlinedTextField(
                  controller: _query,
                  autoFocus: !dPad,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) {
                    // Only a line well ahead of the rest: otherwise the
                    // viewer picks, rather than Enter taking a lookalike.
                    final best = search?.matches.firstOrNull;
                    if (best != null && search!.clearBest) notifier.pickLine(best);
                  },
                  // Hints and icons only; the box is the field's own.
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: context.localized.subtitleMatchSearchHint,
                    prefixIcon: const Icon(IconsaxPlusLinear.search_normal_1, size: 18),
                    suffixIcon: typed
                        ? IconButton(
                            onPressed: _query.clear,
                            icon: const Icon(LookCloseButton.glyph, size: 18),
                          )
                        : null,
                  ),
                ),
              ),
            ],
          ),
          if (!compact)
          Padding(
            padding: const EdgeInsets.only(left: 52),
            child: Text(
              context.localized.subtitleMatchPausedAt(widget.match.heardAt.readAbleDuration),
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          if (widget.match.failed)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(context.localized.subtitleMatchFailed, textAlign: TextAlign.center),
            )
          else if (search == null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 10,
                children: [
                  const SizedBox.square(dimension: 16, child: LookSpinner()),
                  Text(context.localized.subtitleMatchLoading),
                ],
              ),
            )
          else
            Flexible(
              child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: listHeight),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.only(right: 8),
                children: [
                  if (typed) ...[
                    if (search.matches.isNotEmpty) ...[
                      if (!compact) header(context.localized.subtitleMatchMatches),
                      for (final (i, candidate) in search.matches.indexed)
                        _LineRow(
                          candidate: candidate,
                          best: i == 0 && search.clearBest,
                          onTap: () => notifier.pickLine(candidate),
                        ),
                    ] else
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                        child: Text(context.localized.subtitleMatchNone, style: theme.textTheme.bodyMedium),
                      ),
                  ],
                  if (showNearby) ...[
                    if (!compact) header(context.localized.subtitleMatchNearby),
                    if (!typed && !compact)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
                        child: Text(
                          context.localized.subtitleMatchNearbyHint,
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    for (final (i, candidate) in search.nearby.indexed)
                      _LineRow(
                        candidate: candidate,
                        best: i == search.nearest,
                        autofocus: dPad && i == search.nearest,
                        onTap: () => notifier.pickLine(candidate),
                      ),
                  ],
                ],
              ),
            ),
            ),
        ],
      ),
    );
  }
}

/// Timing the picked line by ear: it plays again from a little before, the
/// subtitles out of sight, and a tap as it starts sets the timing. Space,
/// Enter or the remote's select key tap as well.
class _LineTapView extends ConsumerStatefulWidget {
  const _LineTapView({required this.candidate, super.key});
  final SubtitleLineCandidate candidate;

  @override
  ConsumerState<_LineTapView> createState() => _LineTapViewState();
}

class _LineTapViewState extends ConsumerState<_LineTapView> {
  /// The last position the player reported, and when: reports come a few
  /// times a second, a tap lands between them.
  Duration _anchor = Duration.zero;
  final Stopwatch _since = Stopwatch()..start();
  bool _tapped = false;

  /// Redraws the countdown to the line between position reports.
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _anchor = ref.read(mediaPlaybackProvider).position;
    _tick = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Duration get _position {
    final playback = ref.read(mediaPlaybackProvider);
    if (!playback.playing) return _anchor;
    final speed = ref.read(playbackRateProvider);
    return _anchor + Duration(milliseconds: (_since.elapsedMilliseconds.clamp(0, 1000) * speed).round());
  }

  void _tap() {
    if (_tapped) return;
    _tapped = true;
    ref.read(subtitleTimingProvider.notifier).tapLine(_position);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.select) {
      _tap();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      ref.read(subtitleTimingProvider.notifier).unpickLine();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(mediaPlaybackProvider.select((p) => p.position), (_, next) {
      _anchor = next;
      _since
        ..reset()
        ..start();
    });
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final notifier = ref.read(subtitleTimingProvider.notifier);
    return Focus(
      onKeyEvent: _onKey,
      skipTraversal: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            spacing: 4,
            children: [
              IconButton(
                tooltip: context.localized.subtitleMatchTapBack,
                onPressed: notifier.unpickLine,
                icon: const Icon(IconsaxPlusLinear.arrow_left),
              ),
              Expanded(child: Text(context.localized.subtitleMatchTapTitle, style: theme.textTheme.titleSmall)),
            ],
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              widget.candidate.cue.text.replaceAll('\n', ' '),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
          ),
          Text(
            context.localized.subtitleMatchTapHint,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
          _LineCountdown(
            remaining: (ref.watch(subtitleTimingProvider.select((t) => t.match?.expectedAt)) ?? _position) - _position,
            lead: SubtitleTimingNotifier.leadFor(
              ref.watch(subtitleTimingProvider.select((t) => t.match?.replays ?? 0)),
            ),
          ),
          Center(
            child: FilledButton.icon(
              autofocus: true,
              // The size from the style and the colour from the button, so
              // the word turns with the icon when it is focused.
              style: FilledButton.styleFrom(minimumSize: const Size(180, 52), textStyle: theme.textTheme.titleMedium),
              onPressed: _tap,
              icon: const Icon(IconsaxPlusBold.volume_high),
              label: Text(context.localized.subtitleMatchTapNow),
            ),
          ),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              TextButton.icon(
                onPressed: () => notifier.replayLine(further: true),
                icon: const Icon(IconsaxPlusLinear.refresh_left_square, size: 18),
                label: Text(context.localized.subtitleMatchTapReplay),
              ),
              TextButton(
                onPressed: notifier.useGuess,
                child: Text(context.localized.subtitleMatchTapGuess(_signedSeconds(context, widget.candidate.delay))),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// When the picked line should come: a bar that fills over the lead-in and
/// says how long is left, then that it should be about now, and after that
/// that it may have been said earlier than guessed. Waiting blind for a line,
/// not knowing whether it was missed, is what made the lead feel endless.
class _LineCountdown extends StatelessWidget {
  const _LineCountdown({required this.remaining, required this.lead});
  final Duration remaining;
  final Duration lead;

  /// How long after the guess the line still counts as about to come.
  static const _grace = Duration(seconds: 4);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final coming = remaining > const Duration(milliseconds: 400);
    final missed = remaining < -_grace;
    final progress = lead <= Duration.zero
        ? 1.0
        : (1 - remaining.inMilliseconds / lead.inMilliseconds).clamp(0.0, 1.0);
    final text = coming
        ? context.localized.subtitleMatchTapComingUp((remaining.inMilliseconds / 1000).toStringAsFixed(1))
        : missed
            ? context.localized.subtitleMatchTapMissed
            : context.localized.subtitleMatchTapListen;
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 6,
            color: missed ? scheme.outline : scheme.primary,
            backgroundColor: scheme.surfaceContainerHighest,
          ),
        ),
        Text(
          text,
          textAlign: TextAlign.center,
          style: (coming ? theme.textTheme.bodySmall : theme.textTheme.bodyMedium)?.copyWith(
            color: coming || missed ? scheme.onSurfaceVariant : scheme.primary,
            fontWeight: coming || missed ? null : FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

final _wordPattern = RegExp(r"[\p{L}\p{N}'’]+", unicode: true);

/// One line of the subtitle as a result: where it is in the file, its text
/// with the typed words picked out, and what choosing it would do.
class _LineRow extends StatelessWidget {
  const _LineRow({required this.candidate, required this.onTap, this.best = false, this.autofocus = false});
  final SubtitleLineCandidate candidate;
  final VoidCallback onTap;
  final bool best;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = candidate.cue.text.replaceAll('\n', ' ');
    final spans = <TextSpan>[];
    var at = 0;
    for (final word in _wordPattern.allMatches(text)) {
      if (word.start > at) spans.add(TextSpan(text: text.substring(at, word.start)));
      final hit = candidate.matched.contains(normaliseSubtitleText(word[0]!));
      spans.add(TextSpan(
        text: word[0],
        style: hit ? TextStyle(color: scheme.primary, fontWeight: FontWeight.w700) : null,
      ));
      at = word.end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      // The look's row; the best guess keeps its tint behind it.
      child: LookButton(
          role: LookRole.row,
          autofocus: autofocus,
          onTap: onTap,
          height: null,
          fill: best ? scheme.primaryContainer.withValues(alpha: 0.45) : null,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Builder(builder: (context) {
            final lit = lookButtonLit(context);
            final ink = DefaultTextStyle.of(context).style.color;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                SizedBox(
                  width: 58,
                  child: Text(
                    candidate.cue.start.readAbleDuration,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: lit ? ink : scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                Expanded(
                  child: Text.rich(
                    TextSpan(children: spans),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(color: ink),
                  ),
                ),
                Text(
                  _signedSeconds(context, candidate.delay),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: lit ? ink : (best ? scheme.primary : scheme.onSurfaceVariant),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            );
          }),
      ),
    );
  }
}

/// A round step button that keeps stepping while held, with the key that
/// does the same shown under it on a desktop.
class _StepButton extends StatefulWidget {
  const _StepButton({
    required this.icon,
    required this.tooltip,
    required this.onStep,
    this.keyHint,
    this.enabled = true,
    this.autofocus = false,
  });

  final IconData icon;
  final String tooltip;
  final String? keyHint;
  final VoidCallback onStep;
  final bool enabled;
  final bool autofocus;

  @override
  State<_StepButton> createState() => _StepButtonState();
}

class _StepButtonState extends State<_StepButton> {
  Timer? _repeat;

  void _startRepeat() {
    _repeat?.cancel();
    _repeat = Timer.periodic(const Duration(milliseconds: 120), (_) => widget.onStep());
  }

  void _stopRepeat() {
    _repeat?.cancel();
    _repeat = null;
  }

  @override
  void dispose() {
    _stopRepeat();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Tooltip(
          message: widget.keyHint == null ? widget.tooltip : '${widget.tooltip} (${widget.keyHint})',
          child: GestureDetector(
            onLongPressStart: widget.enabled ? (_) => _startRepeat() : null,
            onLongPressEnd: (_) => _stopRepeat(),
            onLongPressCancel: _stopRepeat,
            // The look's round secondary button; dimmed and out of the
            // remote's way while a fix runs, as a disabled one was.
            child: LookButton(
              role: LookRole.secondary,
              autofocus: widget.autofocus,
              width: 56,
              height: 56,
              radius: BorderRadius.circular(28),
              padding: EdgeInsets.zero,
              onTap: widget.enabled ? widget.onStep : null,
              child: Icon(widget.icon, size: 28),
            ),
          ),
        ),
        if (widget.keyHint != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              border: Border.all(color: scheme.outlineVariant),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(widget.keyHint!, style: theme.textTheme.labelSmall),
          ),
      ],
    );
  }
}
