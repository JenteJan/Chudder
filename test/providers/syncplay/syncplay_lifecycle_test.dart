import 'package:chudder/models/syncplay/syncplay_models.dart';
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/providers/syncplay/handlers/syncplay_message_handler.dart';
import 'package:chudder/providers/syncplay/syncplay_group_gone.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

// We deliberately avoid spinning up the full SyncPlayController here:
// it depends on a Riverpod Ref + Chopper + WebSocket. Instead we cover the
// state-flag invariants that downstream tests rely on.
//
// Lifecycle reset is verified through the controller via integration tests
// gated behind a manual test plan (see docs/syncplay-implementation.md
// "Regression scenarios"). The unit-level coverage here proves that
// SyncPlayState resets cleanly via copyWith — the controller's leaveGroup
// path uses the same pattern.

void main() {
  group('SyncPlayState lifecycle reset', () {
    test('copyWith clears all in-flight playback flags', () {
      final mid = SyncPlayState(
        isInGroup: true,
        groupId: 'g1',
        groupName: 'movie night',
        groupState: SyncPlayGroupState.playing,
        playingItemId: 'item-1',
        playlistItemId: 'plist-1',
        positionTicks: 1234,
        startPlaybackInProgress: true,
        startingPlaylistItemId: 'plist-1',
        isProcessingCommand: true,
        processingCommandType: SyncPlayCommand.unpause,
      );

      final cleared = mid.copyWith(
        isInGroup: false,
        groupId: null,
        groupName: null,
        groupState: SyncPlayGroupState.idle,
        participants: const [],
        isProcessingCommand: false,
        processingCommandType: null,
        positionTicks: 0,
        playingItemId: null,
        playlistItemId: null,
        startPlaybackInProgress: false,
        startingPlaylistItemId: null,
      );

      expect(cleared.isInGroup, isFalse);
      expect(cleared.groupId, isNull);
      expect(cleared.startPlaybackInProgress, isFalse);
      expect(cleared.startingPlaylistItemId, isNull);
      expect(cleared.processingCommandType, isNull);
      expect(cleared.playingItemId, isNull);
    });
  });

  group('SyncPlayMessageHandler Waiting state', () {
    test('Buffer reason invokes a local pause callback before reporting ready', () async {
      var readyCalls = 0;
      var pauseCalls = 0;
      final handler = SyncPlayMessageHandler(
        onStateUpdate: (_) {},
        reportReady: () async {
          readyCalls++;
        },
        startPlayback: (id, ticks) async {},
        isBuffering: () => false,
        getContext: () => null,
        onGroupJoined: () {},
        onGroupJoinFailed: () {},
        onLocalPauseForBuffer: () async {
          pauseCalls++;
        },
      );

      handler.handleGroupUpdate(<String, dynamic>{
        'Type': 'StateUpdate',
        'Data': <String, dynamic>{
          'State': 'Waiting',
          'Reason': 'Buffer',
          'PositionTicks': 0,
        },
      }, SyncPlayState(isInGroup: true));

      await Future<void>.delayed(const Duration(milliseconds: 5));

      expect(pauseCalls, 1, reason: 'should pause locally on Buffer reason');
      expect(readyCalls, 1, reason: 'should still report ready after pausing');
    });

    // A Seek makes the server tell everyone the group waits. A Ready sent on
    // that names the place being left; refused, it costs the group another
    // Seek. The end of the Seek says Ready itself.
    test('no Ready on a group wait while a Seek is being carried out', () async {
      var readyCalls = 0;
      var pauseCalls = 0;
      final handler = SyncPlayMessageHandler(
        onStateUpdate: (_) {},
        reportReady: () async {
          readyCalls++;
        },
        startPlayback: (id, ticks) async {},
        isBuffering: () => false,
        getContext: () => null,
        onGroupJoined: () {},
        onGroupJoinFailed: () {},
        isSeeking: () => true,
        onLocalPauseForBuffer: () async {
          pauseCalls++;
        },
      );

      handler.handleGroupUpdate(<String, dynamic>{
        'Type': 'StateUpdate',
        'Data': <String, dynamic>{'State': 'Waiting', 'Reason': 'Buffer'},
      }, SyncPlayState(isInGroup: true));

      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(readyCalls, 0);
      expect(pauseCalls, 0);
    });

    // The server sends no Pause command to a group that is waiting; this is
    // all it says until the wait is over.
    test('a pause by someone during a wait pauses here too, without a Ready', () async {
      var readyCalls = 0;
      var pauseCalls = 0;
      final handler = SyncPlayMessageHandler(
        onStateUpdate: (_) {},
        reportReady: () async {
          readyCalls++;
        },
        startPlayback: (id, ticks) async {},
        isBuffering: () => false,
        getContext: () => null,
        onGroupJoined: () {},
        onGroupJoinFailed: () {},
        onLocalPauseForBuffer: () async {
          pauseCalls++;
        },
      );

      handler.handleGroupUpdate(<String, dynamic>{
        'Type': 'StateUpdate',
        'Data': <String, dynamic>{'State': 'Waiting', 'Reason': 'Pause'},
      }, SyncPlayState(isInGroup: true));

      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(pauseCalls, 1);
      expect(readyCalls, 0);
    });

    test('Unpause reason does not invoke local pause', () async {
      var pauseCalls = 0;
      final handler = SyncPlayMessageHandler(
        onStateUpdate: (_) {},
        reportReady: () async {},
        startPlayback: (id, ticks) async {},
        isBuffering: () => false,
        getContext: () => null,
        onGroupJoined: () {},
        onGroupJoinFailed: () {},
        onLocalPauseForBuffer: () async {
          pauseCalls++;
        },
      );

      handler.handleGroupUpdate(<String, dynamic>{
        'Type': 'StateUpdate',
        'Data': <String, dynamic>{
          'State': 'Waiting',
          'Reason': 'Unpause',
          'PositionTicks': 0,
        },
      }, SyncPlayState(isInGroup: true));

      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(pauseCalls, 0);
    });
  });

  group('SyncPlayMessageHandler join rejections', () {
    SyncPlayMessageHandler handlerReporting(List<String> joinFailures) => SyncPlayMessageHandler(
          onStateUpdate: (_) {},
          reportReady: () async {},
          startPlayback: (id, ticks) async {},
          isBuffering: () => false,
          getContext: () => null,
          onGroupJoined: () {},
          onGroupJoinFailed: () => joinFailures.add('failed'),
        );

    // LibraryAccessDenied is the third way the server can refuse a join
    // (SyncPlayManager checks the joiner can see the group's current item) and
    // the only one that used to go unhandled: the completer was never answered,
    // so the sheet waited out the full 12s timeout before reporting a failure
    // the server had already explained.
    test('LibraryAccessDenied fails the join immediately', () {
      final joinFailures = <String>[];
      handlerReporting(joinFailures).handleGroupUpdate(
        <String, dynamic>{'Type': 'LibraryAccessDenied', 'Data': null},
        SyncPlayState(),
      );
      expect(joinFailures, ['failed']);
    });

    test('GroupDoesNotExist fails the join', () {
      final joinFailures = <String>[];
      handlerReporting(joinFailures).handleGroupUpdate(
        <String, dynamic>{'Type': 'GroupDoesNotExist', 'Data': null},
        SyncPlayState(),
      );
      expect(joinFailures, ['failed']);
    });

    // The server never answers a join with NotInGroup: it answers pings,
    // Ready and leaves from a session in no group. The ping that crossed a
    // rejoin after a dropped connection used to fail that rejoin.
    test('NotInGroup does not end a join', () {
      final joinFailures = <String>[];
      handlerReporting(joinFailures).handleGroupUpdate(
        <String, dynamic>{'Type': 'NotInGroup', 'Data': null},
        SyncPlayState(isInGroup: true),
      );
      expect(joinFailures, isEmpty);
    });

    test('each "not in a group" frame is handed on with whether the member was in one', () {
      final gone = <(SyncPlayGoneFrame, bool)>[];
      final handler = SyncPlayMessageHandler(
        onStateUpdate: (_) {},
        reportReady: () async {},
        startPlayback: (id, ticks) async {},
        isBuffering: () => false,
        getContext: () => null,
        onGroupJoined: () {},
        onGroupJoinFailed: () {},
        onGroupGone: (frame, {required wasInGroup}) => gone.add((frame, wasInGroup)),
      );
      handler.handleGroupUpdate(<String, dynamic>{'Type': 'NotInGroup', 'Data': null}, SyncPlayState(isInGroup: true));
      handler.handleGroupUpdate(<String, dynamic>{'Type': 'GroupDoesNotExist', 'Data': null}, SyncPlayState());
      expect(gone, [(SyncPlayGoneFrame.notInGroup, true), (SyncPlayGoneFrame.groupDoesNotExist, false)]);
    });

    test('an unknown update type is ignored rather than failing the join', () {
      final joinFailures = <String>[];
      handlerReporting(joinFailures).handleGroupUpdate(
        <String, dynamic>{'Type': 'SomethingNewFromTheServer', 'Data': null},
        SyncPlayState(),
      );
      expect(joinFailures, isEmpty);
    });
  });

  group('decideGroupGone', () {
    test('while rejoining after a drop, NotInGroup says nothing and a missing group is the drop', () {
      for (final wasInGroup in [true, false]) {
        expect(decideGroupGone(SyncPlayGoneFrame.notInGroup, wasInGroup: wasInGroup, rejoining: true), isNull);
        expect(decideGroupGone(SyncPlayGoneFrame.groupDoesNotExist, wasInGroup: wasInGroup, rejoining: true),
            SyncPlayGroupGone.connectionLost);
      }
    });

    test('with the connection held: removed or ended, and nothing for a member that was in no group', () {
      expect(decideGroupGone(SyncPlayGoneFrame.notInGroup, wasInGroup: true, rejoining: false),
          SyncPlayGroupGone.removed);
      expect(decideGroupGone(SyncPlayGoneFrame.groupDoesNotExist, wasInGroup: true, rejoining: false),
          SyncPlayGroupGone.ended);
      expect(decideGroupGone(SyncPlayGoneFrame.notInGroup, wasInGroup: false, rejoining: false), isNull);
      expect(decideGroupGone(SyncPlayGoneFrame.groupDoesNotExist, wasInGroup: false, rejoining: false), isNull);
    });

    test('every reason has its own sentence', () {
      final l = lookupAppLocalizations(const Locale('en'));
      final said = {for (final reason in SyncPlayGroupGone.values) syncPlayGroupGoneMessage(l, reason)};
      expect(said, hasLength(SyncPlayGroupGone.values.length));
      expect(syncPlayGroupGoneMessage(l, SyncPlayGroupGone.connectionLost), isNot(contains('removed')));
    });

  });
}
