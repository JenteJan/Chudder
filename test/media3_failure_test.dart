import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/playback/media3_failure.dart';
import 'package:chudder/models/playback/playback_recovery.dart';
import 'package:chudder/src/video_player_helper.g.dart';
import 'package:chudder/wrappers/players/native_player.dart';

PlayerError _error(
  int code, {
  String name = 'ERROR_CODE',
  String message = '',
  int? status,
  PlayerErrorTrack track = PlayerErrorTrack.unknown,
  int position = 0,
}) => PlayerError(
  errorCode: code,
  codeName: name,
  message: message,
  httpStatus: status,
  track: track,
  position: position,
);

const _openChannel = 'dev.flutter.pigeon.uk_jentejan_chudder.video.VideoPlayerApi.open';

/// Answers the native player's open() when [answer] completes; no answer
/// ([reply] false) is a channel that is not there.
void _mockOpen(Future<void> Function() answer, {bool reply = true}) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
    const BasicMessageChannel<Object?>(_openChannel, StandardMessageCodec()),
    (_) async {
      await answer();
      return reply ? [true] : null;
    },
  );
}

/// The server side of the recovery, answering each step with the next of
/// [outcomes] and noting what it was asked.
class _FakeServer {
  _FakeServer(this.outcomes);

  final List<RecoveryOutcome> outcomes;
  final List<RecoveryAttempt> attempts = [];
  late final recovery = PlaybackRecovery(
    reload: (attempt) async {
      attempts.add(attempt);
      return outcomes.removeAt(0);
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('classifyMedia3Error (Media3 1.11.1 PlaybackException codes)', () {
    test('the network, unreachable: no server step', () {
      for (final code in [2001, 2002]) {
        expect(classifyMedia3Error(code), PlaybackFailureKind.network, reason: '$code');
      }
    });

    test('any other read error is no network failure', () {
      // Media3 names every HTTP connect or read failure 2001/2002
      // (HttpDataSourceException.createForIOException); 2000 is a plain
      // IOException, such as a file that ends early.
      expect(classifyMedia3Error(2000), PlaybackFailureKind.unknown);
    });

    test('a bad HTTP status reads as the mpv player reads it', () {
      expect(classifyMedia3Error(2004, httpStatus: 401), PlaybackFailureKind.rejected);
      expect(classifyMedia3Error(2004, httpStatus: 403), PlaybackFailureKind.rejected);
      expect(classifyMedia3Error(2004, httpStatus: 404), PlaybackFailureKind.rejected);
      expect(classifyMedia3Error(2004, httpStatus: 500), PlaybackFailureKind.serverError);
      expect(classifyMedia3Error(2004, httpStatus: 503), PlaybackFailureKind.serverError);
      // No status to go by.
      expect(classifyMedia3Error(2004), PlaybackFailureKind.unknown);
      expect(classifyMedia3Error(2004, httpStatus: 302), PlaybackFailureKind.unknown);
    });

    test('not found, not allowed, cleartext refused: rejected; not a film: the server', () {
      for (final code in [2005, 2006, 2007]) {
        expect(classifyMedia3Error(code), PlaybackFailureKind.rejected, reason: '$code');
      }
      expect(classifyMedia3Error(2003), PlaybackFailureKind.serverError);
    });

    test('a container or manifest that would not parse', () {
      for (final code in [3001, 3002, 3003, 3004]) {
        expect(classifyMedia3Error(code), PlaybackFailureKind.container, reason: '$code');
      }
    });

    test('a decoder failure is the failing track\'s', () {
      for (final code in [4001, 4004, 4005]) {
        expect(classifyMedia3Error(code, track: PlayerErrorTrack.video), PlaybackFailureKind.videoDecoder);
        expect(classifyMedia3Error(code, track: PlayerErrorTrack.audio), PlaybackFailureKind.audioDecoder);
        expect(classifyMedia3Error(code, track: PlayerErrorTrack.text), PlaybackFailureKind.unknown);
        expect(classifyMedia3Error(code), PlaybackFailureKind.unknown);
      }
    });

    test('the sound device is the player\'s own to fix', () {
      for (final code in [5001, 5002, 5003, 5004]) {
        expect(classifyMedia3Error(code), PlaybackFailureKind.audioOutput, reason: '$code');
      }
    });

    test('everything else is unknown', () {
      // Unspecified, timeout, decoding failed, resources reclaimed,
      // read position out of range, DRM, frame processing, custom.
      for (final code in [1000, 1003, 4002, 4003, 4006, 2008, 6000, 7001, 1000000]) {
        expect(classifyMedia3Error(code, track: PlayerErrorTrack.video), PlaybackFailureKind.unknown, reason: '$code');
      }
    });
  });

  group('playbackFailureFromMedia3', () {
    test('carries the status, the position and a clean message', () {
      final failure = playbackFailureFromMedia3(
        _error(
          2004,
          name: 'ERROR_CODE_IO_BAD_HTTP_STATUS',
          message:
              'Source error / InvalidResponseCodeException: Response code: 404 '
              'https://media.example.org:8920/Videos/abc/stream?Static=true&ApiKey=secret123',
          status: 404,
          position: 61000,
        ),
      );
      expect(failure.kind, PlaybackFailureKind.rejected);
      expect(failure.httpStatus, 404);
      expect(failure.position, const Duration(seconds: 61));
      expect(failure.detail, startsWith('ERROR_CODE_IO_BAD_HTTP_STATUS (2004)'));
      expect(failure.detail, isNot(contains('example')));
      expect(failure.detail, isNot(contains('secret123')));
      expect(failure.detail, contains('Response code: 404'));
    });

    test('no position yet is none', () {
      expect(playbackFailureFromMedia3(_error(3001)).position, isNull);
    });

    test('the status only for the classes it explains', () {
      expect(playbackFailureFromMedia3(_error(4001, status: 404, track: PlayerErrorTrack.video)).httpStatus, isNull);
    });
  });

  group('redactPlayerMessage', () {
    test('takes out addresses, hosts and keys', () {
      expect(
        redactPlayerMessage('UnknownHostException: Unable to resolve host "jellyfin.example.com": No address'),
        'UnknownHostException: Unable to resolve host "<host>": No address',
      );
      expect(
        redactPlayerMessage('failed to connect to /192.168.0.10:8096 after 8000ms'),
        'failed to connect to /<host> after 8000ms',
      );
      expect(redactPlayerMessage('token=abc.def api_key: xyz'), 'token=<hidden> api_key=<hidden>');
      expect(
        redactPlayerMessage('failed to connect to /2001:db8:85a3::8a2e:370:7334 (port 8096) from /fd7a:115c:a1e0::1 (port 4321)'),
        'failed to connect to /<host> (port 8096) from /<host> (port 4321)',
      );
      expect(redactPlayerMessage('to 2001:0db8:0000:0000:0000:ff00:0042:8329 now'), 'to <host> now');
      expect(redactPlayerMessage('mapped ::ffff:192.168.0.10 and ::1'), 'mapped ::ffff:<host> and <host>');
      // Not an address: a time, a Kotlin name, a format.
      expect(redactPlayerMessage('at 12:34 in Foo::bar, hvc1.2.4.L153.B0'), 'at 12:34 in Foo::bar, hvc1.2.4.L153.B0');
      expect(redactPlayerMessage('x' * 400).length, 303);
    });
  });

  group('NativePlayer', () {
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
        const BasicMessageChannel<Object?>(_openChannel, StandardMessageCodec()),
        null,
      );
    });

    test('tells a failure once per load, and none while a stream is handed over', () async {
      final player = NativePlayer();
      final told = <PlaybackFailure>[];
      final sub = player.failures.listen(told.add);

      _mockOpen(() async {});
      await player.loadVideo('first', true);
      player.onPlayerError(_error(3001, position: 5000));
      player.onPlayerError(_error(3001, position: 6000));
      await Future<void>.delayed(Duration.zero);
      expect(told.map((f) => f.kind), [PlaybackFailureKind.container]);
      expect(told.single.position, const Duration(seconds: 5));

      // The next stream: what the player says until it took it is the old
      // one's; after, the new one's.
      final handedOver = Completer<void>();
      _mockOpen(() => handedOver.future);
      final load = player.loadVideo('second', true);
      await Future<void>.delayed(Duration.zero);
      player.onPlayerError(_error(4001, track: PlayerErrorTrack.video));
      handedOver.complete();
      await load;
      player.onPlayerError(_error(2004, status: 503));
      await Future<void>.delayed(Duration.zero);
      expect(told.map((f) => f.kind), [PlaybackFailureKind.container, PlaybackFailureKind.serverError]);
      await sub.cancel();
    });

    test('a stream that played fine: its error while the next is handed over is not the next one\'s', () async {
      final player = NativePlayer();
      final told = <PlaybackFailure>[];
      final sub = player.failures.listen(told.add);

      _mockOpen(() async {});
      await player.loadVideo('first', true);
      final handedOver = Completer<void>();
      _mockOpen(() => handedOver.future);
      final load = player.loadVideo('second', true);
      await Future<void>.delayed(Duration.zero);
      player.onPlayerError(_error(2001));
      handedOver.complete();
      await load;
      await Future<void>.delayed(Duration.zero);
      expect(told, isEmpty);
      await sub.cancel();
    });

    test('a failed hand-over still opens the next load', () async {
      final player = NativePlayer();
      final told = <PlaybackFailure>[];
      final sub = player.failures.listen(told.add);
      _mockOpen(() async {}, reply: false);
      await expectLater(player.loadVideo('first', true), throwsA(isA<PlatformException>()));
      player.onPlayerError(_error(3003));
      await Future<void>.delayed(Duration.zero);
      expect(told.map((f) => f.kind), [PlaybackFailureKind.container]);
      await sub.cancel();
    });
  });

  group('the ladder through the native player', () {
    Future<List<RecoveryRequest>> run(List<PlayerError> errors, {bool throughServer = false}) async {
      final player = NativePlayer();
      final server = _FakeServer(List.filled(4, RecoveryOutcome.reloaded, growable: true));
      server.recovery.beginLoad('film');
      _mockOpen(() async {});
      var viaServer = throughServer;
      final sub = player.failures.listen((failure) async {
        await server.recovery.onFailure(failure, itemId: 'film', throughServer: viaServer, startedAt: Duration.zero);
      });
      for (final error in errors) {
        // Each step reloads the same item through the player.
        await player.loadVideo('stream', true);
        player.onPlayerError(error);
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        server.recovery.beginLoad('film', recovering: true);
        viaServer = true;
      }
      await sub.cancel();
      return server.attempts.map((a) => a.request).toList();
    }

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
        const BasicMessageChannel<Object?>(_openChannel, StandardMessageCodec()),
        null,
      );
    });

    test('a video decoder failure converts the picture, once', () async {
      final steps = await run([
        _error(4005, track: PlayerErrorTrack.video, position: 90000),
        _error(4005, track: PlayerErrorTrack.video),
      ]);
      expect(steps, [const RecoveryRequest(RecoveryRung.transcode, allowVideoStreamCopy: false)]);
    });

    test('an audio decoder failure converts the sound, once', () async {
      final steps = await run([_error(4001, track: PlayerErrorTrack.audio)]);
      expect(steps, [const RecoveryRequest(RecoveryRung.transcode, allowAudioStreamCopy: false)]);
    });

    test('a container failure goes remux, then transcode, then stops', () async {
      final steps = await run([_error(3001), _error(3001), _error(3001)]);
      expect(steps, [const RecoveryRequest(RecoveryRung.remux), const RecoveryRequest(RecoveryRung.transcode)]);
    });

    test('a 5xx steps down; a 4xx, the network or the sound device do not', () async {
      expect(await run([_error(2004, status: 500)]), [const RecoveryRequest(RecoveryRung.remux)]);
      expect(await run([_error(2004, status: 403)]), isEmpty);
      expect(await run([_error(2001)]), isEmpty);
      expect(await run([_error(2000)]), [const RecoveryRequest(RecoveryRung.remux)]);
      expect(await run([_error(5001)]), isEmpty);
    });

    test('a server stream from the start has nothing to step down to for a container failure', () async {
      expect(await run([_error(3001)], throughServer: true), isEmpty);
    });
  });
}
