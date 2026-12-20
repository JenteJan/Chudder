// When a film that will not open stops loading and shows its error: at once
// for a file with no server step (a local file, a download), and for a server
// item once the recovery has nothing more to try; never while the player can
// still wait out the network or a recovery step is loading.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/playback/playback_recovery.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/players/player_states.dart';

void main() {
  const opened = PlaybackFailure(PlaybackFailureKind.unknown, detail: 'Failed to open /films/a.mkv.');

  group('which failures end playback', () {
    test('a stalled open with mpv idle has nothing open', () {
      final failure = stalledOpenFailure(
        idleActive: 'yes',
        lines: const [(kind: PlaybackFailureKind.unknown, text: 'Failed to open /films/a.mkv.')],
      )!;
      expect(failure.kind, PlaybackFailureKind.unknown);
      expect(failure.nothingOpen, isTrue);
      expect(failure.gaveUp, isFalse);
      expect(failure.endsPlayback, isTrue);
    });

    test('a track that fails while the rest plays does not end it', () {
      const decoder = PlaybackFailure(PlaybackFailureKind.audioDecoder, detail: 'Failed to initialize a decoder');
      expect(decoder.endsPlayback, isFalse);
    });

    test('the network is waited out by the reopening, until the player gives up', () {
      final network = stalledOpenFailure(
        idleActive: 'yes',
        lines: const [(kind: PlaybackFailureKind.network, text: 'tcp: Connection refused')],
      )!;
      expect(network.endsPlayback, isFalse);
      expect(network.asGivenUp().endsPlayback, isTrue);
      expect(network.asGivenUp().kind, PlaybackFailureKind.network);
    });

    test('giving up with no message at all still ends it', () {
      final failure = classifyStalledOpen(const []).asGivenUp();
      expect(failure.kind, PlaybackFailureKind.unknown);
      expect(failure.endsPlayback, isTrue);
    });
  });

  group('failureShowsError', () {
    final stalled = stalledOpenFailure(
      idleActive: 'yes',
      lines: const [(kind: PlaybackFailureKind.unknown, text: 'Failed to open /films/a.mkv.')],
    )!;

    test('a local file or a download has no server step: the error at once', () {
      expect(failureShowsError(stalled, serverCanHelp: false), isTrue);
      expect(failureShowsError(opened, serverCanHelp: false), isFalse, reason: 'not a failure that ends it');
    });

    test('a server item: only once the recovery loaded nothing', () {
      expect(failureShowsError(stalled, serverCanHelp: true, outcome: RecoveryOutcome.reloaded), isFalse);
      expect(failureShowsError(stalled, serverCanHelp: true, outcome: RecoveryOutcome.cancelled), isFalse);
      expect(failureShowsError(stalled, serverCanHelp: true), isTrue, reason: 'no step left');
      expect(failureShowsError(stalled, serverCanHelp: true, outcome: RecoveryOutcome.unavailable), isTrue);
      expect(failureShowsError(stalled, serverCanHelp: true, outcome: RecoveryOutcome.samePlan), isTrue);
    });

    test('a step already loading sees to the failure itself', () {
      expect(failureShowsError(stalled, serverCanHelp: true, stepUnderWay: true), isFalse);
    });

    test('given up on the network: the error, for a server item as well', () {
      final network = classifyStalledOpen(const [(kind: PlaybackFailureKind.network, text: 'tcp: timeout')]);
      expect(failureShowsError(network, serverCanHelp: true), isFalse);
      expect(failureShowsError(network.asGivenUp(), serverCanHelp: true), isTrue);
    });
  });

  group('openingHasPlayed: the controls may go', () {
    const start = Duration(minutes: 4);
    PlayerState state({
      bool playing = true,
      bool buffering = false,
      Duration duration = Duration.zero,
      Duration position = start,
    }) => PlayerState(playing: playing, buffering: buffering, duration: duration, position: position);

    test('once it plays, no longer buffering, with a length', () {
      expect(openingHasPlayed(state(duration: const Duration(minutes: 90)), start), isTrue);
    });

    test('not while still opening, or opened paused for a group', () {
      expect(openingHasPlayed(state(buffering: true, duration: const Duration(minutes: 90)), start), isFalse);
      expect(openingHasPlayed(state(), start), isFalse, reason: 'no length yet');
      expect(openingHasPlayed(state(playing: false, duration: const Duration(minutes: 90)), start), isFalse);
    });

    test('a second of it played, should the end of the buffering never be told', () {
      expect(
        openingHasPlayed(state(buffering: true, position: start + const Duration(milliseconds: 400)), start),
        isFalse,
      );
      expect(openingHasPlayed(state(buffering: true, position: start + const Duration(seconds: 1)), start), isTrue);
    });
  });
}
