import 'dart:async';

import 'package:clock/clock.dart';
import 'package:logging/logging.dart';

import 'package:chudder/providers/remote_control/remote_commands.dart';

final _log = Logger('RemoteControl');

/// What carrying out a remote command takes from the app. The app's own
/// actions in production; a recording fake in the tests.
abstract class RemoteControlActions {
  /// Other apps may control this one: not incognito, and the setting that
  /// lets them on. Otherwise it takes no commands at all.
  bool get controllable;

  /// The app lock is up: nothing new starts until it is unlocked.
  bool get locked;

  /// This app is in a SyncPlay group, whose queue and transport are shared.
  bool get inSyncPlayGroup;

  /// Something plays (or is paused) here.
  bool get hasPlayback;

  /// Asks the person here whether [play] may change the group: play it,
  /// leaving the group, or queue it for everyone. True to go ahead.
  Future<bool> confirmInGroup(RemotePlay play);

  Future<void> leaveGroup();

  /// Plays [play] now, in place of what plays.
  Future<void> playNow(RemotePlay play);

  /// Calls off a play that is still on its way to the player.
  void callOffStart();

  /// Queues [play] after what plays ([RemotePlayMode.next]) or at the end.
  Future<void> queue(RemotePlay play);

  Future<void> playstate(RemotePlaystateCommand command);

  Future<void> general(RemoteGeneralCommand command);
}

/// Carries out what other Jellyfin apps ask of this one, minding what the
/// person here has going on: a device not controllable (incognito, or the
/// setting off) takes nothing, the app lock holds a
/// new playback until it is unlocked, and a SyncPlay group is not taken over
/// without asking.
class RemoteControlDispatcher {
  RemoteControlDispatcher(this.actions);

  final RemoteControlActions actions;

  /// A play that came in while the app was locked; the latest one wins.
  RemotePlay? _held;
  DateTime? _heldAt;

  /// How long a play waits for the unlock. Whoever sent it has given up by
  /// then, and one held on started by itself hours later.
  static const _holdFor = Duration(minutes: 1);

  /// A question about the group is up: another play waits for its answer
  /// in [_afterAsking] rather than stacking a second dialog.
  bool _asking = false;

  /// The latest play that came in while the group question was up. Run once
  /// the person said yes - the group was left or the first play queued, and
  /// this one is what the other app wants now; dropped with a no, which
  /// turned the other app's plays down for the group.
  RemotePlay? _afterAsking;

  Future<void> handle(RemoteCommand command) async {
    if (!actions.controllable) {
      _log.info('Ignored a remote ${command.runtimeType}: not controllable');
      return;
    }
    switch (command) {
      case RemotePlay play:
        if (actions.locked) {
          _log.info('Remote play held until the app is unlocked');
          _held = play;
          _heldAt = clock.now();
          return;
        }
        await _play(play);
      case RemotePlaystateCommand state:
        if (state.command == RemotePlaystate.stop) {
          _held = null;
          _afterAsking = null;
          actions.callOffStart();
        }
        // Only what already plays; with the lock up that is still the
        // person's own film, and pausing it hides nothing.
        if (!actions.hasPlayback) return;
        await actions.playstate(state);
      case RemoteGeneralCommand general:
        await actions.general(general);
    }
  }

  /// The app lock went down: a play held meanwhile starts now.
  Future<void> unlocked() async {
    final held = _held;
    _held = null;
    if (held == null || !actions.controllable) return;
    if (clock.now().difference(_heldAt!) > _holdFor) {
      _log.info('Remote play held too long to start by itself now');
      return;
    }
    await _play(held);
  }

  Future<void> _play(RemotePlay play) async {
    // Queued with nothing playing is the same as played.
    final queues = play.queues && actions.hasPlayback;
    if (actions.inSyncPlayGroup) {
      if (_asking) {
        _log.info('Remote play waits for the answer about the SyncPlay group');
        _afterAsking = play;
        return;
      }
      _asking = true;
      final bool confirmed;
      try {
        confirmed = await actions.confirmInGroup(play);
      } finally {
        _asking = false;
      }
      if (!confirmed) {
        _log.info('Remote play declined: it would change the SyncPlay group');
        if (_afterAsking != null) _log.info('Remote play sent meanwhile declined with it');
        _afterAsking = null;
        return;
      }
      // Queued for the whole group; played, the group is left first.
      if (!queues) await actions.leaveGroup();
    }
    await (queues ? actions.queue(play) : actions.playNow(play));
    final next = _afterAsking;
    _afterAsking = null;
    if (next != null && actions.controllable) await _play(next);
  }
}
