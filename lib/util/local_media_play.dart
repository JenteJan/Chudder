import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/local_media/local_media_entry.dart';
import 'package:chudder/models/playback/local_playback_model.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/full_screen_helpers/full_screen_wrapper.dart';

/// Plays a local file the way a library item plays: the full player, from
/// where it was left unless [fromStart].
Future<void> playLocalMedia(BuildContext context, WidgetRef ref, LocalMediaEntry entry, {bool fromStart = false}) async {
  if (!File(entry.path).existsSync()) {
    FladderSnack.show(context.localized.localFilesMissing, context: context);
    return;
  }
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

  final helper = ref.read(localPlaybackHelper);
  final model = await helper.build(entry);
  if (!context.mounted) return;
  final start = fromStart ? Duration.zero : await model.startDuration() ?? Duration.zero;

  final loaded = await ref.read(videoPlayerProvider.notifier).loadPlaybackItem(model, start, openFullScreen: true);
  if (!context.mounted) return;
  if (!loaded) {
    FladderSnack.show(context.localized.errorOpeningMedia, context: context);
    return;
  }
  unawaited(helper.fillTracks(model));
  await ref.read(videoPlayerProvider).openPlayer(context);
  if (context.mounted && AdaptiveLayout.of(context).isDesktop && defaultTargetPlatform != TargetPlatform.macOS) {
    fullScreenHelper.closeFullScreen(ref);
  }
}
