import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/subtitle_settings_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/wrappers/players/cast/cast_media_link.dart';
import 'package:chudder/wrappers/players/cast/cast_media_player.dart';
import 'package:chudder/wrappers/players/cast/cast_message_transport.dart';
import 'package:chudder/wrappers/players/cast/direct_stream.dart';
import 'package:chudder/wrappers/players/cast/remote_stream.dart';
import 'package:chudder/wrappers/players/local_media_proxy.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import '../../../support/fake_cast_receiver.dart';
import '../../../support/fake_dlna_tv.dart' show FakeMediaServer;

class _NoPlaybackModel extends Fake implements PlaybackModel {}

void main() {
  late FakeCastReceiver receiver;
  late FakeMediaServer server;
  late CastMediaPlayer player;
  late int ended;
  int? cap;
  var away = false;
  late String text;
  var moved = 0;
  final built = <(CastStreamStep, Duration)>[];

  Future<void> cast(
    CastVerdict Function(int load)? judge, {
    Duration start = Duration.zero,
    bool converted = false,
    Duration? begins,
    int? subtitle,
    bool play = true,
    DirectRoute? route,
    bool playlist = false,
    Set<String?>? refusedPlaylists,
    bool sharesSignIn = false,
  }) async {
    built.clear();
    away = false;
    text = '1\n00:00:01,000 --> 00:00:02,500\nHello, you\n\n2\n00:06:35,000 --> 00:06:37,000\nLater\n';
    moved = 0;
    ended = 0;
    receiver = FakeCastReceiver(judge: judge);
    server = FakeMediaServer();
    await server.start();
    player = CastMediaPlayer(
      MessageCastMediaLink(receiver),
      'TV',
      deviceHost: '127.0.0.1',
      initialSubtitleStreamIndex: subtitle,
      route: route,
      refusedPlaylists: refusedPlaylists,
      sharesSignIn: sharesSignIn,
      subtitleBuilder: (index) async {
        return RemoteSubtitle('', text: text);
      },
      streamBuilder:
          ({audioStreamIndex, subtitleStreamIndex, maxBitrate, startPosition, step = CastStreamStep.original, subtitlePicked = false}) async {
            built.add((step, startPosition ?? Duration.zero));
            cap = maxBitrate;
            if (away) return null;
            final original = step == CastStreamStep.original && !converted;
            return RemoteStream(
              server.url(original ? 'film.mkv' : 'converted.mkv'),
              transcoding: !original,
              startOffset: original ? Duration.zero : begins ?? startPosition ?? Duration.zero,
              step: original ? step : (step == CastStreamStep.original ? CastStreamStep.keepVideo : step),
              format: 'mkv/hevc',
              playlist: original || !playlist ? null : server.url('film/master.m3u8'),
              onItsPicture: original || !playlist ? null : () async {
                moved++;
                return RemoteStream(
                  server.url('converted.mkv'),
                  transcoding: true,
                  startOffset: (startPosition ?? Duration.zero) - const Duration(seconds: 4),
                  format: 'mkv/hevc',
                  step: CastStreamStep.keepVideo,
                );
              },
            );
          },
      onSessionEnded: () => ended++,
      knownDuration: () => const Duration(hours: 1),
    );
    addTearDown(() async {
      await player.dispose();
      await server.stop();
    });
    await player.init(VideoPlayerSettingsModel());
    await player.loadVideo('', play, startPosition: start);
  }

  Future<bool> until(bool Function() done, {int seconds = 8}) async {
    final watch = Stopwatch()..start();
    while (!done() && watch.elapsed.inSeconds < seconds) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return done();
  }

  List<CastStreamStep> steps() => [for (final (step, _) in built) step];

  /// A device that does this with the file itself, however often it gets it.
  CastVerdict Function(int load) withTheFile(CastVerdict verdict) =>
      (_) => built.last.$1 == CastStreamStep.original ? verdict : CastVerdict.plays;
  Map<String, dynamic> media(int load) => receiver.loads[load]['media'] as Map<String, dynamic>;

  Future<String> sidecar(int load) async {
    final url = ((media(load)['tracks'] as List).single as Map)['trackContentId'] as String;
    // The address is this computer's on the network; the proxy listens on all.
    final request = await HttpClient().getUrl(Uri.parse(url).replace(host: '127.0.0.1'));
    return utf8.decodeStream(await request.close());
  }

  test('the file itself goes out, resumed where the phone was, without the sign-in', () async {
    await cast(null, start: const Duration(minutes: 20));
    expect(await until(() => player.lastState.position > const Duration(minutes: 20, seconds: 1)), isTrue);
    expect(player.lastState.playing, isTrue);
    expect(player.lastState.buffering, isFalse);
    expect(player.lastState.duration, const Duration(hours: 1));
    expect(player.transcoding, isFalse);
    expect(receiver.loads.single['currentTime'], 1200);
    expect(media(0)['contentType'], 'video/x-matroska');
    expect(media(0)['contentId'], isNot(contains(server.url(''))));
    expect(player.reportsOwnProgress, isFalse);
  });

  group('straight from the server', () {
    // The sign-in is off in directStreamUrl, which has tests of its own.
    late DirectRoute route;
    setUp(() => route = DirectRoute(resolve: (url) async => '$url?direct'));
    bool direct(int load) => (media(load)['contentId'] as String).endsWith('?direct');

    test('the television gets the film there, and its subtitle from this app', () async {
      await cast(null, route: route, subtitle: 3);
      expect(await until(() => player.feed.value != null), isTrue);
      expect(player.feed.value, RemoteFeed.direct);
      expect(direct(0), isTrue);
      expect(await sidecar(0), contains('Hello'));
    });

    test('one that does not get there has it through this app at the same place, and nothing held against the film', () async {
      await cast((load) => load == 1 ? CastVerdict.refuses : CastVerdict.plays, route: route, start: const Duration(minutes: 20));
      expect(await until(() => player.feed.value != null), isTrue);
      expect(player.feed.value, RemoteFeed.throughApp);
      expect(steps(), [CastStreamStep.original, CastStreamStep.original]);
      expect([direct(0), direct(1)], [true, false]);
      expect(receiver.loads.last['currentTime'], 1200);
      await player.seek(const Duration(minutes: 30));
      player.updateTrackSelection();
      await player.loadVideo('', true);
      expect(direct(2), isFalse, reason: 'known from then on');
    });

    test('one that waits for ever on the server is helped after a moment', () async {
      await cast((load) => load == 1 ? CastVerdict.hangs : CastVerdict.plays, route: route, play: false);
      player.directLimit = const Duration(milliseconds: 500);
      receiver.loads.clear();
      await player.loadVideo('', true);
      expect(await until(() => player.feed.value == RemoteFeed.throughApp), isTrue);
      expect(steps().toSet(), {CastStreamStep.original});
    });

    test('a film it cannot play either way is converted, and that comes from the server again', () async {
      await cast(withTheFile(CastVerdict.refuses), route: route);
      expect(await until(() => player.feed.value != null), isTrue);
      expect(steps(), [CastStreamStep.original, CastStreamStep.original, CastStreamStep.keepVideo]);
      expect([for (var i = 0; i < 3; i++) direct(i)], [true, false, true]);
      expect(player.feed.value, RemoteFeed.direct);
    });

    test('a film it opens there and does not play is the film', () async {
      await cast(withTheFile(CastVerdict.breaks), route: route);
      expect(await until(() => player.feed.value != null), isTrue);
      expect(steps(), [...List.filled(3, CastStreamStep.original), CastStreamStep.keepVideo]);
      // The last time through this app, which sees whether it got there.
      expect([for (var i = 0; i < 4; i++) direct(i)], [true, true, false, true]);
    });

    test('one that breaks off as it begins is not the film', () async {
      for (final times in [1, 2]) {
        await cast((load) => load <= times ? CastVerdict.breaks : CastVerdict.plays, route: route);
        expect(await until(() => player.feed.value != null), isTrue);
        expect(steps().toSet(), {CastStreamStep.original});
      }
    });

    test('a way that is lost later is not held against the film, and tried again after a while', () async {
      var now = DateTime(2026);
      await withClock(Clock(() => now), () async {
        await cast((load) => load == 2 ? CastVerdict.refuses : CastVerdict.plays, route: route);
        expect(await until(() => player.feed.value == RemoteFeed.direct), isTrue);
        await player.loadVideo('', true);
        expect(await until(() => player.feed.value == RemoteFeed.throughApp), isTrue);
        expect(steps().toSet(), {CastStreamStep.original});
        expect(await route.urlFor(server.url('film.mkv')), isNull);
        now = now.add(const Duration(minutes: 11));
        expect(await route.urlFor(server.url('film.mkv')), isNotNull);
      });
    });

    test('a server that is away soon after it began is waited for, and nothing held against the way there', () async {
      await cast(null, route: route);
      expect(await until(() => player.feed.value == RemoteFeed.direct), isTrue);
      away = true;
      receiver.end('ERROR');
      expect(await until(() => built.length >= 3), isTrue);
      expect(player.lastState.error, isFalse);
      expect(player.lastState.buffering, isTrue);
      final loads = receiver.loads.length;
      away = false;
      expect(await until(() => receiver.loads.length > loads && player.lastState.playing && !player.lastState.buffering, seconds: 20), isTrue);
      expect(player.feed.value, RemoteFeed.direct);
      expect(steps().toSet(), {CastStreamStep.original});
    });

    test('a connection that breaks soon after it began goes through this app', () async {
      await cast(null, route: route);
      expect(await until(() => player.feed.value == RemoteFeed.direct), isTrue);
      receiver.end('ERROR');
      expect(await until(() => player.feed.value == RemoteFeed.throughApp), isTrue);
      expect(steps().toSet(), {CastStreamStep.original});
    });
  });

  test('a conversion counts from where it begins, and a seek starts another', () async {
    await cast(null, start: const Duration(minutes: 20), converted: true);
    expect(await until(() => player.lastState.position > const Duration(minutes: 20)), isTrue);
    expect(receiver.loads.single['currentTime'], 0);
    expect(media(0)['duration'], 2400);
    await player.seek(const Duration(minutes: 30));
    await player.seek(const Duration(minutes: 40));
    expect(player.lastState.position, const Duration(minutes: 40));
    expect(await until(() => receiver.loads.length == 2), isTrue);
    expect(built.last.$2, const Duration(minutes: 40));
    expect(receiver.commands, isNot(contains('SEEK')));
  });

  test('a conversion that begins at the keyframe before says where it is, and its subtitles go by the film', () async {
    await cast(
      null,
      start: const Duration(seconds: 393),
      converted: true,
      begins: const Duration(seconds: 384),
      subtitle: 3,
    );
    expect(player.lastState.position, const Duration(seconds: 393), reason: 'the place asked for until it plays');
    expect(await until(() => player.lastState.playing && !player.lastState.buffering), isTrue);
    expect(player.lastState.position.inSeconds, inInclusiveRange(384, 387));
    expect(await sidecar(0), contains('00:00:11.000 --> 00:00:13.000\nLater'), reason: '395 s, from 384');
    expect(receiver.loads.single['currentTime'], 0);
    expect(media(0)['duration'], 3600 - 384);
  });

  test('the subtitles of a stream with a clock of its own begin where it does', () async {
    await cast(null, start: const Duration(seconds: 393), converted: true, subtitle: 3);
    final text = await sidecar(0);
    expect(text, contains('00:00:02.000 --> 00:00:04.000\nLater'));
    expect(text, isNot(contains('Hello')), reason: 'over before the stream begins');
  });

  test('stopped before the device said anything of the film, it is stopped once it does', () {
    fakeAsync((async) {
      final receiver = FakeCastReceiver()..quietLoads = true;
      final link = MessageCastMediaLink(receiver);
      unawaited(link.load(const CastMediaLoad(url: 'film', contentType: 'video/mp4', title: 'Film')));
      var stopped = false;
      unawaited(link.stop().then((_) => stopped = true));
      async.elapse(const Duration(milliseconds: 200));
      expect((stopped, receiver.commands.contains('STOP')), (false, false));
      async.elapse(const Duration(seconds: 2));
      expect((stopped, receiver.commands.contains('STOP')), (true, true));
      unawaited(link.close(stopReceiver: false));
      async.flushMicrotasks();
    });
  });

  group('a conversion as a playlist of the whole film', () {
    late DirectRoute route;
    setUp(() => route = DirectRoute(resolve: (url) async => '$url?direct'));
    const start = Duration(minutes: 20);
    bool listed(int load) => (media(load)['contentId'] as String).contains('master.m3u8');

    test('has the film\'s own clock and length, and a seek in it is a seek', () async {
      await cast(null, start: start, converted: true, playlist: true, sharesSignIn: true, route: route, subtitle: 3);
      expect(await until(() => player.lastState.position > start), isTrue);
      expect(listed(0), isTrue);
      expect(media(0)['contentType'], 'application/x-mpegURL');
      expect(media(0)['hlsVideoSegmentFormat'], 'fmp4');
      expect(receiver.loads.single['currentTime'], 1200);
      expect(media(0)['duration'], 3600);
      expect(await sidecar(0), contains('Hello'), reason: 'from the start of the film');
      expect(player.transcoding, isTrue);
      await player.seek(const Duration(minutes: 5));
      expect(await until(() => receiver.position >= const Duration(minutes: 5)), isTrue);
      expect(await until(() => player.lastState.position < const Duration(minutes: 6)), isTrue);
      expect(receiver.loads, hasLength(1));
      expect(moved, 0, reason: 'nobody waits for a keyframe that is not needed');
    });

    test('comes from this app, which tells no one else what is in it', () async {
      await cast(null, start: start, converted: true, playlist: true, sharesSignIn: true, route: route);
      expect(media(0)['contentId'], isNot(contains(server.url(''))));
    });

    test('that the television does not play is one stream from then on', () async {
      final refused = <String?>{};
      await cast((load) => load == 1 ? CastVerdict.refuses : CastVerdict.plays,
          start: start, converted: true, playlist: true, sharesSignIn: true, route: route, refusedPlaylists: refused);
      expect(await until(() => receiver.loads.length == 2 && player.lastState.playing), isTrue);
      expect([listed(0), listed(1)], [true, false]);
      expect(moved, 1);
      expect(await until(() => !player.lastState.buffering), isTrue);
      expect(player.lastState.position.inSeconds, inInclusiveRange(1196, 1199), reason: 'on the keyframe');
      expect(built.map((b) => b.$1).toSet(), {CastStreamStep.original}, reason: 'nothing held against the film');
      expect(player.feed.value, RemoteFeed.direct);
      expect(refused, {'mkv/hevc'});
      player.updateTrackSelection();
      await player.loadVideo('', true);
      expect(listed(2), isFalse);
    });

    test('that broke before the television had read it is tried again another time, not at once', () async {
      final refused = <String?>{};
      await cast((load) => load.isOdd ? CastVerdict.hangs : CastVerdict.plays,
          play: false, converted: true, playlist: true, sharesSignIn: true, route: route, refusedPlaylists: refused);
      player.playlistLimit = const Duration(milliseconds: 400);
      receiver.loads.clear();
      await player.loadVideo('', true);
      expect(await until(() => receiver.loads.length == 2), isTrue);
      expect([listed(0), listed(1)], [true, false]);
      expect(refused, isEmpty);
    });

    test('that breaks off once it plays goes on as one stream, and is a playlist again after it', () async {
      final refused = <String?>{};
      await cast(null, start: start, converted: true, playlist: true, sharesSignIn: true, route: route, refusedPlaylists: refused);
      expect(await until(() => player.lastState.position > start), isTrue);
      receiver.end('ERROR');
      expect(await until(() => receiver.loads.length == 2 && !player.lastState.buffering), isTrue);
      expect([listed(0), listed(1)], [true, false]);
      expect(refused, isEmpty);
      await player.seek(const Duration(minutes: 30));
      expect(await until(() => receiver.loads.length == 3), isTrue);
      expect(listed(2), isTrue);
    });

    test('comes through this app piece by piece where the television has no way to the server', () async {
      await cast(null, start: start, converted: true, playlist: true, route: DirectRoute(resolve: (url) async => null));
      expect(await until(() => player.feed.value == RemoteFeed.throughApp), isTrue);
      expect(listed(0), isTrue);
      expect(moved, 0);
    });

    test('is not for one that gets there but may not have the sign-in', () async {
      await cast(null, start: start, converted: true, playlist: true, route: route);
      expect(listed(0), isFalse);
      expect(moved, 1);
      expect(await until(() => player.feed.value == RemoteFeed.direct), isTrue);
    });
  });

  test('a seek in the file is a seek', () async {
    await cast(null);
    await until(() => player.lastState.position > const Duration(milliseconds: 300));
    await player.seek(const Duration(minutes: 5));
    expect(await until(() => receiver.position >= const Duration(minutes: 5)), isTrue);
    expect(await until(() => player.lastState.position > const Duration(minutes: 5)), isTrue);
    expect(receiver.loads, hasLength(1));
  });

  test('a step back and a subtitle picked right after it: the film goes on from the step', () async {
    const start = Duration(minutes: 20);
    await cast(null, start: start);
    expect(await until(() => player.lastState.position > start), isTrue);
    await player.pause();
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    receiver.slowSeeks = true;
    final place = player.lastState.position - const Duration(seconds: 10);
    await player.seek(place);
    // Long enough for the device to say where it was once more.
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect((player.lastState.position - place).abs(), lessThan(const Duration(seconds: 1)));
    player.updateTrackSelection(subtitleStreamIndex: 6);
    await player.loadVideo('', false, startPosition: player.lastState.position);
    expect((built.last.$2 - place).abs(), lessThan(const Duration(seconds: 1)));
  });

  for (final verdict in [CastVerdict.refuses, CastVerdict.breaks, CastVerdict.noPicture]) {
    test('a file that ${verdict.name} is converted, and the next episode is at once', () async {
      await cast(withTheFile(verdict), start: const Duration(minutes: 20));
      expect(await until(() => player.transcoding == true && !player.lastState.buffering), isTrue);
      // Giving up it says the same of a network that broke: once more, then.
      final tries = verdict == CastVerdict.noPicture ? 1 : 2;
      expect(steps(), [...List.filled(tries, CastStreamStep.original), CastStreamStep.keepVideo]);
      expect(built.last.$2.inMinutes, 20);
      expect(player.lastState.error, isFalse);
      expect(player.transcoding, isTrue);
      expect(ended, 0);

      await until(() => player.lastState.position > const Duration(minutes: 20, seconds: 9));
      player.updateTrackSelection();
      await player.loadVideo('', true);
      expect(receiver.loads, hasLength(tries + 2));
      expect(player.transcoding, isTrue);
    });
  }

  test('a lower quality is for the film it was picked for, not the next one', () async {
    await cast((_) => CastVerdict.plays);
    await player.setMaxBitrate(420000);
    expect(cap, 420000);
    player.updateTrackSelection(maxBitrate: 1000000000);
    await player.loadVideo('', true);
    expect(cap, 1000000000);
  });

  test('a device that never tells of a picture is left to play', () async {
    await cast((_) => CastVerdict.noPicture);
    expect(await until(() => receiver.loads.length == 3, seconds: 12), isTrue);
    expect(await until(() => player.lastState.position > const Duration(seconds: 4), seconds: 8), isTrue);
    expect(receiver.loads, hasLength(3));
    expect(player.lastState.error, isFalse);
  });

  test('a file it never begins gets the next step', () async {
    await cast((load) => load == 1 ? CastVerdict.hangs : CastVerdict.plays, play: false);
    player.startLimit = const Duration(milliseconds: 500);
    await player.loadVideo('', true);
    expect(await until(() => player.lastState.playing && !player.lastState.buffering), isTrue);
  });

  for (final play in [true, false]) {
    test('${play ? 'play' : 'pause'} pressed while it loads is done once it can be', () async {
      await cast(null);
      receiver.quietLoads = true;
      await player.loadVideo('', !play, startPosition: const Duration(minutes: 1));
      await (play ? player.play() : player.pause());
      expect(receiver.commands.last, 'LOAD', reason: 'the device takes neither yet');
      expect(await until(() => receiver.commands.last == (play ? 'PLAY' : 'PAUSE')), isTrue);
      expect(await until(() => player.lastState.playing == play && !player.lastState.buffering), isTrue);
      final at = player.lastState.position;
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(player.lastState.playing, play);
      expect(player.lastState.position > at, play);
      expect(receiver.commands.where((command) => command == 'PLAY' || command == 'PAUSE'), hasLength(1));
    });
  }

  test('nothing plays: said once, after every step', () async {
    await cast((_) => CastVerdict.refuses);
    expect(await until(() => player.lastState.error, seconds: 20), isTrue);
    expect(steps().toSet().toList(), CastStreamStep.values);
    expect(player.lastState.buffering, isFalse);
    expect(ended, 0);
  });

  test('the end of the item is its end', () async {
    await cast(null, start: const Duration(minutes: 59, seconds: 40));
    await until(() => player.lastState.position > const Duration(minutes: 59, seconds: 40, milliseconds: 500));
    receiver.end('FINISHED');
    expect(await until(() => player.lastState.completed), isTrue);
    expect(player.lastState.position, const Duration(hours: 1));
    expect(ended, 0);
  });

  test('stopped by the television or another phone ends the cast, and leaves theirs alone', () async {
    await cast(null);
    await until(() => player.lastState.position > const Duration(milliseconds: 500));
    receiver.end('INTERRUPTED');
    expect(await until(() => ended == 1), isTrue);
    await player.dispose();
    expect(receiver.closedWithStop, isFalse);
  });

  test('our own stop is not taken for someone else\'s', () async {
    await cast(null);
    await until(() => player.lastState.position > const Duration(milliseconds: 500));
    await player.stop();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(ended, 0);
    receiver.link(CastLinkEvent.ended);
    expect(await until(() => ended == 1), isTrue);
  });

  test('a text subtitle rides along as WebVTT, and goes off without a reload', () async {
    await cast(null, subtitle: 3);
    final track = (media(0)['tracks'] as List).single as Map<String, dynamic>;
    expect(track['trackContentType'], 'text/vtt');
    expect(receiver.loads.single['activeTrackIds'], [1]);
    // In the app's look, and in a new one without another load.
    expect((media(0)['textTrackStyle'] as Map)['edgeType'], 'OUTLINE');
    expect(await until(() => player.lastState.playing), isTrue);
    player.applySubtitleSettings(const SubtitleSettingsModel(fontSize: 90));
    expect(await until(() => receiver.commands.contains('EDIT_TRACKS_INFO')), isTrue);
    expect(receiver.loads, hasLength(1));
  });

  test('the same text back on needs no reload, a corrected one does', () async {
    SubStreamModel sub(int index) => SubStreamModel.no().copyWith(index: index);
    final model = _NoPlaybackModel();
    await cast(null, subtitle: 3);
    expect(await until(() => player.lastState.playing), isTrue);
    int edits() => receiver.commands.where((command) => command == 'EDIT_TRACKS_INFO').length;
    await player.setSubtitleTrack(sub(-1), model);
    expect(await until(() => edits() == 1), isTrue);
    await player.setSubtitleTrack(sub(3), model);
    expect(await until(() => edits() == 2), isTrue);
    expect(receiver.loads, hasLength(1));

    await player.setSubtitleTrack(sub(-1), model);
    text = '1\n00:00:03,000 --> 00:00:04,500\nHello, you\n';
    await player.setSubtitleTrack(sub(3), model);
    expect(await until(() => receiver.loads.length == 2), isTrue);
    expect(await sidecar(1), contains('00:00:03.000'));
  });

  test('what a device did not play is kept once the stream after it plays, and holds from the start', () async {
    final kept = <String, CastStreamStep>{};
    RemoteStream stream(CastStreamStep step) => RemoteStream('x', transcoding: false, format: 'mkv/hevc', step: step);
    final ladder = RemoteStreamLadder(onLearned: (format, step) => kept[format] = step);
    await ladder.open((step) async => stream(step));
    expect(ladder.failed(), isTrue);
    expect(kept, isEmpty);
    // Given up on, or the network came back for another film: nothing learned.
    ladder.newItem();
    ladder.played();
    expect(kept, isEmpty);

    final second = RemoteStreamLadder(onLearned: (format, step) => kept[format] = step);
    await second.open((step) async => stream(step));
    expect(second.onceMore(StreamFailure.refused), isTrue);
    expect(second.onceMore(StreamFailure.refused), isFalse);
    second.failed(StreamFailure.refused);
    await second.open((step) async => stream(step));
    second.played();
    expect(kept, {'mkv/hevc': CastStreamStep.keepVideo});

    final later = RemoteStreamLadder(learned: kept);
    expect((await later.open((step) async => stream(step)))!.step, CastStreamStep.keepVideo);
  });

  test('what the network or the server broke off is held against nothing, however often', () async {
    final kept = <String, CastStreamStep>{};
    RemoteStream stream(CastStreamStep step) => RemoteStream('x', transcoding: false, format: 'mkv/hevc', step: step);
    final ladder = RemoteStreamLadder(onLearned: (format, step) => kept[format] = step);
    for (var i = 0; i < 3; i++) {
      expect((await ladder.open((step) async => stream(step)))!.step, CastStreamStep.original);
      ladder.failed(StreamFailure.feed);
      expect((await ladder.open((step) async => stream(step)))!.step, CastStreamStep.keepVideo);
      ladder.played();
    }
    expect(kept, isEmpty);
  });

  test('SRT becomes WebVTT', () {
    expect(
      LocalMediaProxy.srtToVtt('\uFEFF1\r\n00:00:01,000 --> 00:00:02,500\r\nHello, you 00:00:01,000\r\n'),
      'WEBVTT\n\n1\n00:00:01.000 --> 00:00:02.500\nHello, you 00:00:01,000\n',
    );
  });
}
