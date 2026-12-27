import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/local_media/local_media_entry.dart';
import 'package:chudder/models/playback/local_playback_model.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/local_file_access.dart';
import 'package:chudder/util/action_site.dart';

/// Plays a local file the way a library item plays: the full player, from
/// where it was left unless [fromStart].
Future<void> playLocalMedia(BuildContext context, WidgetRef ref, LocalMediaEntry entry, {bool fromStart = false}) async {
  // On whether or not the list it was started from is still there: what
  // follows goes through the app's container and the root navigator.
  final site = ActionSite.of(context);
  if (!await loadLocalMedia(site, entry, fromStart: fromStart)) return;
  await showLocalMediaPlayer(site);
}

/// The first half of [playLocalMedia]: [entry] loaded into the player, in
/// place of whatever played. False, with a snack saying why, when it is not.
///
/// Split from [showLocalMediaPlayer] so a caller can hand files over one
/// after another (see ExternalOpenHost): a load is short, while showing the
/// player lasts until the player is left.
Future<bool> loadLocalMedia(ActionSite site, LocalMediaEntry entry, {bool fromStart = false}) async {
  // A group plays what the server can hand every member, and a cast device
  // cannot reach a file on this one.
  if (site.read(isSyncPlayActiveProvider)) {
    site.snack(site.l10n.localFilesNoSyncPlay);
    return false;
  }
  if (site.read(videoPlayerProvider).isCasting) {
    site.snack(site.l10n.localFilesNoCasting);
    return false;
  }

  final helper = site.read(localPlaybackHelper);
  // Opened before it is looked for: on a sandboxed Mac a file from an
  // earlier launch is out of sight until its bookmark lets the app back in.
  final model = await helper.build(entry);
  final failure = await helper.readFailure(model);
  if (failure == LocalReadFailure.missing || failure == LocalReadFailure.noAccess) {
    await helper.release(model);
    site.snack(failure == LocalReadFailure.missing ? site.l10n.localFilesMissing : site.l10n.localFilesNoAccess);
    return false;
  }
  final start = fromStart ? Duration.zero : await model.startDuration() ?? Duration.zero;

  // As any other start: by the player settings as they are now.
  if (site.read(playBackModel) == null) await site.read(videoPlayerProvider.notifier).init();
  final loaded = await site.read(videoPlayerProvider.notifier).loadPlaybackItem(model, start, openFullScreen: true);
  if (!loaded) {
    // Never taken up by the player, which would let go of it as it stops.
    if (site.read(playBackModel) != model) await helper.release(model);
    site.snack(site.l10n.errorOpeningMedia);
    return false;
  }
  unawaited(helper.fillTracks(model));
  return true;
}

/// The second half of [playLocalMedia]: the full player, opened for what was
/// just loaded, and what follows once it is left.
///
/// With the player already open - a file handed over while another played -
/// the new one simply plays there, and leaving it stays with whoever opened
/// the player: leaving full screen here would take the open player out of it.
Future<void> showLocalMediaPlayer(ActionSite site) async {
  if (site.read(isVideoPlayerRouteOpenProvider)) return;
  await site.read(videoPlayerProvider).openPlayer(site.navigator.context);
  await site.playerLeft();
}
