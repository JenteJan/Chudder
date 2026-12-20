import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';

/// Whether a player session is open: the player page up, or what it played
/// still going in the minimized player. Only a player closed for good - the
/// playback disposed and no page over it - ends it; the stops between items
/// leave both alone.
final playerSessionOpenProvider = Provider<bool>((ref) {
  final routeOpen = ref.watch(isVideoPlayerRouteOpenProvider);
  final playback = ref.watch(mediaPlaybackProvider.select((value) => value.state));
  return routeOpen || playback != VideoPlayerState.disposed;
});

/// The one owner of the rate the player asks of the screen (the TV's display
/// mode, a phone's layer hint; see [FrameRateRequest]): held for as long as
/// the player session is open, given back at once when it ends or the app
/// leaves the screen, and asked for again when the app is back to a session
/// still open.
final screenRateSessionProvider = Provider<ScreenRateSession>((ref) {
  final session = ScreenRateSession(
    release: LibMPV.releaseScreenRate,
    away: LibMPV.screenRateAway,
    back: LibMPV.screenRateBack,
  );
  ref.listen(playerSessionOpenProvider, (_, open) => session.sessionOpen(open));
  final lifecycle = AppLifecycleListener(onStateChange: session.lifecycle);
  ref.onDispose(lifecycle.dispose);
  return session;
});

class ScreenRateSession {
  ScreenRateSession({
    required Future<void> Function() release,
    required Future<void> Function() away,
    required Future<void> Function() back,
  }) : _release = release,
       _away = away,
       _back = back;

  final Future<void> Function() _release;
  final Future<void> Function() _away;
  final Future<void> Function() _back;

  /// The player session opened or ended.
  void sessionOpen(bool open) {
    if (!open) unawaited(_release());
  }

  /// Hidden or paused is out of sight: home, another app, the screen off.
  /// Inactive is not - an overlay over a playing film, or merely the moment
  /// before hidden - and must not cost it a black moment.
  void lifecycle(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        unawaited(_away());
      case AppLifecycleState.resumed:
        unawaited(_back());
      case AppLifecycleState.inactive:
        break;
    }
  }
}
