import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/subtitles/subtitle_text_tools.dart';
import 'package:chudder/providers/subtitles/subtitle_file_actions.dart';
import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';
import 'package:chudder/providers/subtitles/bazarr_client.dart';
import 'package:chudder/providers/subtitles/subtitle_finder_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/shared/adaptive_dialog.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/screens/subtitles/subtitle_finder.dart';
import 'package:chudder/screens/subtitles/subtitle_timing_tile.dart';
import 'package:chudder/screens/video_player/components/subtitle_fixes.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/refresh_state.dart';
import 'package:chudder/util/string_extensions.dart';
import 'package:chudder/util/subtitle_names.dart';

import 'package:chudder/widgets/shared/empty_state.dart';
/// Whether this account might be able to remove a subtitle file: an admin
/// through Jellyfin, anyone with Bazarr for the files Bazarr knows.
bool mightRemoveSubtitles(WidgetRef ref) {
  final user = ref.read(userProvider);
  return user?.isAdmin == true || (user?.bazarrCredentials?.isConfigured ?? false);
}

/// Asks before removing a subtitle file, offering what this setup can do.
/// Resolves with the removal the viewer chose, or null. The file itself
/// goes through [scheduleSubtitleRemoval], after its undo window.
Future<({SubtitleRemoval plan, bool block})?> confirmRemoveSubtitle(
  BuildContext context,
  WidgetRef ref, {
  required String itemId,
  String? mediaSourceId,
  required int index,
  required String? path,
  required String label,
}) {
  return showTvDialog<({SubtitleRemoval plan, bool block})>(
    context: context,
    builder: (context) => _RemoveDialog(
      itemId: itemId,
      mediaSourceId: mediaSourceId,
      index: index,
      path: path,
      label: label,
    ),
  );
}

/// Queues [choice] and says so, with an undo for as long as the file is
/// still there. [onUndone] puts the row back; the returned future resolves
/// with whether the server re-lists the item, or null if it was undone.
/// A failed removal is reported here - late, after the server has been
/// tried again and checked - and also calls [onUndone], since the file is
/// still there; [onRetry], when given, is offered on that message.
Future<bool?> scheduleSubtitleRemoval(
  WidgetRef ref,
  ({SubtitleRemoval plan, bool block}) choice, {
  required String name,
  required AppLocalizations localized,
  required VoidCallback onUndone,
  VoidCallback? onRetry,
}) async {
  final pending = ref.read(subtitleRemovalQueueProvider).schedule(choice.plan, block: choice.block);
  FladderSnack.show(
    localized.subtitleRemoved(name),
    duration: SubtitleRemovalQueue.undoWindow,
    actionLabel: localized.subtitleRemoveUndo,
    onActionPressed: () {
      if (pending.undo()) onUndone();
    },
  );
  String message;
  var canRetry = true;
  try {
    return await pending.result;
  } on SubtitleRemovalException catch (error) {
    message = switch (error.error) {
      SubtitleRemovalError.notAllowed => localized.subtitleRemoveNotAllowed,
      SubtitleRemovalError.kept => localized.subtitleRemoveKept(name),
      SubtitleRemovalError.unreachable => localized.subtitleRemoveUnreachable(name),
      SubtitleRemovalError.server => localized.subtitleRemoveFailedNamed(name, '$error'),
    };
    canRetry = error.error != SubtitleRemovalError.notAllowed;
  } catch (error) {
    message = localized.subtitleRemoveFailedNamed(name, '$error');
  }
  // The row comes back: the file is still there.
  onUndone();
  FladderSnack.show(
    message,
    duration: const Duration(seconds: 10),
    showCloseButton: true,
    actionLabel: canRetry && onRetry != null ? localized.retry : null,
    onActionPressed: canRetry ? onRetry : null,
  );
  return null;
}

class _RemoveDialog extends ConsumerStatefulWidget {
  const _RemoveDialog({
    required this.itemId,
    required this.mediaSourceId,
    required this.index,
    required this.path,
    required this.label,
  });

  final String itemId;
  final String? mediaSourceId;
  final int index;
  final String? path;
  final String label;

  @override
  ConsumerState<_RemoveDialog> createState() => _RemoveDialogState();
}

class _RemoveDialogState extends ConsumerState<_RemoveDialog> {
  late final Future<SubtitleRemoval> _plan = ref.read(subtitleFileActionsProvider).plan(
        itemId: widget.itemId,
        mediaSourceId: widget.mediaSourceId,
        index: widget.index,
        path: widget.path,
      );
  void _remove(SubtitleRemoval plan, {required bool block}) => Navigator.of(context).pop((plan: plan, block: block));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FutureBuilder<SubtitleRemoval>(
      future: _plan,
      builder: (context, snapshot) {
        final plan = snapshot.data;
        final loading = snapshot.connectionState != ConnectionState.done;
        final name = plan?.fileName.isNotEmpty == true ? plan!.fileName : widget.label;

        final body = <Widget>[
          Text(name, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
          if (loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: LinearProgressIndicator(),
            )
          else if (plan == null || !plan.possible)
            Text(context.localized.subtitleRemoveNotAllowed)
          else ...[
            Text(context.localized.subtitleRemoveExplainer),
            if (plan.canBlock) Text(context.localized.subtitleRemoveBazarrExplainer),
            if (plan.bazarrFile != null && !plan.canBlock) Text(context.localized.subtitleRemoveBazarrKnows),
          ],
        ];

        return LookAlertDialog(
          icon: const Icon(IconsaxPlusLinear.trash),
          title: Text(context.localized.subtitleRemoveTitle),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, spacing: 10, children: body),
          ),
          actions: [
            LookDialogAction.cancel(
              label: context.localized.cancel,
              autofocus: true,
              onTap: () => Navigator.of(context).pop(),
            ),
            if (plan != null && plan.possible) ...[
              if (plan.canBlock)
                LookDialogAction.secondary(
                  label: context.localized.subtitleRemoveOnly,
                  onTap: () => _remove(plan, block: false),
                ),
              LookDialogAction.danger(
                label: plan.canBlock ? context.localized.subtitleRemoveAndBlock : context.localized.subtitleRemove,
                onTap: () => _remove(plan, block: plan.canBlock),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// What can be done with one subtitle track, wherever it is listed: the
/// player's subtitle picker and the subtitle manager offer the same list.
enum SubtitleTrackAction {
  /// Open the timing bar on it (the player only).
  timing,

  /// Move it by an amount (away from the player, which has the bar).
  shift,

  /// The timing check's entry: checks the file against a track inside the
  /// video while the menu is open, and offers the fix it finds
  /// ([fixTiming]) or, after Bazarr refused a sync, [syncWide].
  timingCheck,

  /// The fix the timing check recommends: the speed and the offset it
  /// measured.
  fixTiming,

  /// Bazarr's sync again, looking at other frame rates and further off.
  syncWide,

  /// Plays the file with the speed and offset the timing check measured,
  /// changing nothing on the server ("Correct while playing").
  correctWhilePlaying,

  /// Plays it as the file says again.
  undoCorrection,
  sync,
  frameRate,
  removeHearingImpaired,
  translate,
  commonErrors,
  uppercase,
  replace,
  remove,
}

/// The fixes only Bazarr can make, for a file it lists as [file]. None
/// when it doesn't list it - no Bazarr, one that is down or slow, or a file
/// it doesn't know: offered then, they could only fail, after a wait.
Set<SubtitleTrackAction> bazarrTrackActions(BazarrSubtitleFile? file) {
  if (file == null) return const {};
  final srt = (file.path ?? '').toLowerCase().endsWith('.srt');
  return {
    if (!file.forced) SubtitleTrackAction.sync,
    SubtitleTrackAction.translate,
    if (srt) ...{SubtitleTrackAction.commonErrors, SubtitleTrackAction.uppercase},
  };
}

/// The menu of a subtitle track: of [available], in one order everywhere -
/// timing, the fixes, then swapping and removing the file - each calling
/// [onSelected]. Shown with [showItemActions].
///
/// [timingFile] is the file [SubtitleTrackAction.timingCheck] checks; the
/// check's entry heads the fixes, the one it recommends - the fix where the
/// account can change the file on the server ([timingCanFix]), else the
/// correction while playing - and the correction's own entry follows it.
List<ItemAction> subtitleTrackActions(
  BuildContext context, {
  required Set<SubtitleTrackAction> available,
  required void Function(SubtitleTrackAction action) onSelected,
  SubtitleFileRef? timingFile,
  bool timingCanFix = false,
}) {
  final localized = context.localized;
  final error = Theme.of(context).colorScheme.error;
  ItemAction entry(SubtitleTrackAction action, IconData icon, String label, {String? hint, bool danger = false}) =>
      ItemActionButton(
        icon: Icon(icon, color: danger ? error : null),
        label: hint == null
            ? Text(label)
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label),
                  Opacity(opacity: 0.7, child: Text(hint, style: Theme.of(context).textTheme.bodySmall)),
                ],
              ),
        foregroundColor: danger ? error : null,
        action: () => onSelected(action),
      );
  final fixes = [
    if (available.contains(SubtitleTrackAction.timingCheck) && timingFile != null) ...[
      subtitleTimingCheckAction(timingFile, canFix: timingCanFix, onSelected: onSelected),
      subtitleTimingCorrectionAction(timingFile, canFix: timingCanFix, onSelected: onSelected),
    ],
    if (available.contains(SubtitleTrackAction.timing))
      entry(SubtitleTrackAction.timing, IconsaxPlusLinear.timer_1, localized.subtitleTimingAdjust),
    if (available.contains(SubtitleTrackAction.shift))
      entry(SubtitleTrackAction.shift, IconsaxPlusLinear.timer_1, localized.subtitleFixShift),
    if (available.contains(SubtitleTrackAction.sync))
      entry(SubtitleTrackAction.sync, IconsaxPlusLinear.sound, localized.subtitleFixSync,
          hint: localized.subtitleFixSyncHint),
    if (available.contains(SubtitleTrackAction.frameRate))
      entry(SubtitleTrackAction.frameRate, IconsaxPlusLinear.video_time, localized.subtitleFixFrameRate),
    if (available.contains(SubtitleTrackAction.removeHearingImpaired))
      entry(SubtitleTrackAction.removeHearingImpaired, IconsaxPlusLinear.headphone, localized.subtitleFixRemoveHi),
    if (available.contains(SubtitleTrackAction.translate))
      entry(SubtitleTrackAction.translate, Icons.translate_rounded, localized.subtitleFixTranslate),
    if (available.contains(SubtitleTrackAction.commonErrors))
      entry(SubtitleTrackAction.commonErrors, IconsaxPlusLinear.magicpen, localized.subtitleFixCommonErrors),
    if (available.contains(SubtitleTrackAction.uppercase))
      entry(SubtitleTrackAction.uppercase, Icons.text_fields_rounded, localized.subtitleFixUppercase),
  ];
  final file = [
    if (available.contains(SubtitleTrackAction.replace))
      entry(SubtitleTrackAction.replace, IconsaxPlusLinear.arrow_swap_horizontal, localized.subtitleReplace),
    if (available.contains(SubtitleTrackAction.remove))
      entry(SubtitleTrackAction.remove, IconsaxPlusLinear.trash, localized.subtitleRemove, danger: true),
  ];
  return [...fixes, if (fixes.isNotEmpty && file.isNotEmpty) ItemActionDivider(), ...file];
}

/// The item's subtitles away from the player: what is there, a way to take
/// a file away or swap it for a better one, and the finder.
Future<bool> showSubtitleManager(
  BuildContext context, {
  required String itemId,
  required String itemName,
  String? mediaSourceId,
  String? parentId,
}) async {
  var changed = false;
  await showDialogAdaptive(
    context: context,
    builder: (context) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 620, maxHeight: 760),
      child: _SubtitleManager(
        itemId: itemId,
        itemName: itemName,
        mediaSourceId: mediaSourceId,
        parentId: parentId,
        onChanged: () => changed = true,
      ),
    ),
  );
  return changed;
}

class _SubtitleManager extends ConsumerStatefulWidget {
  const _SubtitleManager({
    required this.itemId,
    required this.itemName,
    required this.mediaSourceId,
    required this.parentId,
    required this.onChanged,
  });

  final String itemId;
  final String itemName;
  final String? mediaSourceId;

  /// The series, for an episode: its page reloads too once a fix lands.
  final String? parentId;
  final VoidCallback onChanged;

  @override
  ConsumerState<_SubtitleManager> createState() => _SubtitleManagerState();
}

class _SubtitleManagerState extends ConsumerState<_SubtitleManager> {
  ({String itemId, String? mediaSourceId}) get _key => (itemId: widget.itemId, mediaSourceId: widget.mediaSourceId);

  /// Removed here, while the server has not re-listed the item yet.
  final Set<String> _gone = {};

  Future<void> _refreshSoon({required bool relisted}) async {
    widget.onChanged();
    // The server re-lists after its refresh has run; give it a moment.
    if (relisted) await Future<void>.delayed(const Duration(milliseconds: 1500));
    if (mounted) ref.invalidate(subtitleItemProvider(_key));
  }

  Future<void> _find({dto.MediaStream? replacing}) async {
    final localized = context.localized;
    final result = await showSubtitleFinder(
      context,
      itemId: widget.itemId,
      itemName: widget.itemName,
      mediaSourceId: widget.mediaSourceId,
      replacingName: replacing == null ? null : _name(replacing),
      replacingLanguage: replacing?.language,
    );
    if (result == null || !mounted) return;
    widget.onChanged();
    // Bazarr may have written over the very file being replaced.
    if (replacing != null && !result.pending && result.stream?.path != replacing.path) {
      await _removeQuietly(replacing);
    }
    FladderSnack.show(result.pending ? localized.subtitleSavedPending : localized.subtitleAdded(_name(result.stream!)));
    await _refreshSoon(relisted: true);
  }

  /// The old file after a replacement: no second question, the viewer said
  /// "swap it" already. Blocked when Bazarr downloaded it, so it does not
  /// come back.
  Future<void> _removeQuietly(dto.MediaStream stream) async {
    final localized = context.localized;
    final actions = ref.read(subtitleFileActionsProvider);
    try {
      // Numbers moved when the new file arrived: find the old one by path.
      final fresh = await ref.refresh(subtitleItemProvider(_key).future);
      final current = fresh.item.subtitleStreams.where((s) => s.path == stream.path).firstOrNull;
      if (current?.index == null) return;
      final plan = await actions.plan(
        itemId: widget.itemId,
        mediaSourceId: widget.mediaSourceId,
        index: current!.index!,
        path: current.path,
      );
      if (!plan.possible) return;
      await actions.remove(plan, block: plan.canBlock);
      if (stream.path != null) _gone.add(stream.path!);
    } catch (error) {
      FladderSnack.show(localized.subtitleRemoveFailed('$error'));
    }
  }

  Future<void> _remove(dto.MediaStream stream) async {
    final choice = await confirmRemoveSubtitle(
      context,
      ref,
      itemId: widget.itemId,
      mediaSourceId: widget.mediaSourceId,
      index: stream.index ?? -1,
      path: stream.path,
      label: _name(stream),
    );
    if (choice == null || !mounted) return;
    final path = stream.path;
    if (path != null) setState(() => _gone.add(path));
    widget.onChanged();
    await _scheduleRemoval(stream, choice);
  }

  Future<void> _scheduleRemoval(dto.MediaStream stream, ({SubtitleRemoval plan, bool block}) choice) async {
    final path = stream.path;
    if (path != null && mounted) setState(() => _gone.add(path));
    final relisted = await scheduleSubtitleRemoval(
      ref,
      choice,
      name: _name(stream),
      localized: context.localized,
      onUndone: () {
        if (mounted && path != null) setState(() => _gone.remove(path));
      },
      onRetry: () {
        if (mounted) _scheduleRemoval(stream, choice);
      },
    );
    if (relisted != null && mounted) await _refreshSoon(relisted: relisted);
  }

  bool _canFix(dto.MediaStream stream) => canFixSubtitlesOnServer(
        ref.read(userProvider),
        external: stream.isExternal == true,
        text: subtitleTextFormatOf(stream.codec) != null,
      );

  /// The menu hands over placeholders for the fixes that need an amount;
  /// those are asked for here. The fix itself runs in the background
  /// ([runSubtitleFix]): the manager stays usable, and may be closed, while
  /// it does; the list is read again when it lands.
  Future<void> _fix(dto.MediaStream stream, SubtitleFix? picked) async {
    final localized = context.localized;
    final container = ProviderScope.containerOf(context, listen: false);
    final lookup = ref.read(subtitleItemProvider(_key)).value;
    final SubtitleFix? fix = switch (picked) {
      ShiftFix() => await askShift(context),
      FrameRateFix() => await askFrameRate(context, videoRate: lookup?.item.frameRate),
      TranslateFix() => await askTranslation(context, ref),
      _ => picked,
    };
    if (fix == null || !mounted || stream.index == null) return;
    widget.onChanged();
    await runSubtitleFix(container, localized, file: _fileRef(stream), fix: fix, parentId: widget.parentId);
  }

  /// The timing check's fix (see [runSubtitleTimingFix]).
  Future<void> _fixTiming(dto.MediaStream stream) async {
    if (stream.index == null) return;
    widget.onChanged();
    await runSubtitleTimingFix(
      ProviderScope.containerOf(context, listen: false),
      context.localized,
      file: _fileRef(stream),
      parentId: widget.parentId,
    );
  }

  SubtitleFileRef _fileRef(dto.MediaStream stream) => SubtitleFileRef(
        itemId: widget.itemId,
        mediaSourceId: widget.mediaSourceId,
        index: stream.index ?? -1,
        path: stream.path,
        codec: stream.codec,
        language: stream.language,
        forced: stream.isForced ?? false,
        hearingImpaired: stream.isHearingImpaired ?? false,
        isExternal: stream.isExternal ?? false,
      );

  bool _isFixing(dto.MediaStream stream) => ref
      .watch(subtitleFixesRunningProvider)
      .contains(subtitleFixKey(widget.itemId, path: stream.path, index: stream.index ?? -1));

  String _name(dto.MediaStream stream) {
    final path = stream.path;
    if (path != null && path.isNotEmpty) return subtitleFileName(path);
    return stream.displayTitle ?? stream.language ?? '';
  }

  /// Files next to the video first - the ones that can be changed - then
  /// the tracks inside it, each under its own heading.
  List<Object> _ordered(List<dto.MediaStream> streams) {
    final files = streams.where((s) => s.isExternal == true).toList();
    final inside = streams.where((s) => s.isExternal != true).toList();
    return [
      if (files.isNotEmpty) ...[context.localized.subtitleManagerFiles, ...files],
      if (inside.isNotEmpty) ...[context.localized.subtitleManagerInside, ...inside],
    ];
  }

  /// Everything that can be done with [stream] here.
  Set<SubtitleTrackAction> _available(dto.MediaStream stream, {required bool canFind, required bool canRemove}) {
    final external = stream.isExternal == true;
    final bazarrFile = external ? ref.read(subtitleItemProvider(_key)).value?.bazarr?.fileNamed(_name(stream)) : null;
    final fixes = !_isFixing(stream) && _canFix(stream);
    return {
      // Everyone's: who cannot fix the file has it corrected while playing.
      if (!_isFixing(stream) && offersSubtitleTimingCheck(file: _fileRef(stream))) SubtitleTrackAction.timingCheck,
      if (fixes) ...bazarrTrackActions(bazarrFile),
      if (fixes) ...{
        SubtitleTrackAction.shift,
        SubtitleTrackAction.frameRate,
        SubtitleTrackAction.removeHearingImpaired,
      },
      if (canFind && external) SubtitleTrackAction.replace,
      if (canRemove && external) SubtitleTrackAction.remove,
    };
  }

  void _run(dto.MediaStream stream, SubtitleTrackAction action) {
    switch (action) {
      case SubtitleTrackAction.timing || SubtitleTrackAction.shift:
        _fix(stream, const ShiftFix(Duration.zero));
      case SubtitleTrackAction.sync:
        _fix(stream, const SyncToAudioFix());
      case SubtitleTrackAction.syncWide:
        _fix(stream, const SyncToAudioFix(wide: true));
      case SubtitleTrackAction.fixTiming:
        _fixTiming(stream);
      case SubtitleTrackAction.timingCheck:
        break;
      case SubtitleTrackAction.correctWhilePlaying || SubtitleTrackAction.undoCorrection:
        setSubtitleCorrection(
          ProviderScope.containerOf(context, listen: false),
          context.localized,
          file: _fileRef(stream),
          corrected: action == SubtitleTrackAction.correctWhilePlaying,
        );
      case SubtitleTrackAction.frameRate:
        _fix(stream, const FrameRateFix(0, 0));
      case SubtitleTrackAction.removeHearingImpaired:
        _fix(stream, const RemoveHearingImpairedFix());
      case SubtitleTrackAction.translate:
        _fix(stream, const TranslateFix(''));
      case SubtitleTrackAction.commonErrors:
        _fix(stream, const CommonErrorsFix());
      case SubtitleTrackAction.uppercase:
        _fix(stream, const UppercaseFix());
      case SubtitleTrackAction.replace:
        _find(replacing: stream);
      case SubtitleTrackAction.remove:
        _remove(stream);
    }
  }

  /// A file: select on it lists what can be done with it - the same list the
  /// player's subtitle menu has - by a menu under a mouse, a sheet on a
  /// remote. One stop a row, so a remote has nothing to hunt for at its end.
  Widget _row(BuildContext context, dto.MediaStream stream, {required bool canFind, required bool canRemove}) {
    final available = _available(stream, canFind: canFind, canRemove: canRemove);
    final external = stream.isExternal == true;
    final title = stream.displayTitle ?? stream.language?.capitalize() ?? '?';
    // A file played corrected says so first on its line - with the fix, for
    // who can make it - where it wraps rather than being cut short.
    final corrected = external ? subtitleCorrectionTag(context, ref, _fileRef(stream), canFix: _canFix(stream)) : null;
    final name = external ? shortSubtitleName(_name(stream), max: 60) : (stream.codec ?? '').toUpperCase();
    return Builder(
      builder: (rowContext) => LookActionRow(
        leading: Icon(external ? IconsaxPlusLinear.document_text : IconsaxPlusLinear.video_square),
        title: title,
        subtitle: corrected == null ? name : '$corrected · $name',
        // A fix under way for it: said, quietly; the row stays a stop.
        value: _isFixing(stream) ? context.localized.subtitleFixRowBusy : null,
        chevron: available.isNotEmpty,
        onTap: available.isEmpty
            ? null
            : () => showItemActions(
                  rowContext,
                  subtitleTrackActions(
                    rowContext,
                    available: available,
                    onSelected: (action) => _run(stream, action),
                    timingFile: _fileRef(stream),
                    timingCanFix: _canFix(stream),
                  ),
                  useIcons: true,
                  // The file it acts on heads the sheet: a bare close over
                  // the first entry said nothing of which.
                  title: title,
                ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final look = ButtonLookData.of(context);
    final glass = look.look == ButtonLook.glass;
    final lookup = ref.watch(subtitleItemProvider(_key));
    final user = ref.watch(userProvider);
    final canFind = canFindSubtitles(user);
    final canRemove = mightRemoveSubtitles(ref);
    final streams =
        (lookup.value?.item.subtitleStreams ?? const <dto.MediaStream>[]).where((s) => !_gone.contains(s.path)).toList();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 12, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              // The finder's header beside it: the look's quiet pane in
              // glass, which keeps to white.
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: glass ? look.secondaryFill : theme.colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  IconsaxPlusBold.document_text,
                  color: glass ? theme.colorScheme.onSurface : theme.colorScheme.onSecondaryContainer,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(context.localized.subtitleManage, style: LookPanel.titleStyle(context)),
                    Text(
                      widget.itemName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              // The one close of the app's panels.
              const LookCloseButton(),
            ],
          ),
        ),
        Flexible(
          child: ContentStateSwitch(
            state: contentStateOf(
              isEmpty: streams.isEmpty,
              loading: lookup.isLoading && lookup.value == null,
              failed: lookup.hasError,
            ),
            empty: (context) => EmptyState(
              dense: true,
              icon: IconsaxPlusLinear.subtitle,
              title: context.localized.subtitleManagerNone,
            ),
            error: (context) => EmptyState(
              dense: true,
              icon: IconsaxPlusLinear.danger,
              title: context.localized.error,
              hint: '${lookup.error}',
            ),
            content: (context) => ListView(
              shrinkWrap: true,
              children: [
                for (final entry in _ordered(streams))
                  entry is String
                      ? LookSectionLabel(entry, padding: const EdgeInsets.fromLTRB(20, 14, 20, 4))
                      : _row(context, entry as dto.MediaStream, canFind: canFind, canRemove: canRemove),
              ],
            ),
          ),
        ),
        if (canFind)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: LookButton(
              role: LookRole.primary,
              onTap: () => _find(),
              icon: const Icon(IconsaxPlusLinear.search_normal_1, size: 18),
              child: Text(context.localized.subtitleFinderTitle),
            ),
          ),
      ],
    );
  }
}

/// The finder for [item] from outside the player, then the page reloaded so
/// the new track is in its picker.
Future<void> findSubtitlesFor(BuildContext context, ItemBaseModel item, {String? mediaSourceId}) async {
  final localized = context.localized;
  final downloaded = await showSubtitleFinder(
    context,
    itemId: item.id,
    itemName: item.detailedName(localized) ?? item.name,
    mediaSourceId: mediaSourceId,
  );
  if (downloaded == null) return;
  final stream = downloaded.stream;
  FladderSnack.show(downloaded.pending
      ? localized.subtitleSavedPending
      : localized.subtitleAdded(stream?.displayTitle ?? stream?.language ?? ''));
  if (context.mounted) await context.refreshData();
}

/// The subtitle files of [item], then the page reloaded if any changed.
Future<void> manageSubtitlesFor(BuildContext context, ItemBaseModel item, {String? mediaSourceId}) async {
  final queue = ProviderScope.containerOf(context, listen: false).read(subtitleRemovalQueueProvider);
  final changed = await showSubtitleManager(
    context,
    itemId: item.id,
    itemName: item.detailedName(context.localized) ?? item.name,
    mediaSourceId: mediaSourceId,
    parentId: item.parentId,
  );
  if (!changed) return;
  // A removal still inside its undo window has not reached the server yet.
  await queue.settled;
  if (context.mounted) await context.refreshData();
}

/// Asks how far to move a subtitle, in seconds; negative is earlier.
Future<ShiftFix?> askShift(BuildContext context) {
  final controller = TextEditingController();
  ShiftFix? parse() {
    final value = double.tryParse(controller.text.trim().replaceAll(',', '.'));
    if (value == null || value == 0 || value.abs() > 600) return null;
    return ShiftFix(Duration(milliseconds: (value * 1000).round()));
  }

  return showTvDialog<ShiftFix>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => LookAlertDialog(
        icon: const Icon(IconsaxPlusLinear.timer_1),
        title: Text(context.localized.subtitleFixShift),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Text(context.localized.subtitleFixShiftBody),
              // The app's own field: a stop a remote can pass, typed into
              // with the on-screen keyboard.
              OutlinedTextField(
                controller: controller,
                autoFocus: true,
                keyboardType: const TextInputType.numberWithOptions(signed: true, decimal: true),
                label: context.localized.subtitleFixShiftSeconds,
                placeHolder: '-1.5',
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) {
                  final fix = parse();
                  if (fix != null) Navigator.of(context).pop(fix);
                },
              ),
            ],
          ),
        ),
        actions: [
          LookDialogAction.cancel(label: context.localized.cancel, onTap: () => Navigator.of(context).pop()),
          LookDialogAction(
            label: context.localized.subtitleFixApply,
            onTap: parse() == null ? null : () => Navigator.of(context).pop(parse()),
          ),
        ],
      ),
    ),
  );
}
