// Another Jellyfin app asks this one to play or do something: a device not
// controllable (incognito, or "Let other apps control this device" off) takes
// nothing, the app lock holds a new playback until it is unlocked, and a
// SyncPlay group is not taken over without asking.

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/remote_control/remote_commands.dart';
import 'package:chudder/providers/remote_control/remote_control_dispatcher.dart';

class _Actions implements RemoteControlActions {
  @override
  bool controllable = true;
  @override
  bool locked = false;
  @override
  bool inSyncPlayGroup = false;
  @override
  bool hasPlayback = false;

  /// The answer to the group question.
  bool confirms = true;
  final done = <String>[];

  /// When set, the group question stays up until this completes.
  Completer<void>? answering;

  @override
  Future<bool> confirmInGroup(RemotePlay play) async {
    done.add('asked ${play.queues ? 'queue' : 'play'}');
    await answering?.future;
    return confirms;
  }

  @override
  Future<void> leaveGroup() async {
    done.add('left group');
    inSyncPlayGroup = false;
  }

  @override
  Future<void> playNow(RemotePlay play) async => done.add('play ${play.itemIds.join(',')}');

  @override
  void callOffStart() => done.add('called off');

  @override
  Future<void> queue(RemotePlay play) async => done.add('queue ${play.mode.name} ${play.itemIds.join(',')}');

  @override
  Future<void> playstate(RemotePlaystateCommand command) async => done.add(command.command.name);

  @override
  Future<void> general(RemoteGeneralCommand command) async => done.add(command.name.value!);
}

RemotePlay _play(String id, {RemotePlayMode mode = RemotePlayMode.now}) => RemotePlay(mode: mode, itemIds: [id]);

void main() {
  late _Actions actions;
  late RemoteControlDispatcher dispatcher;

  setUp(() {
    actions = _Actions();
    dispatcher = RemoteControlDispatcher(actions);
  });

  test('plays, queues and carries out commands', () async {
    await dispatcher.handle(_play('film'));
    actions.hasPlayback = true;
    await dispatcher.handle(_play('ep', mode: RemotePlayMode.next));
    await dispatcher.handle(const RemotePlaystateCommand(RemotePlaystate.pause));
    await dispatcher.handle(const RemoteGeneralCommand(GeneralCommandType.setvolume, {'Volume': '20'}));
    expect(actions.done, ['play film', 'queue next ep', 'pause', 'SetVolume']);
  });

  test('queued with nothing playing is played', () async {
    await dispatcher.handle(_play('ep', mode: RemotePlayMode.last));
    expect(actions.done, ['play ep']);
  });

  test('a stop with nothing playing only calls off what is on its way', () async {
    await dispatcher.handle(const RemotePlaystateCommand(RemotePlaystate.stop));
    expect(actions.done, ['called off'], reason: 'a play still on its way, not a stop');
  });

  test('not controllable takes nothing at all', () async {
    actions
      ..controllable = false
      ..hasPlayback = true;
    await dispatcher.handle(_play('film'));
    await dispatcher.handle(const RemotePlaystateCommand(RemotePlaystate.pause));
    await dispatcher.handle(const RemoteGeneralCommand(GeneralCommandType.displaymessage));
    expect(actions.done, isEmpty);
  });

  group('locked', () {
    test('a play waits for the unlock, the latest one', () async {
      actions.locked = true;
      await dispatcher.handle(_play('first'));
      await dispatcher.handle(_play('second'));
      expect(actions.done, isEmpty);

      actions.locked = false;
      await dispatcher.unlocked();
      expect(actions.done, ['play second']);

      await dispatcher.unlocked();
      expect(actions.done, ['play second'], reason: 'held once, played once');
    });

    test('a held play is dropped when control is switched off before the unlock', () async {
      actions.locked = true;
      await dispatcher.handle(_play('film'));
      actions
        ..locked = false
        ..controllable = false;
      await dispatcher.unlocked();
      expect(actions.done, isEmpty);
    });

    test('a stop from the other app drops the held play', () async {
      actions.locked = true;
      await dispatcher.handle(_play('film'));
      await dispatcher.handle(const RemotePlaystateCommand(RemotePlaystate.stop));
      actions.locked = false;
      await dispatcher.unlocked();
      expect(actions.done, ['called off']);
    });

    test('a play held for long does not start by itself hours later', () async {
      var now = DateTime(2026, 12, 27, 20);
      await withClock(Clock(() => now), () async {
        actions.locked = true;
        await dispatcher.handle(_play('film'));
        now = now.add(const Duration(minutes: 5));
        actions.locked = false;
        await dispatcher.unlocked();
      });
      expect(actions.done, isEmpty);
    });

    test('what already plays can still be paused', () async {
      actions
        ..locked = true
        ..hasPlayback = true;
      await dispatcher.handle(const RemotePlaystateCommand(RemotePlaystate.pause));
      expect(actions.done, ['pause']);
    });
  });

  group('in a SyncPlay group', () {
    setUp(
      () => actions
        ..inSyncPlayGroup = true
        ..hasPlayback = true,
    );

    test('playing asks first, and leaves the group only when told to', () async {
      await dispatcher.handle(_play('film'));
      expect(actions.done, ['asked play', 'left group', 'play film']);
    });

    test('declined: the group plays on, untouched', () async {
      actions.confirms = false;
      await dispatcher.handle(_play('film'));
      expect(actions.done, ['asked play']);
    });

    test('queueing asks too, and goes into the group\'s queue without leaving it', () async {
      await dispatcher.handle(_play('ep', mode: RemotePlayMode.next));
      expect(actions.done, ['asked queue', 'queue next ep']);
    });

    test('a play sent while the question is up is not lost: the latest runs once the answer is yes', () async {
      final answer = actions.answering = Completer<void>();
      final first = dispatcher.handle(_play('film'));
      await dispatcher.handle(_play('second'));
      await dispatcher.handle(_play('third'));
      expect(actions.done, ['asked play'], reason: 'one dialog, not three');
      answer.complete();
      await first;
      expect(actions.done, ['asked play', 'left group', 'play film', 'play third']);
    });

    test('a no turns down the plays sent while it was asked as well', () async {
      final answer = actions.answering = Completer<void>();
      actions.confirms = false;
      final first = dispatcher.handle(_play('film'));
      await dispatcher.handle(_play('second'));
      answer.complete();
      await first;
      expect(actions.done, ['asked play']);
    });

    test('a held play asks as well once unlocked', () async {
      actions.locked = true;
      await dispatcher.handle(_play('film'));
      actions.locked = false;
      await dispatcher.unlocked();
      expect(actions.done, ['asked play', 'left group', 'play film']);
    });
  });
}
