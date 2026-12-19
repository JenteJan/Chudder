import 'dart:developer';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/syncplay/syncplay_models.dart';
import 'package:chudder/providers/settings/syncplay_settings_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/video_player/components/player_side_panel.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';
import 'package:chudder/widgets/syncplay/syncplay_button.dart';
import 'package:chudder/widgets/syncplay/syncplay_extensions.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
/// The SyncPlay sheet's content: in a group, the group - its name and state,
/// who is in it, the playback offset, and leaving; outside one, the groups to
/// join and one press to start your own.
///
/// Laid out as a plain column; whatever holds it (the player's side panel,
/// the app's bottom sheet - see [showSyncPlaySheet]) scrolls it, under a
/// [SyncPlaySheetHeader].
class SyncPlayGroupSheet extends ConsumerStatefulWidget {
  const SyncPlayGroupSheet({super.key});

  @override
  ConsumerState<SyncPlayGroupSheet> createState() => _SyncPlayGroupSheetState();
}

class _SyncPlayGroupSheetState extends ConsumerState<SyncPlayGroupSheet> {
  @override
  void initState() {
    super.initState();
    // Defer so we don't modify a provider during the widget lifecycle (Riverpod disallows this).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(syncPlayGroupsProvider.notifier).loadGroups();
      }
    });
  }

  /// One press, no name to type: the group is called after whoever made it,
  /// because the name's job is to tell whoever is joining which group is
  /// yours. A remote used to have to get past a text field to do this.
  Future<void> _createGroup() async {
    final name = syncPlayOwnGroupName(context, ref);

    ref.read(syncPlayGroupsProvider.notifier).setLoading(true);

    final group = await ref.read(syncPlayProvider.notifier).startGroup(name);
    if (group != null && mounted) {
      // No message of its own: the group confirms the join, and that says
      // "Joined" - two in a row was one too many.
      Navigator.of(context).pop();
    } else {
      if (mounted) {
        ref.read(syncPlayGroupsProvider.notifier).setLoading(false);
        FladderSnack.show(context.localized.syncPlayFailedToCreateGroup, context: context);
      }
    }
  }

  Future<void> _joinGroup(GroupInfoDto group) async {
    ref.read(syncPlayGroupsProvider.notifier).setLoading(true);

    final success = await ref
        .read(syncPlayProvider.notifier)
        .joinGroup(group.groupId ?? '', knownParticipants: group.participants?.toList());
    if (success && mounted) {
      // The group's own confirmation says "Joined"; saying it here as well
      // showed it twice.
      Navigator.of(context).pop();
    } else {
      if (mounted) {
        ref.read(syncPlayGroupsProvider.notifier).setLoading(false);
        FladderSnack.show(context.localized.syncPlayFailedToJoinGroup, context: context);
      }
    }
  }

  Future<void> _leaveGroup() async {
    await ref.read(syncPlayProvider.notifier).leaveGroup();
    if (mounted) {
      FladderSnack.show(context.localized.syncPlayLeftGroup, context: context);
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final syncPlayState = ref.watch(syncPlayProvider);
    final groupsState = ref.watch(syncPlayGroupsProvider);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (syncPlayState.isInGroup)
            _ActiveGroupView(state: syncPlayState, onLeave: _leaveGroup)
          else
            _GroupsView(groupsState: groupsState, onCreateGroup: _createGroup, onJoinGroup: _joinGroup),
        ],
      ),
    );
  }
}

/// The name a group made with one press gets: "Jente's group".
String syncPlayOwnGroupName(BuildContext context, WidgetRef ref) {
  final user = ref.read(userProvider)?.name.trim() ?? '';
  return user.isEmpty ? context.localized.syncPlayGroupFallback : context.localized.syncPlayUsersGroup(user);
}

/// The sheet's header, in the player's side panel and in the app's bottom
/// sheet alike: SyncPlay, and how many are in the group (or what a group is
/// for, outside one).
class SyncPlaySheetHeader extends ConsumerWidget {
  const SyncPlaySheetHeader({this.showClose = true, super.key});

  /// Off in the bottom sheet, which is closed its own way.
  final bool showClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inGroup = ref.watch(syncPlayProvider.select((s) => s.isInGroup));
    final count = ref.watch(syncPlayProvider.select((s) => s.participants.length));
    return PlayerSidePanelHeader(
      title: context.localized.syncPlay,
      subtitle: inGroup ? context.localized.syncPlayParticipants(count) : context.localized.syncPlayCreateGroupHint,
      showClose: showClose,
    );
  }
}

/// Outside a group: the groups there are, and one button to start your own.
class _GroupsView extends ConsumerWidget {
  const _GroupsView({required this.groupsState, required this.onCreateGroup, required this.onJoinGroup});

  final SyncPlayGroupsState groupsState;
  final VoidCallback onCreateGroup;
  final void Function(GroupInfoDto) onJoinGroup;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    if (groupsState.isLoading) {
      return const Center(
        child: Padding(padding: EdgeInsets.all(32), child: LookSpinner()),
      );
    }
    if (groupsState.error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(IconsaxPlusLinear.warning_2, size: 48, color: theme.colorScheme.error),
              const SizedBox(height: 16),
              Text(context.localized.syncPlayFailedToLoadGroups, style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              LookButton(
                role: LookRole.secondary,
                autofocus: true,
                height: _buttonHeight,
                onTap: () => ref.read(syncPlayGroupsProvider.notifier).loadGroups(),
                icon: const Icon(IconsaxPlusLinear.refresh, size: 18),
                child: Text(context.localized.retry, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ),
      );
    }

    final groups = groupsState.groups ?? const <GroupInfoDto>[];
    final userName = ref.watch(userProvider.select((user) => user?.name.trim() ?? ''));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (groups.isEmpty)
          // Kept to a single quiet line, so an empty sheet doesn't loom larger
          // than a sheet with something in it.
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
            child: Row(
              spacing: 12,
              children: [
                Icon(IconsaxPlusLinear.people, size: 22, color: theme.colorScheme.onSurfaceVariant),
                Expanded(
                  child: Text(
                    context.localized.syncPlayNoActiveGroups,
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          )
        else
          for (final (index, group) in groups.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _GroupListTile(group: group, onTap: () => onJoinGroup(group), autofocus: index == 0),
            ),
        const SizedBox(height: 14),
        LookButton(
          role: LookRole.secondary,
          // Where a remote starts when there is nothing to join.
          autofocus: groups.isEmpty,
          height: _buttonHeight,
          onTap: onCreateGroup,
          icon: const Icon(IconsaxPlusLinear.add, size: 20),
          child: Text(
            userName.isEmpty
                ? context.localized.syncPlayCreateGroupButton
                : context.localized.syncPlayCreateUsersGroup(userName),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class _ActiveGroupView extends ConsumerWidget {
  const _ActiveGroupView({required this.state, required this.onLeave});

  final SyncPlayState state;
  final VoidCallback onLeave;

  Future<void> _onResumePlayback(BuildContext context, WidgetRef ref) async {
    final ok = await ref.read(syncPlayProvider.notifier).rejoinPlayback();
    if (!context.mounted) {
      return;
    }
    if (!ok) {
      log(
        'unableToPlayMedia [_ActiveGroupView._onResumePlayback]: '
        'rejoinPlayback returned false',
      );
      FladderSnack.show(context.localized.unableToPlayMedia, context: context);
      return;
    }
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasActivePlayback = state.hasActivePlayback;
    final playerRouteOpen = ref.watch(isVideoPlayerRouteOpenProvider);
    final showResume = hasActivePlayback && !playerRouteOpen;
    final theme = Theme.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _GroupCard(state: state),
        if (showResume) ...[
          const SizedBox(height: 12),
          LookButton(
            role: LookRole.primary,
            autofocus: true,
            height: _buttonHeight,
            onTap: () => _onResumePlayback(context, ref),
            icon: const ChudderPlayIcon(size: 20),
            child: Text(context.localized.syncPlayResumePlayback, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
        // Only while nothing is playing in the group: that is when it helps.
        if (!hasActivePlayback)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
            child: Text(
              context.localized.syncPlayInstructions,
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        // Who is in it, without a heading: the header above already counts
        // them, and the count said twice read as two different things.
        const SizedBox(height: 16),
        _Participants(names: state.participants),
        _TimeOffsetControl(autofocus: !showResume),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(context.localized.syncPlayPauseOnDisconnect),
          value: ref.watch(syncPlaySettingsProvider.select((s) => s.pauseOnDisconnect)),
          onChanged: (value) => ref.read(syncPlaySettingsProvider.notifier).update(
                (s) => s.copyWith(pauseOnDisconnect: value),
              ),
        ),
        const SizedBox(height: 20),
        // The look's danger button: an outline with red words kept its red
        // under the focus fill and read as a plain button there. As wide as
        // its word, at the end: full width it was the loudest thing in a
        // sheet whose job is calm status, and outweighed Resume.
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: LookButton(
            role: LookRole.danger,
            onTap: onLeave,
            height: _buttonHeight,
            icon: const Icon(IconsaxPlusLinear.logout, size: 18),
            child: Text(context.localized.leave, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
      ],
    );
  }
}

/// The group's name, and its state as a dot and a word.
class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.state});

  final SyncPlayState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: _cardDecoration(context),
      child: Row(
        spacing: 12,
        children: [
          const _IconTile(size: 44, iconSize: 24),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  state.groupName ?? context.localized.syncPlayGroupFallback,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
                Row(
                  spacing: 6,
                  children: [
                    SyncPlayDot(color: state.groupState.dotColor(context)),
                    Text(
                      state.groupState.stateWord(context),
                      style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The people icon on a soft tile of the accent.
class _IconTile extends StatelessWidget {
  const _IconTile({required this.size, required this.iconSize});

  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // Round in the looks whose buttons are pills, the classic corner in
    // classic.
    final classic = ButtonLookData.of(context).look == ButtonLook.classic;
    // On a row spotlight has lit, the accent on its light fill all but
    // vanished: there the icon takes the row's dark ink.
    final lit = lookButtonLit(context);
    final ink = lit ? DefaultTextStyle.of(context).style.color ?? colors.onSurface : colors.primary;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: ink.withValues(alpha: lit ? 0.10 : 0.16),
        borderRadius: BorderRadius.circular(classic ? 12 : size / 2),
      ),
      child: Icon(IconsaxPlusLinear.people, size: iconSize, color: ink),
    );
  }
}

/// The section headings' inset: the sheet's own padding already sets the
/// content in from the edge.
const _labelPadding = EdgeInsets.fromLTRB(4, 16, 4, 6);

/// Every full-width button in the sheet.
const double _buttonHeight = 46;

/// What the sheet's cards stand on - the group card, a group to join, the
/// offset's readout: in classic a step up from the panel's own grey (the
/// panel is surfaceContainerHigh, and a card in that same grey vanished on
/// it); otherwise the look's see-through secondary fill, with glass's
/// hairline, so a card is a pane on the panel rather than an opaque slab.
Color _cardFill(BuildContext context) {
  final look = ButtonLookData.of(context);
  return look.look == ButtonLook.classic ? Theme.of(context).colorScheme.surfaceContainerHighest : look.secondaryFill;
}

BoxDecoration _cardDecoration(BuildContext context, {BorderRadius? radius}) {
  final look = ButtonLookData.of(context);
  final border = look.secondaryBorder;
  return BoxDecoration(
    color: _cardFill(context),
    borderRadius: radius ?? look.radiusFor(LookRole.tile),
    border: border == null ? null : Border.all(color: border),
  );
}

/// Who is in the group: a round initial each, the name under it.
class _Participants extends StatelessWidget {
  const _Participants({required this.names});

  final List<String> names;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // A colour per name rather than per place, so someone keeps theirs as
    // others come and go.
    final fills = [
      (colors.primaryContainer, colors.onPrimaryContainer),
      (colors.secondaryContainer, colors.onSecondaryContainer),
      (colors.tertiaryContainer, colors.onTertiaryContainer),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Wrap(
        spacing: 14,
        runSpacing: 10,
        children: [
          for (final name in names)
            SizedBox(
              width: 56,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: fills[name.hashCode.abs() % fills.length].$1,
                    foregroundColor: fills[name.hashCode.abs() % fills.length].$2,
                    child: Text(
                      name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase(),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(fontSize: 12.5),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Manual playback-offset (extra time offset) trim for SyncPlay. Lets a viewer
/// whose playback consistently sits ahead of / behind the group nudge back
/// into alignment. Persisted and applied live to the running session.
///
/// Steps rather than a slider: a nudge is a press or two either way, the same
/// by remote as by finger, and a slider held by a remote would move in steps
/// anyway.
class _TimeOffsetControl extends ConsumerWidget {
  const _TimeOffsetControl({this.autofocus = false});

  /// The slider's old resolution: forty steps across the range.
  static const step = 100;

  final bool autofocus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offsetMs = ref.watch(syncPlaySettingsProvider.select((s) => s.timeOffsetMs));
    final notifier = ref.read(syncPlaySettingsProvider.notifier);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final classic = ButtonLookData.of(context).look == ButtonLook.classic;
    // The steps are the look's secondary buttons; classic gives them the grey
    // of the readout between them so the three read as one control.
    Widget stepButton({
      required IconData icon,
      required String label,
      required VoidCallback onTap,
      bool autofocus = false,
    }) =>
        LookButton(
          role: LookRole.secondary,
          autofocus: autofocus,
          onTap: onTap,
          width: 48,
          height: 44,
          padding: EdgeInsets.zero,
          fill: classic ? _cardFill(context) : null,
          content: classic ? colors.onSurface : null,
          child: Icon(icon, size: 20, semanticLabel: label),
        );
    final value = context.localized.syncPlayTimeOffsetValue(offsetMs);

    // The buttons stay pressable at the ends of the range and at zero: one
    // that greys out under a remote drops its focus on the floor.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LookSectionLabel(
          context.localized.syncPlayTimeOffset,
          description: context.localized.syncPlayTimeOffsetDescription,
          padding: _labelPadding.copyWith(bottom: 10),
        ),
        // In by the most a lit spotlight button grows, so the steps at the
        // ends stay inside the sheet when landed on.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            spacing: 8,
            children: [
              stepButton(
                autofocus: autofocus,
                icon: IconsaxPlusLinear.minus,
                label: context.localized.syncPlayTimeOffsetEarlier,
                onTap: () => notifier.setTimeOffsetMs(offsetMs - _TimeOffsetControl.step),
              ),
              Expanded(
                child: Container(
                  height: 44,
                  alignment: Alignment.center,
                  decoration: _cardDecoration(context, radius: BorderRadius.circular(classic ? 12 : 22)),
                  child: Text(
                    offsetMs > 0 ? '+$value' : value,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: offsetMs == 0 ? colors.onSurfaceVariant : colors.primary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              stepButton(
                icon: IconsaxPlusLinear.add,
                label: context.localized.syncPlayTimeOffsetLater,
                onTap: () => notifier.setTimeOffsetMs(offsetMs + _TimeOffsetControl.step),
              ),
              LookButton(
                role: LookRole.plain,
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                onTap: () => notifier.setTimeOffsetMs(0),
                child: Text(context.localized.syncPlayReset),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _GroupListTile extends StatelessWidget {
  final GroupInfoDto group;
  final VoidCallback onTap;
  final bool autofocus;

  const _GroupListTile({required this.group, required this.onTap, this.autofocus = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final look = ButtonLookData.of(context);
    // A card of a row, on the same fill as the sheet's other cards, and its
    // focus mark - a list tile had none a remote could see.
    return LookButton(
      role: LookRole.row,
      autofocus: autofocus,
      onTap: onTap,
      height: null,
      fill: _cardFill(context),
      border: look.secondaryBorder,
      radius: look.radiusFor(LookRole.tile),
      padding: const EdgeInsets.fromLTRB(12, 12, 16, 12),
      child: Row(
        spacing: 16,
        children: [
          const _IconTile(size: 40, iconSize: 22),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  group.groupName ?? context.localized.syncPlayUnnamedGroup,
                  style: TextStyle(
                    fontSize: theme.textTheme.bodyLarge?.fontSize,
                    height: theme.textTheme.bodyLarge?.height,
                    fontWeight: FontWeight.w400,
                  ),
                ),
                Text(
                  (group.participants == null || group.participants!.isEmpty)
                      ? context.localized.syncPlayParticipants(0)
                      : group.participants!.join(', '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: theme.textTheme.bodySmall?.height,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
          const Icon(IconsaxPlusLinear.arrow_right_3),
        ],
      ),
    );
  }
}
