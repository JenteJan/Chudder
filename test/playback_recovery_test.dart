import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/original_playback.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/playback_recovery.dart';
import 'package:chudder/util/bitrate_helper.dart';

const _remux = RecoveryRequest(RecoveryRung.remux);
const _transcode = RecoveryRequest(RecoveryRung.transcode);
const _noVideoCopy = RecoveryRequest(RecoveryRung.transcode, allowVideoStreamCopy: false);

PlaybackFailure _failure(PlaybackFailureKind kind, {Duration? position}) => PlaybackFailure(kind, position: position);

/// A recovery whose server answers come from [answers], one per step, and
/// that records each step it was asked to take.
class _FakeServer {
  _FakeServer(this.answers);

  final List<FutureOr<RecoveryOutcome>> answers;
  final attempts = <RecoveryAttempt>[];

  late final recovery = PlaybackRecovery(
    reload: (attempt) async {
      attempts.add(attempt);
      return answers.isEmpty ? RecoveryOutcome.unavailable : await answers.removeAt(0);
    },
  );
}

void main() {
  group('classifyMpvLine', () {
    test('tells the server, the network, the file and the decoders apart', () {
      expect(
        classifyMpvLine('ffmpeg', 'error', 'https: HTTP error 500 Internal Server Error'),
        PlaybackFailureKind.serverError,
      );
      expect(classifyMpvLine('ffmpeg', 'error', 'https: HTTP error 404 Not Found'), PlaybackFailureKind.rejected);
      expect(classifyMpvLine('ffmpeg', 'error', 'https: HTTP error 401 Unauthorized'), PlaybackFailureKind.rejected);
      expect(
        classifyMpvLine('ffmpeg', 'error', 'tcp: Connection to tcp://host:443 failed: Connection refused'),
        PlaybackFailureKind.network,
      );
      expect(classifyMpvLine('ffmpeg', 'error', 'https: Failed to resolve hostname host'), PlaybackFailureKind.network);
      expect(classifyMpvLine('cplayer', 'error', 'Failed to recognize file format.'), PlaybackFailureKind.container);
      expect(
        classifyMpvLine('ffmpeg/demuxer', 'error', 'matroska,webm: EBML header parsing failed'),
        PlaybackFailureKind.container,
      );
      expect(
        classifyMpvLine('vd', 'error', "Failed to initialize a decoder for codec 'hevc'."),
        PlaybackFailureKind.videoDecoder,
      );
      expect(
        classifyMpvLine('ad', 'error', "Failed to initialize a decoder for codec 'truehd'."),
        PlaybackFailureKind.audioDecoder,
      );
      expect(
        classifyMpvLine('cplayer', 'error', 'Failed to open https://server/Videos/x/stream.'),
        PlaybackFailureKind.unknown,
      );
    });

    test('puts a sound device or passthrough failure down to the output', () {
      expect(classifyMpvLine('ao', 'error', 'Failed to initialize audio driver'), PlaybackFailureKind.audioOutput);
      expect(
        classifyMpvLine('cplayer', 'error', 'Could not open/initialize audio device -> no sound.'),
        PlaybackFailureKind.audioOutput,
      );
    });

    test('a passthrough wrapper that will not open is a sound track nothing here plays', () {
      // What mpv writes: the wrapper by name as a warning, then the stream's
      // codec, not the wrapper's, once nothing is left to try. Nothing on
      // the device plays the track then (the sound device fallback only
      // covers an output that will not open), so the server converts it.
      final log = OpenErrorLog();
      expect(log.add('ad', 'warn', 'Decoder init failed for spdif_eac3'), isNull);
      expect(log.add('ad', 'error', "Failed to initialize a decoder for codec 'eac3'."), PlaybackFailureKind.audioDecoder);
    });

    test('ignores warnings and a hardware decoder that falls back by itself', () {
      expect(classifyMpvLine('vd', 'warn', "Failed to initialize a decoder for codec 'hevc'."), isNull);
      expect(classifyMpvLine('vd', 'error', 'Could not open codec.'), isNull);
      expect(classifyMpvLine('vd', 'error', 'Error while decoding frame!'), isNull);
      expect(classifyMpvLine('sub', 'error', "Failed to initialize a decoder for codec 'hdmv_pgs_subtitle'."), isNull);
    });

    test('only a decoder that is out of options ends its track at once', () {
      expect(isTrackFatal(PlaybackFailureKind.videoDecoder), isTrue);
      expect(isTrackFatal(PlaybackFailureKind.audioDecoder), isTrue);
      for (final kind in PlaybackFailureKind.values.where((k) => !k.name.endsWith('Decoder'))) {
        expect(isTrackFatal(kind), isFalse, reason: kind.name);
      }
      expect(isTrackFatal(null), isFalse);
    });
  });

  group('classifyStalledOpen', () {
    test('what the server said explains the failed open that followed', () {
      final log = OpenErrorLog()
        ..add('ffmpeg', 'error', 'https: HTTP error 500 Internal Server Error')
        ..add('cplayer', 'error', 'Failed to open https://server/Videos/x/stream.');
      final failure = classifyStalledOpen(log.lines);
      expect(failure.kind, PlaybackFailureKind.serverError);
      expect(failure.httpStatus, 500);
    });

    test('a failed open with no reason is unknown, never a network failure', () {
      expect(classifyStalledOpen(const []).kind, PlaybackFailureKind.unknown);
      final log = OpenErrorLog()..add('cplayer', 'error', 'Failed to open x.');
      expect(classifyStalledOpen(log.lines).kind, PlaybackFailureKind.unknown);
    });

    test('the error log stays bounded', () {
      final log = OpenErrorLog();
      for (var i = 0; i < 1000; i++) {
        log.add('cplayer', 'error', 'Failed to recognize file format.');
      }
      expect(log.lines.length, lessThanOrEqualTo(24));
      log.clear();
      expect(log.lines, isEmpty);
    });
  });

  group('PlaybackRecoveryLadder', () {
    test('a file the player cannot read goes remux, then transcode, then stops', () {
      final ladder = PlaybackRecoveryLadder();
      final failure = _failure(PlaybackFailureKind.container);
      expect(ladder.next(failure, throughServer: false), _remux);
      expect(ladder.next(failure, throughServer: true), _transcode);
      expect(ladder.next(failure, throughServer: true), isNull);
      expect(ladder.next(failure, throughServer: false), isNull);
    });

    test('a decoder failure never spends a remux and converts only the track that failed', () {
      final ladder = PlaybackRecoveryLadder();
      expect(ladder.next(_failure(PlaybackFailureKind.videoDecoder), throughServer: false), _noVideoCopy);
      expect(ladder.spent(RecoveryRung.remux), isFalse);
      // Converted and still failing: nothing left that could help.
      expect(ladder.next(_failure(PlaybackFailureKind.videoDecoder), throughServer: true), isNull);

      final audio = PlaybackRecoveryLadder().next(_failure(PlaybackFailureKind.audioDecoder), throughServer: false);
      expect(audio, const RecoveryRequest(RecoveryRung.transcode, allowAudioStreamCopy: false));
      expect(audio!.allowVideoStreamCopy, isNull);
    });

    test('nothing the server could fix: network, refusal, the sound output', () {
      for (final kind in [PlaybackFailureKind.network, PlaybackFailureKind.rejected, PlaybackFailureKind.audioOutput, PlaybackFailureKind.videoOutput]) {
        final ladder = PlaybackRecoveryLadder();
        expect(ladder.next(_failure(kind), throughServer: false), isNull, reason: kind.name);
        expect(ladder.floor, isNull);
      }
    });

    test('a server stream handed over from the start is not asked for again', () {
      final ladder = PlaybackRecoveryLadder();
      expect(ladder.next(_failure(PlaybackFailureKind.container), throughServer: true), isNull);
      expect(ladder.next(_failure(PlaybackFailureKind.serverError), throughServer: true), isNull);
      // A decoder that failed on the server's copy of the picture still gets
      // the one conversion.
      expect(ladder.next(_failure(PlaybackFailureKind.videoDecoder), throughServer: true), _noVideoCopy);
    });

    test('the step taken becomes the floor for the rest of the item', () {
      final ladder = PlaybackRecoveryLadder();
      ladder.next(_failure(PlaybackFailureKind.unknown), throughServer: false);
      expect(ladder.floor, _remux);
      expect(_remux.enableDirectPlay, isFalse);
      expect(_remux.enableDirectStream, isTrue);
      expect(_transcode.enableDirectPlay, isFalse);
      expect(_transcode.enableDirectStream, isFalse);
    });
  });

  group('PlaybackRecovery', () {
    test('nothing happens for an item that has not been loaded', () async {
      final server = _FakeServer([RecoveryOutcome.reloaded]);
      final outcome = await server.recovery.onFailure(
        _failure(PlaybackFailureKind.container),
        itemId: 'film',
        throughServer: false,
        startedAt: Duration.zero,
      );
      expect(outcome, isNull);
      expect(server.attempts, isEmpty);
    });

    test('starts the server stream where the failed one stood', () async {
      final server = _FakeServer([RecoveryOutcome.reloaded, RecoveryOutcome.reloaded]);
      final recovery = server.recovery..beginLoad('film');
      await recovery.onFailure(
        _failure(PlaybackFailureKind.container),
        itemId: 'film',
        throughServer: false,
        startedAt: const Duration(minutes: 42),
      );
      expect(server.attempts.single.position, const Duration(minutes: 42));

      // Once it played, where it got to.
      final other = _FakeServer([RecoveryOutcome.reloaded]);
      other.recovery.beginLoad('film');
      await other.recovery.onFailure(
        _failure(PlaybackFailureKind.videoDecoder, position: const Duration(minutes: 50)),
        itemId: 'film',
        throughServer: false,
        startedAt: const Duration(minutes: 42),
      );
      expect(other.attempts.single.position, const Duration(minutes: 50));

      // A position of nothing yet is the start it was opened at.
      final early = _FakeServer([RecoveryOutcome.reloaded]);
      early.recovery.beginLoad('film');
      await early.recovery.onFailure(
        _failure(PlaybackFailureKind.videoDecoder, position: Duration.zero),
        itemId: 'film',
        throughServer: false,
        startedAt: const Duration(minutes: 42),
      );
      expect(early.attempts.single.position, const Duration(minutes: 42));
    });

    test('the same plan offered again steps down once more, then stops', () async {
      final server = _FakeServer([RecoveryOutcome.samePlan, RecoveryOutcome.samePlan]);
      server.recovery.beginLoad('film');
      final outcome = await server.recovery.onFailure(
        _failure(PlaybackFailureKind.container),
        itemId: 'film',
        throughServer: false,
        startedAt: Duration.zero,
      );
      expect(server.attempts.map((a) => a.request), [_remux, _transcode]);
      expect(outcome, RecoveryOutcome.samePlan);
    });

    test('no loop: failures that keep coming after each reload end with the ladder', () async {
      final server = _FakeServer(List.filled(10, RecoveryOutcome.reloaded, growable: true));
      final recovery = server.recovery..beginLoad('film');
      for (var i = 0; i < 10; i++) {
        // Each reload is a load of the same item that the recovery made.
        recovery.beginLoad('film', recovering: true);
        await recovery.onFailure(
          _failure(PlaybackFailureKind.unknown),
          itemId: 'film',
          throughServer: i > 0,
          startedAt: Duration.zero,
        );
      }
      expect(server.attempts.map((a) => a.request), [_remux, _transcode]);
    });

    test('a track switch of the same item keeps the ladder and its floor', () async {
      final server = _FakeServer([RecoveryOutcome.reloaded]);
      final recovery = server.recovery..beginLoad('film');
      await recovery.onFailure(
        _failure(PlaybackFailureKind.videoDecoder),
        itemId: 'film',
        throughServer: false,
        startedAt: Duration.zero,
      );
      recovery.beginLoad('film');
      expect(recovery.floorFor('film'), _noVideoCopy);
      expect(recovery.floorFor('another film'), isNull);
      await recovery.onFailure(
        _failure(PlaybackFailureKind.videoDecoder),
        itemId: 'film',
        throughServer: true,
        startedAt: Duration.zero,
      );
      expect(server.attempts, hasLength(1));
    });

    test('a step that loaded nothing is not used up and sets no floor', () async {
      // The server could not be asked, then the person switched a track
      // while it was asked: nothing loaded either time.
      final answer = Completer<RecoveryOutcome>();
      final server = _FakeServer([RecoveryOutcome.unavailable, answer.future, RecoveryOutcome.reloaded]);
      final recovery = server.recovery..beginLoad('film');
      expect(
        await recovery.onFailure(
          _failure(PlaybackFailureKind.container),
          itemId: 'film',
          throughServer: false,
          startedAt: Duration.zero,
        ),
        RecoveryOutcome.unavailable,
      );
      expect(recovery.floorFor('film'), isNull);

      // The same file again (a track switch), failing again: the same step.
      recovery.beginLoad('film');
      final cancelled = recovery.onFailure(
        _failure(PlaybackFailureKind.container),
        itemId: 'film',
        throughServer: false,
        startedAt: Duration.zero,
      );
      await Future<void>.delayed(Duration.zero);
      recovery.beginLoad('film');
      answer.complete(RecoveryOutcome.reloaded);
      expect(await cancelled, RecoveryOutcome.cancelled);
      expect(recovery.floorFor('film'), isNull);

      await recovery.onFailure(
        _failure(PlaybackFailureKind.container),
        itemId: 'film',
        throughServer: false,
        startedAt: Duration.zero,
      );
      expect(server.attempts.map((a) => a.request), [_remux, _remux, _remux]);
      expect(recovery.floorFor('film'), _remux);
    });

    test('another item starts its own ladder', () async {
      final server = _FakeServer([RecoveryOutcome.reloaded, RecoveryOutcome.reloaded]);
      final recovery = server.recovery..beginLoad('film');
      await recovery.onFailure(
        _failure(PlaybackFailureKind.container),
        itemId: 'film',
        throughServer: false,
        startedAt: Duration.zero,
      );
      recovery.beginLoad('next episode');
      expect(recovery.floorFor('film'), isNull);
      await recovery.onFailure(
        _failure(PlaybackFailureKind.container),
        itemId: 'next episode',
        throughServer: false,
        startedAt: Duration.zero,
      );
      expect(server.attempts.map((a) => a.request), [_remux, _remux]);
    });

    test('moving on while the server is asked cancels the step', () async {
      final answer = Completer<RecoveryOutcome>();
      final server = _FakeServer([answer.future]);
      final recovery = server.recovery..beginLoad('film');
      final outcome = recovery.onFailure(
        _failure(PlaybackFailureKind.container),
        itemId: 'film',
        throughServer: false,
        startedAt: Duration.zero,
      );
      await Future<void>.delayed(Duration.zero);
      expect(server.attempts.single.isCurrent(), isTrue);

      recovery.beginLoad('another film');
      expect(server.attempts.single.isCurrent(), isFalse);
      answer.complete(RecoveryOutcome.reloaded);
      expect(await outcome, RecoveryOutcome.cancelled);
    });

    test('closing the player cancels the step and forgets the ladder', () async {
      final answer = Completer<RecoveryOutcome>();
      final server = _FakeServer([answer.future, RecoveryOutcome.reloaded]);
      final recovery = server.recovery..beginLoad('film');
      final outcome = recovery.onFailure(
        _failure(PlaybackFailureKind.container),
        itemId: 'film',
        throughServer: false,
        startedAt: Duration.zero,
      );
      await Future<void>.delayed(Duration.zero);
      recovery.reset();
      expect(server.attempts.single.isCurrent(), isFalse);
      answer.complete(RecoveryOutcome.samePlan);
      expect(await outcome, RecoveryOutcome.cancelled);
      expect(recovery.floorFor('film'), isNull);
      expect(server.attempts, hasLength(1));
    });

    test('a load the recovery makes itself does not cancel it', () async {
      late final PlaybackRecovery recovery;
      final attempts = <RecoveryAttempt>[];
      recovery = PlaybackRecovery(
        reload: (attempt) async {
          attempts.add(attempt);
          // What loadPlaybackItem does when the step loads the server's stream.
          recovery.beginLoad('film', recovering: true);
          return attempt.isCurrent() ? RecoveryOutcome.reloaded : RecoveryOutcome.cancelled;
        },
      );
      recovery.beginLoad('film');
      final outcome = await recovery.onFailure(
        _failure(PlaybackFailureKind.container),
        itemId: 'film',
        throughServer: false,
        startedAt: Duration.zero,
      );
      expect(outcome, RecoveryOutcome.reloaded);
      expect(attempts.single.isCurrent(), isTrue);
    });

    test('one step at a time: a failure while a step is under way waits for it', () async {
      final answer = Completer<RecoveryOutcome>();
      final server = _FakeServer([answer.future, RecoveryOutcome.reloaded]);
      final recovery = server.recovery..beginLoad('film');
      final first = recovery.onFailure(
        _failure(PlaybackFailureKind.container),
        itemId: 'film',
        throughServer: false,
        startedAt: Duration.zero,
      );
      await Future<void>.delayed(Duration.zero);
      expect(recovery.busy, isTrue);
      expect(
        await recovery.onFailure(
          _failure(PlaybackFailureKind.container),
          itemId: 'film',
          throughServer: false,
          startedAt: Duration.zero,
        ),
        isNull,
      );
      expect(server.attempts, hasLength(1));
      // The stream the step loaded failed as it opened: its turn comes now.
      answer.complete(RecoveryOutcome.reloaded);
      expect(await first, RecoveryOutcome.reloaded);
      await Future<void>.delayed(Duration.zero);
      expect(server.attempts.map((a) => a.request), [_remux, _transcode]);
      expect(recovery.busy, isFalse);
    });

    test('a failure that waited is dropped once the person has moved on', () async {
      final answer = Completer<RecoveryOutcome>();
      final server = _FakeServer([answer.future, RecoveryOutcome.reloaded]);
      final recovery = server.recovery..beginLoad('film');
      final first = recovery.onFailure(
        _failure(PlaybackFailureKind.container),
        itemId: 'film',
        throughServer: false,
        startedAt: Duration.zero,
      );
      await Future<void>.delayed(Duration.zero);
      await recovery.onFailure(
        _failure(PlaybackFailureKind.videoDecoder),
        itemId: 'film',
        throughServer: true,
        startedAt: Duration.zero,
      );
      recovery.reset();
      answer.complete(RecoveryOutcome.reloaded);
      expect(await first, RecoveryOutcome.cancelled);
      await Future<void>.delayed(Duration.zero);
      expect(server.attempts, hasLength(1));
    });

    test('a failure that waited for a step is told how it ended, for the error', () async {
      final settled = <(PlaybackFailure, RecoveryOutcome?)>[];
      final answer = Completer<RecoveryOutcome>();
      final answers = <FutureOr<RecoveryOutcome>>[answer.future, RecoveryOutcome.unavailable];
      final recovery = PlaybackRecovery(
        reload: (_) async => answers.removeAt(0),
        onSettled: (failure, outcome) => settled.add((failure, outcome)),
      )..beginLoad('film');
      final opening = _failure(PlaybackFailureKind.container);
      const stepFailed = PlaybackFailure(PlaybackFailureKind.container, nothingOpen: true);
      unawaited(recovery.onFailure(opening, itemId: 'film', throughServer: false, startedAt: Duration.zero));
      await Future<void>.delayed(Duration.zero);
      // The step's stream fails as it opens: nothing is said of it yet.
      await recovery.onFailure(stepFailed, itemId: 'film', throughServer: true, startedAt: Duration.zero);
      expect(settled, isEmpty);
      answer.complete(RecoveryOutcome.reloaded);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(settled.map((e) => e.$2), [RecoveryOutcome.reloaded, RecoveryOutcome.unavailable]);
      // The last one is the one that ends playback.
      expect(failureShowsError(settled.last.$1, serverCanHelp: true, outcome: settled.last.$2), isTrue);
      expect(failureShowsError(settled.first.$1, serverCanHelp: true, outcome: settled.first.$2), isFalse);
    });

    test('one notice per failure, however many rungs it takes', () async {
      final steps = <RecoveryRequest>[];
      final recovery = PlaybackRecovery(reload: (_) async => RecoveryOutcome.samePlan, onStep: steps.add)
        ..beginLoad('film');
      await recovery.onFailure(
        _failure(PlaybackFailureKind.serverError),
        itemId: 'film',
        throughServer: false,
        startedAt: Duration.zero,
      );
      expect(steps, [_remux]);
    });
  });

  group('reloadPlaybackInfoBody', () {
    PlaybackInfoDto body({RecoveryRequest? recovery}) => reloadPlaybackInfoBody(
      position: const Duration(minutes: 10),
      audioIndex: 3,
      subIndex: 5,
      deviceProfile: const DeviceProfile(maxStreamingBitrate: 120000000),
      userId: 'user',
      quality: Bitrate.b20Mbps,
      mediaSourceId: 'version-2',
      recovery: recovery,
    );

    test('keeps the version, tracks, quality ceiling and position', () {
      for (final request in [null, _remux, _transcode, _noVideoCopy]) {
        final dto = body(recovery: request);
        expect(dto.mediaSourceId, 'version-2');
        expect(dto.audioStreamIndex, 3);
        expect(dto.subtitleStreamIndex, 5);
        expect(dto.maxStreamingBitrate, 20000000);
        expect(dto.startTimeTicks, const Duration(minutes: 10).inMicroseconds * 10);
        expect(dto.deviceProfile?.maxStreamingBitrate, 120000000);
        expect(dto.enableTranscoding, isTrue);
      }
    });

    test('a plain reload plays the file as it is', () {
      final dto = body();
      expect(dto.enableDirectPlay, isTrue);
      expect(dto.enableDirectStream, isTrue);
      expect(dto.allowVideoStreamCopy, isNull);
      expect(dto.allowAudioStreamCopy, isNull);
    });

    test('each rung asks for what Jellyfin Android TV asks for', () {
      expect(body(recovery: _remux).enableDirectPlay, isFalse);
      expect(body(recovery: _remux).enableDirectStream, isTrue);
      expect(body(recovery: _transcode).enableDirectPlay, isFalse);
      expect(body(recovery: _transcode).enableDirectStream, isFalse);
      expect(body(recovery: _noVideoCopy).allowVideoStreamCopy, isFalse);
      expect(body(recovery: _noVideoCopy).allowAudioStreamCopy, isNull);
    });

    test('a recovery request is one request: the bitrate retry stays out of it', () async {
      var requests = 0;
      await negotiatePlayback(
        body: body(recovery: _remux),
        quality: Bitrate.original,
        request: (dto) async {
          requests++;
          return Response(http.Response('', 200), const PlaybackInfoResponse());
        },
      );
      expect(requests, 1);
    });
  });

  group('planSignature', () {
    test('the same stream asked for twice is the same plan', () {
      expect(
        planSignature('https://s/Videos/1/stream?Static=true&mediaSourceId=1&ApiKey=a&Tag=x'),
        planSignature('https://s/Videos/1/stream?ApiKey=b&mediaSourceId=1&Static=true&Tag=y'),
      );
      expect(
        planSignature('/videos/1/master.m3u8?PlaySessionId=a&StartTimeTicks=0&VideoCodec=hevc,h264&ApiKey=k'),
        planSignature('/videos/1/master.m3u8?VideoCodec=hevc,h264&PlaySessionId=b&StartTimeTicks=9000&ApiKey=j'),
      );
    });

    test('another container or a conversion is another plan', () {
      expect(
        planSignature('https://s/Videos/1/stream?Static=true&mediaSourceId=1'),
        isNot(planSignature('https://s/videos/1/master.m3u8?mediaSourceId=1&VideoCodec=hevc')),
      );
      expect(
        planSignature('/videos/1/master.m3u8?VideoCodec=hevc,h264'),
        isNot(planSignature('/videos/1/master.m3u8?VideoCodec=hevc,h264&allowVideoStreamCopy=false')),
      );
    });
  });

  // Review: what a real mpv/FFmpeg says, and the reopens that are no failure.
  group('review', () {
    test('FFmpeg tells the server\'s answer as a warning: a refusal is still a refusal', () {
      expect(classifyMpvLine('ffmpeg', 'warn', 'https: HTTP error 404 Not Found'), PlaybackFailureKind.rejected);
      expect(classifyMpvLine('ffmpeg', 'warn', 'https: HTTP error 403 Forbidden'), PlaybackFailureKind.rejected);
      expect(classifyMpvLine('ffmpeg', 'warn', 'https: HTTP error 500 Internal Server Error'),
          PlaybackFailureKind.serverError);
      expect(classifyMpvLine('ffmpeg', 'info', 'https: HTTP error 404 Not Found'), isNull);
      final log = OpenErrorLog()
        ..add('ffmpeg', 'warn', 'https: HTTP error 401 Unauthorized')
        ..add('stream', 'error', 'Failed to open https://server/Videos/x/stream.');
      final failure = classifyStalledOpen(log.lines);
      expect(failure.kind, PlaybackFailureKind.rejected);
      expect(PlaybackRecoveryLadder().next(failure, throughServer: false), isNull,
          reason: 'any other stream of a refused item is refused too');
    });

    test('a reopen is only a failure once mpv says it has nothing open', () {
      final lines = (OpenErrorLog()..add('cplayer', 'error', 'Failed to recognize file format.')).lines;
      // The web build (and a property read that failed) cannot say: a slow
      // start there reopens too, and asked the server for a remux.
      expect(stalledOpenFailure(idleActive: null, lines: const []), isNull);
      expect(stalledOpenFailure(idleActive: null, lines: lines), isNull);
      expect(stalledOpenFailure(idleActive: 'no', lines: lines), isNull);
      expect(stalledOpenFailure(idleActive: 'yes', lines: lines)?.kind, PlaybackFailureKind.container);
      expect(stalledOpenFailure(idleActive: 'yes', lines: const [])?.kind, PlaybackFailureKind.unknown);
    });

    test('the model replaced in place while it plays is still the stream that failed', () {
      PlaybackModel direct(String url, {String id = 'show-1-2'}) =>
          DirectPlaybackModel(item: _episode(id), media: Media(url: url));
      final failed = direct('https://s/Videos/1/stream?static=true');
      // The full item landing, a subtitle refresh, the watched state: a new
      // object for the same stream. The step was cancelled for it.
      expect(isSameStream(direct('https://s/Videos/1/stream?static=true'), failed), isTrue);
      expect(isSameStream(failed, failed), isTrue);
      expect(isSameStream(null, failed), isFalse, reason: 'the player closed');
      expect(isSameStream(direct('https://s/Videos/1/master.m3u8'), failed), isFalse, reason: 'another stream');
      expect(isSameStream(direct('https://s/Videos/1/stream?static=true', id: 'other'), failed), isFalse);
    });
  });
}

EpisodeModel _episode(String id) => EpisodeModel(
      seriesName: 'Show',
      season: 1,
      episode: 2,
      episodeEnd: null,
      name: 'Episode 2',
      id: id,
      overview: const OverviewModel(),
      parentId: 'show',
      playlistId: null,
      images: null,
      childCount: null,
      primaryRatio: null,
      userData: const UserData(),
      parentImages: null,
      mediaStreams: MediaStreamsModel(versionStreams: const []),
      canDownload: null,
      canDelete: null,
    );
