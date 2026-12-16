import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/syncplay/syncplay_group_gone.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_session_record.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/util/duration_extensions.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/syncplay/syncplay_group_sheet.dart';

/// Puts every SyncPlay session offer to the person - the one found when the
/// app starts ([SyncPlay.launchOffer]) and the one after a dropped connection
/// ended the group - as the same question, answered with a remote as well as
/// a pointer. Looks for the launch offer once per run of the app.
class SyncPlaySessionOfferHost extends ConsumerStatefulWidget {
  const SyncPlaySessionOfferHost({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<SyncPlaySessionOfferHost> createState() => _SyncPlaySessionOfferHostState();

  /// Look for the launch offer again, as on a fresh start: for the tests.
  @visibleForTesting
  static void debugLookAgainAtLaunch() => _SyncPlaySessionOfferHostState._launchLooked = false;
}

class _SyncPlaySessionOfferHostState extends ConsumerState<SyncPlaySessionOfferHost> {
  static bool _launchLooked = false;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    if (_launchLooked) return;
    _launchLooked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final offer = await ref.read(syncPlayProvider.notifier).launchOffer();
      if (offer == null || !mounted) return;
      // An offer from a drop in the meantime is the newer one.
      ref.read(syncPlaySessionOfferProvider.notifier).state ??= offer;
    });
  }

  Future<void> _ask(SyncPlaySessionOffer offer) async {
    if (_asking) return;
    _asking = true;
    try {
      await askSyncPlaySessionOffer(context, ref, offer);
    } finally {
      _asking = false;
      if (mounted && identical(ref.read(syncPlaySessionOfferProvider), offer)) {
        ref.read(syncPlaySessionOfferProvider.notifier).state = null;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(syncPlaySessionOfferProvider, (_, offer) {
      if (offer != null) unawaited(_ask(offer));
    });
    return widget.child;
  }
}

/// Where the item would start again: where this player is, if it still plays
/// it on its own, or else where the group was.
Duration _startAgainAt(WidgetRef ref, SyncPlaySessionRecord record) {
  final playing = ref.read(playBackModel)?.item.id == record.itemId;
  return playing ? ref.read(mediaPlaybackProvider).position : record.position;
}

/// Put [offer] to the person and carry out the answer. Turned down, the
/// record is dropped and not offered again.
///
/// [play] hands the item to the new group; by default the way any item is
/// played while in a group.
Future<void> askSyncPlaySessionOffer(
  BuildContext context,
  WidgetRef ref,
  SyncPlaySessionOffer offer, {
  Future<void> Function(ItemBaseModel item, Duration at)? play,
}) async {
  final sync = ref.read(syncPlayProvider.notifier);
  final record = offer.record;
  final localized = context.localized;
  switch (offer.kind) {
    case SyncPlaySessionOfferKind.rejoin:
      var failed = false;
      final accepted = await showLookConfirm(
        context,
        icon: const Icon(IconsaxPlusLinear.people),
        title: localized.syncPlayRejoinTitle(record.groupName ?? localized.syncPlayGroupFallback),
        message: localized.syncPlayRejoinMessage,
        confirmLabel: localized.syncPlayRejoin,
        onConfirm: (_) async {
          await sync.connect();
          failed = !await sync.joinGroup(record.groupId);
        },
      );
      if (!accepted) return sync.forgetSession();
      if (failed) FladderSnack.show(localized.syncPlayFailedToJoinGroup);
    case SyncPlaySessionOfferKind.startAgain:
      final itemId = record.itemId;
      if (itemId == null) return;
      final item = await sync.fetchItem(itemId);
      if (item == null || !context.mounted) return;
      final at = _startAgainAt(ref, record);
      final groupName = syncPlayOwnGroupName(context, ref);
      var started = false;
      final accepted = await showLookConfirm(
        context,
        icon: const Icon(IconsaxPlusLinear.people),
        title: offer.reason == SyncPlayGroupGone.connectionLost
            ? syncPlayGroupGoneMessage(localized, SyncPlayGroupGone.connectionLost)
            : localized.syncPlayGroupEnded(record.groupName ?? localized.syncPlayGroupFallback),
        message: localized.syncPlayStartAgainMessage(record.itemName ?? item.title, at.readAbleDuration),
        confirmLabel: localized.syncPlayStartAgain,
        onConfirm: (_) async {
          await sync.connect();
          started = await sync.startGroup(groupName) != null;
        },
      );
      if (!accepted) return sync.forgetSession();
      if (!started) {
        FladderSnack.show(localized.syncPlayFailedToCreateGroup);
        return;
      }
      if (!context.mounted) return;
      // Through the one way into a group's playback, as if played from its
      // page: the group is handed the item at that position - where this
      // player is by now, if it played on while the question was up.
      final from = _startAgainAt(ref, record);
      await (play?.call(item, from) ?? item.play(context, ref, startPosition: from));
  }
}
