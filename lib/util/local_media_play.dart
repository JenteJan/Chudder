import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/local_media/local_media_entry.dart';
import 'package:chudder/models/playback/local_playback_model.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/util/local_file_access.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/action_site.dart';

/// Plays a local file the way a library item plays: the full player, from
/// where it was left unless [fromStart].
Future<void> playLocalMedia(BuildContext context, WidgetRef ref, LocalMediaEntry entry, {bool fromStart = false}) async {
  // A group plays what the server can hand every member, and a cast device
  // cannot reach a file on this one.
  if (ref.read(isSyncPlayActiveProvider)) {
    FladderSnack.show(context.localized.localFilesNoSyncPlay, context: context);
    return;
  }
  if (ref.read(videoPlayerProvider).isCasting) {
    FladderSnack.show(context.localized.localFilesNoCasting, context: context);
    return;
  }

  final site = ActionSite.of(context);
  final helper = site.read(localPlaybackHelper);
  // Opened before it is looked for: on a sandboxed Mac a file from an
  // earlier launch is out of sight until its bookmark lets the app back in.
  final model = await helper.build(entry);
  final failure = await helper.readFailure(model);
  if (failure == LocalReadFailure.missing || failure == LocalReadFailure.noAccess) {
    await helper.release(model);
    site.snack(failure == LocalReadFailure.missing ? site.l10n.localFilesMissing : site.l10n.localFilesNoAccess);
    return;
  }
  final start = fromStart ? Duration.zero : await model.startDuration() ?? Duration.zero;

  // On whether or not the list it was started from is still there: what
  // follows goes through the app's container and the root navigator.
  final loaded = await site.read(videoPlayerProvider.notifier).loadPlaybackItem(model, start, openFullScreen: true);
  if (!loaded) {
    // Never taken up by the player, which would let go of it as it stops.
    if (site.read(playBackModel) != model) await helper.release(model);
    site.snack(site.l10n.errorOpeningMedia);
    return;
  }
  unawaited(helper.fillTracks(model));
  await site.read(videoPlayerProvider).openPlayer(site.navigator.context);
  await site.playerLeft();
}
