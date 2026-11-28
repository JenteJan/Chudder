import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/syncplay/syncplay_models.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/util/localization_helper.dart';

/// How a [SyncPlayGroupState] is shown: its dot and its word.
extension SyncPlayGroupStateExtension on SyncPlayGroupState {
  /// The state dot beside the SyncPlay icon: green playing, amber paused,
  /// blue waiting. Fixed hues rather than the scheme's roles, because the
  /// three have to tell apart at a glance on any picture and in any accent -
  /// primary, secondary and tertiary are often all shades of the one colour.
  /// The light shades read on the dark player; a light theme gets deeper ones.
  Color dotColor(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return switch (this) {
      SyncPlayGroupState.playing => dark ? Colors.greenAccent.shade200 : Colors.green.shade700,
      SyncPlayGroupState.paused => dark ? Colors.orange.shade200 : Colors.orange.shade800,
      SyncPlayGroupState.waiting => dark ? Colors.blue.shade200 : Colors.blue.shade700,
      SyncPlayGroupState.idle => Theme.of(context).colorScheme.onSurfaceVariant,
    };
  }

  /// The state in a word, for the group card in the sheet.
  String stateWord(BuildContext context) => switch (this) {
    SyncPlayGroupState.idle => context.localized.syncPlayStateIdle,
    SyncPlayGroupState.waiting => context.localized.syncPlayWordWaiting,
    SyncPlayGroupState.paused => context.localized.syncPlayStatePaused,
    SyncPlayGroupState.playing => context.localized.syncPlayStatePlaying,
  };
}

/// The one word for a command on its way to the group.
extension SyncPlayCommandLabelExtension on SyncPlayCommand {
  String syncPlayWord(BuildContext context) => switch (this) {
    SyncPlayCommand.pause => context.localized.syncPlayCommandPausing,
    // Asking the group to play is answered by everyone getting ready
    // first; until they have, what is happening is waiting.
    SyncPlayCommand.unpause => context.localized.syncPlayWordWaiting,
    SyncPlayCommand.seek => context.localized.syncPlayCommandSeeking,
    SyncPlayCommand.stop => context.localized.syncPlayCommandStopping,
  };
}

/// Extension for correction strategy UI mapping.
extension SyncCorrectionStrategyExtension on SyncCorrectionStrategy {
  /// The word for a correction under way. The strategies are the server's
  /// names for them and were once shown as they are ("SpeedToSync"), which
  /// said nothing to anyone watching.
  String label(BuildContext context) {
    return switch (this) {
      SyncCorrectionStrategy.none => context.localized.syncPlayCommandSyncing,
      SyncCorrectionStrategy.speedToSync => context.localized.syncPlayWordCatchingUp,
      SyncCorrectionStrategy.skipToSync => context.localized.syncPlayWordJumping,
    };
  }
}

/// Everything the SyncPlay button and the hidden-controls line say, read in
/// one place so the two always say the same thing.
class SyncPlayStatus {
  const SyncPlayStatus({
    required this.inGroup,
    this.groupState = SyncPlayGroupState.idle,
    this.command,
    this.strategy = SyncCorrectionStrategy.none,
    this.switching = false,
  });

  /// The status as the providers have it, watched.
  factory SyncPlayStatus.watch(WidgetRef ref) {
    final processing = ref.watch(syncPlayProvider.select((s) => s.isProcessingCommand));
    final command = ref.watch(syncPlayProvider.select((s) => s.processingCommandType));
    return SyncPlayStatus(
      inGroup: ref.watch(isSyncPlayActiveProvider),
      groupState: ref.watch(syncPlayGroupStateProvider),
      command: processing ? command : null,
      strategy: ref.watch(syncCorrectionStrategyProvider),
      switching: ref.watch(syncPlayStartPlaybackInProgressProvider),
    );
  }

  final bool inGroup;
  final SyncPlayGroupState groupState;

  /// The command on its way, if one is.
  final SyncPlayCommand? command;
  final SyncCorrectionStrategy strategy;

  /// Moving the group to another item.
  final bool switching;

  /// Something is on its way: a command, a correction, another item. Shown
  /// with a spinner in place of the icon.
  bool get busy => inGroup && (switching || command != null || strategy != SyncCorrectionStrategy.none);

  /// The one word, or nothing when there is nothing to say - outside a group,
  /// and while the group simply plays along.
  String? word(BuildContext context) {
    if (!inGroup) return null;
    if (switching) return context.localized.syncPlayWordSwitching;
    final command = this.command;
    if (command != null) return command.syncPlayWord(context);
    if (strategy != SyncCorrectionStrategy.none) return strategy.label(context);
    return switch (groupState) {
      SyncPlayGroupState.paused => context.localized.syncPlayStatePaused,
      SyncPlayGroupState.waiting => context.localized.syncPlayWordWaiting,
      SyncPlayGroupState.playing || SyncPlayGroupState.idle => null,
    };
  }
}
