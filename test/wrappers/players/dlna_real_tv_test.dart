import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/wrappers/players/cast/remote_stream.dart';
import 'package:chudder/wrappers/players/dlna_discovery.dart';
import 'package:chudder/wrappers/players/dlna_player.dart';

import '../../support/fake_dlna_tv.dart';

class _Playback extends Fake implements PlaybackModel {}

SubStreamModel _subtitle(int index) => SubStreamModel.no().copyWith(index: index);

void main() {
  late FakeDlnaTv tv;
  late FakeMediaServer server;
  late DlnaPlayer player;
  var ended = 0;

  final built = <CastStreamStep>[];
  final subtitles = <int?>[];
  final learned = <String>[];

  Future<void> cast(FakeDlnaTv television, {Duration start = Duration.zero, RemoteMedia? media}) async {
    built.clear();
    subtitles.clear();
    learned.clear();
    tv = television;
    ended = 0;
    server = FakeMediaServer();
    await Future.wait([tv.start(), server.start()]);
    player = await DlnaPlayer.connect(
      DlnaRenderer(
        id: 'tv',
        name: 'TV',
        avTransportControlUrl: tv.avTransport,
        renderingControlUrl: tv.renderingControl,
        renderingControlDescriptionUrl: tv.renderingControlDescription,
      ),
      streamBuilder:
          ({audioStreamIndex, subtitleStreamIndex, maxBitrate, startPosition, step = CastStreamStep.original, subtitlePicked = false}) async {
            built.add(step);
            subtitles.add(subtitleStreamIndex);
            if (subtitleStreamIndex == 2) {
              return RemoteStream(
                server.url('drawn.mkv'),
                transcoding: true,
                drawsSubtitle: true,
                step: CastStreamStep.keepVideo,
                format: 'mp4/hevc/dts',
                startOffset: startPosition ?? Duration.zero,
              );
            }
            return step != CastStreamStep.original
                ? RemoteStream(
                    server.url(step == CastStreamStep.safe ? 'safe.mkv' : 'repacked.mkv'),
                    transcoding: true,
                    step: step,
                    format: 'mp4/hevc/dts',
                    startOffset: startPosition ?? Duration.zero,
                  )
                : RemoteStream(server.url('film.mp4'), transcoding: false, format: 'mp4/hevc/dts');
          },
      media: () => media,
      ladder: RemoteStreamLadder(onLearned: (format, _) => learned.add(format)),
      onSessionEnded: () => ended++,
      knownDuration: () => const Duration(hours: 1),
    );
    addTearDown(() async {
      await player.dispose();
      await tv.stop();
      await server.stop();
    });
    await player.loadVideo('', true, startPosition: start);
  }

  Future<bool> until(bool Function() done, {int seconds = 12}) async {
    final watch = Stopwatch()..start();
    while (watch.elapsed.inSeconds < seconds) {
      if (done()) return true;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return done();
  }

  test('plays through the proxy and resumes where the phone was', () async {
    await cast(FakeDlnaTv(), start: const Duration(minutes: 20));
    expect(await until(() => player.lastState.position > const Duration(minutes: 20, seconds: 1)), isTrue);
    expect(tv.streams.single.bytes, 4096);
    expect(ended, 0);
  });

  test('a film left in its first seconds starts without a seek', () async {
    await cast(FakeDlnaTv(), start: const Duration(seconds: 2));
    expect(await until(() => player.lastState.playing && !player.lastState.buffering), isTrue);
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(tv.seeks, 0);
  });

  test('a TV that says STOPPED on its way to PLAYING keeps its cast', () async {
    await cast(FakeDlnaTv(stoppedBeforePlaying: true));
    await until(() => tv.state == 'PLAYING' && player.lastState.playing);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(ended, 0);
    expect(player.lastState.playing, isTrue);
  });

  TvVerdict onlyConverted(TvStream stream, TvVerdict otherwise) =>
      stream.contentType == 'video/x-matroska' ? TvVerdict.plays : otherwise;

  for (final verdict in [TvVerdict.refuses, TvVerdict.refusesPlay, TvVerdict.dropsIt]) {
    test('a file the TV ${verdict.name} is converted, from where the phone was', () async {
      await cast(FakeDlnaTv(judge: (stream) => onlyConverted(stream, verdict)), start: const Duration(minutes: 20));
      expect(await until(() => player.lastState.position > const Duration(minutes: 20, seconds: 1), seconds: 30), isTrue);
      expect(player.transcoding, isTrue);
      expect(player.lastState.error, isFalse);
      expect(ended, 0);
      // One that says nothing may have lost the network: that has it twice.
      final tries = verdict == TvVerdict.dropsIt ? 2 : 1;
      expect(built, [...List.filled(tries, CastStreamStep.original), CastStreamStep.keepVideo]);

      // The next episode is of the same make: no second failure.
      expect(await until(() => learned.isNotEmpty), isTrue);
      player.updateTrackSelection();
      await player.loadVideo('', true);
      expect(tv.streams.last.contentType, 'video/x-matroska');
      expect(tv.streams.where((stream) => stream.contentType == 'video/mp4'), hasLength(tries));
    });
  }

  test('a TV that hangs on the file gets a conversion', () async {
    await cast(FakeDlnaTv(judge: (stream) => onlyConverted(stream, TvVerdict.hangs)));
    player.startLimit = const Duration(seconds: 4);
    expect(await until(() => tv.state == 'PLAYING' && player.lastState.playing), isTrue);
    expect(built, [CastStreamStep.original, CastStreamStep.keepVideo]);
    expect(ended, 0);
  });

  test('a TV that also refuses the repacked file gets it encoded, and the next episode does at once', () async {
    await cast(FakeDlnaTv(judge: (_) => built.last == CastStreamStep.safe ? TvVerdict.plays : TvVerdict.refuses));
    expect(await until(() => player.lastState.playing && tv.state == 'PLAYING', seconds: 20), isTrue);
    expect(built, CastStreamStep.values);
    expect(await until(() => learned.isNotEmpty), isTrue);
    player.updateTrackSelection();
    await player.loadVideo('', true);
    expect(built.skip(3), [CastStreamStep.original, CastStreamStep.safe]);
  });

  test('a TV that plays nothing at all says so, once', () async {
    await cast(FakeDlnaTv(judge: (_) => TvVerdict.dropsIt));
    // Several tries in real time, more on a busy computer.
    expect(await until(() => player.lastState.error, seconds: 90), isTrue);
    expect(player.lastState.buffering, isFalse);
    expect(built.toSet().toList(), CastStreamStep.values);
    expect(ended, 0);
  }, timeout: const Timeout(Duration(minutes: 2)));

  group('a subtitle picked while the TV is still taking the film', () {
    for (final wait in const [0, 100, 600, 1800]) {
      test('after $wait ms: the pick wins, nothing is talked over, and the film is not held to be unplayable', () async {
        late Future<void> first;
        final television = FakeDlnaTv()..takesItsTime = const Duration(milliseconds: 800);
        first = cast(television, start: const Duration(minutes: 20));
        await until(() => built.isNotEmpty);
        await Future<void>.delayed(Duration(milliseconds: wait));
        await player.setSubtitleTrack(_subtitle(2), _Playback());
        await first;
        expect(await until(() => player.lastState.position > const Duration(minutes: 20, seconds: 1)), isTrue);
        expect(tv.state, 'PLAYING');
        expect(tv.talkedOver, isEmpty);
        // What it was opening did not change under it.
        expect([for (final stream in tv.streams) stream.uri.path.isNotEmpty && stream.contentType == 'video/x-matroska'], [
          if (tv.streams.length > 1) false,
          true,
        ]);
        expect(subtitles.last, 2);
        expect(built, everyElement(CastStreamStep.original));
        expect(learned, isEmpty);
        expect(player.lastState.error, isFalse);
        expect(ended, 0);
      });
    }
  });

  test('the subtitle that is on already is not loaded again, nor is none', () async {
    await cast(FakeDlnaTv());
    await player.setSubtitleTrack(SubStreamModel.no(), _Playback());
    expect(built, hasLength(1));
    await player.setSubtitleTrack(_subtitle(2), _Playback());
    await player.setSubtitleTrack(_subtitle(2), _Playback());
    expect(built, hasLength(2));
  });

  test('a TV that is busy for some seconds is asked again, and the film not converted for it', () async {
    await cast(FakeDlnaTv()..busyFor = 3);
    expect(await until(() => tv.state == 'PLAYING' && player.lastState.playing), isTrue);
    expect(built, [CastStreamStep.original]);
    expect(learned, isEmpty);
  });

  test('a TV that gets stuck on a film it can play is given the same film again', () async {
    await cast(FakeDlnaTv());
    expect(await until(() => tv.state == 'PLAYING'), isTrue);
    tv.stuckPlays = 1;
    player.fileActionTimeout = const Duration(seconds: 2);
    player.updateTrackSelection();
    await player.loadVideo('', true);
    expect(await until(() => tv.state == 'PLAYING' && player.lastState.playing), isTrue);
    expect(built, everyElement(CastStreamStep.original));
    expect(learned, isEmpty);
    expect(ended, 0);
  });

  test('a TV that gets stuck twice in one film is helped twice', () async {
    await cast(FakeDlnaTv());
    player.fileActionTimeout = const Duration(seconds: 2);
    for (var time = 0; time < 2; time++) {
      expect(await until(() => tv.state == 'PLAYING' && tv.position > const Duration(seconds: 2)), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      tv.stuckPlays = 1;
      await player.loadVideo('', true);
      expect(await until(() => tv.state == 'PLAYING' && player.lastState.playing, seconds: 12), isTrue, reason: '$time');
    }
    expect(ended, 0);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a TV that lost the stop while it hung is stopped again, not only asked again', () async {
    await cast(FakeDlnaTv()..ownNames = true);
    expect(await until(() => tv.state == 'PLAYING'), isTrue);
    tv
      ..stuckPlays = 1
      ..lostStops = 1;
    player.fileActionTimeout = const Duration(seconds: 2);
    tv.state = 'TRANSITIONING';
    await player.loadVideo('', true);
    expect(await until(() => tv.state == 'PLAYING' && player.lastState.playing), isTrue);
    expect(player.lastState.error, isFalse);
    expect(built, everyElement(CastStreamStep.original));
    expect(ended, 0);
  });

  test('a TV with its own name for starting is not interrupted while it starts', () async {
    final first = cast(FakeDlnaTv()..ownNames = true);
    await until(() => tv.actions.contains('Play'));
    final second = player.loadVideo('', true, startPosition: const Duration(minutes: 5));
    await Future.wait([first, second]);
    // Its start came before the stop for the next.
    expect(tv.stoppedIn, isNot(contains('TRANSITIONING')));
    expect(tv.stoppedIn.length, 2);
    expect(await until(() => tv.state == 'PLAYING' && player.lastState.playing), isTrue);
  });

  group('a TV whose service comes back on another port', () {
    DlnaRenderer now(String id) =>
        DlnaRenderer(id: id, name: 'TV', avTransportControlUrl: tv.avTransport, renderingControlUrl: tv.renderingControl);

    test('is found again, and does what it is asked', () async {
      await cast(FakeDlnaTv());
      expect(await until(() => tv.state == 'PLAYING' && player.lastState.position > const Duration(seconds: 1)), isTrue);
      final asked = <String>[];
      player.find = (id) async {
        asked.add(id);
        return now(id);
      };
      await tv.moves();
      await player.pause();
      expect(await until(() => tv.state == 'PAUSED_PLAYBACK'), isTrue);
      await player.setSubtitleTrack(_subtitle(4), _Playback());
      expect(await until(() => tv.streams.length == 2), isTrue);
      expect(asked, ['tv']);
      expect(ended, 0);
    });

    test('that stays away is looked for now and then, and the cast ends', () async {
      await cast(FakeDlnaTv());
      expect(await until(() => player.lastState.playing), isTrue);
      var asked = 0;
      player.find = (id) async {
        asked++;
        return null;
      };
      await tv.stop();
      expect(await until(() => ended == 1, seconds: 40), isTrue);
      expect(asked, inInclusiveRange(1, 5));
    }, timeout: const Timeout(Duration(minutes: 1)));
  });

  test('paused before the TV had the film: it stays paused, and plays when asked', () async {
    final first = cast(FakeDlnaTv()..takesItsTime = const Duration(milliseconds: 800));
    await until(() => built.isNotEmpty);
    await player.pause();
    await first;
    expect(tv.actions, isNot(contains('Play')));
    expect(tv.talkedOver, isEmpty);
    await player.play();
    expect(await until(() => tv.state == 'PLAYING'), isTrue);
  });

  test('commands do not go over a connection the TV may have closed', () async {
    await cast(FakeDlnaTv());
    await player.pause();
    await player.setVolume(30);
    expect(tv.unsafeRequests, isEmpty);
  });

  test('a resume the TV said yes to and ignored is asked again', () async {
    await cast(FakeDlnaTv()..ignoredSeeks = 1, start: const Duration(minutes: 20));
    expect(await until(() => tv.position > const Duration(minutes: 20), seconds: 12), isTrue);
  });

  test('a stop on the TV itself still ends the cast', () async {
    await cast(FakeDlnaTv());
    await until(() => player.lastState.position > const Duration(seconds: 1));
    tv.state = 'STOPPED';
    expect(await until(() => ended == 1, seconds: 4), isTrue);
    expect(built, [CastStreamStep.original]);
  });

  test('music goes out as a track, with its cover', () async {
    await cast(
      FakeDlnaTv(),
      media: const RemoteMedia(
        title: 'Bim & Bam',
        artist: 'Tom',
        album: 'Hits',
        audio: true,
        artUrl: 'http://127.0.0.1:9/cover.jpg?a=1&b=2',
      ),
    );
    expect(tv.metadata, contains('object.item.audioItem.musicTrack'));
    expect(tv.metadata, contains('<dc:title>Bim &amp; Bam</dc:title>'));
    expect(tv.metadata, contains('<upnp:artist>Tom</upnp:artist>'));
    final art = RegExp('<upnp:albumArtURI>(.*?)</upnp:albumArtURI>').firstMatch(tv.metadata)!.group(1)!;
    expect(art, matches(r'^http://[\d.]+:\d+/[0-9a-f]{32}/art\.jpg$'));
  });

  test('volume written with attributes is read', () async {
    await cast(FakeDlnaTv(volumeAttributes: true)..volume = 30);
    expect(await until(() => player.remoteVolumeLevel == 30, seconds: 6), isTrue);
  });

  test('a TV whose volume tops out at 40 is set on its own scale', () async {
    await cast(FakeDlnaTv(volumeMax: 40)..volume = 20);
    await until(() => player.lastState.position > Duration.zero, seconds: 6);
    await player.setVolume(100);
    expect(tv.volume, 40);
    await player.setVolume(99);
    expect(tv.volume, 39);
  });
}
