import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/testing.dart';
import 'package:pgs_subtitles/pgs_subtitles.dart';

import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/subtitles/pgs_subtitles_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/base_player.dart';

import '../packages/pgs_subtitles/test/support/vobsub_writer.dart';
import 'dpad/dpad_fakes.dart';

SubStreamModel _sub(int index, String codec, {String? url}) => SubStreamModel(
  name: 'eng',
  id: '$index',
  title: 'eng',
  displayTitle: 'ENG - $codec',
  language: 'eng',
  codec: codec,
  isDefault: false,
  isExternal: url != null,
  index: index,
  url: url,
);

PlaybackModel _playing(List<SubStreamModel> subs, {String? mediaUrl, String id = 'film'}) {
  final streams = MediaStreamsModel(
    defaultAudioStreamIndex: -1,
    defaultSubStreamIndex: subs.first.index,
    versionStreams: [
      VersionStreamModel(
        name: 'main',
        index: 0,
        id: 'source',
        defaultAudioStreamIndex: -1,
        defaultSubStreamIndex: subs.first.index,
        videoStreams: const [],
        audioStreams: const [],
        subStreams: subs,
      ),
    ],
  );
  return DirectPlaybackModel(
    item: MovieModel(
      originalTitle: 'Film',
      premiereDate: DateTime(2019),
      sortName: 'Film',
      status: '',
      name: 'Film',
      id: id,
      overview: const OverviewModel(),
      userData: const UserData(),
      parentId: null,
      playlistId: null,
      images: null,
      childCount: null,
      primaryRatio: null,
      parentImages: null,
      mediaStreams: streams,
      canDownload: null,
      canDelete: null,
    ),
    media: Media(url: mediaUrl ?? id),
    mediaStreams: streams,
  );
}

/// A .sup with one white line from 1 s to 2 s.
Uint8List _sup() {
  final out = BytesBuilder();
  void segment(int type, int pts, List<int> body) => out.add([
    0x50, 0x47, (pts >> 24) & 0xff, (pts >> 16) & 0xff, (pts >> 8) & 0xff, pts & 0xff, 0, 0, 0, 0, //
    type, body.length >> 8, body.length & 0xff, ...body,
  ]);
  const start = 90000, end = 180000;
  final rle = encodePgsRle(Uint8List(8 * 2)..fillRange(0, 16, 1), 8, 2);
  final length = rle.length + 4;
  segment(0x16, start, [7, 128, 4, 56, 0x10, 0, 1, 0x80, 0, 0, 1, 0, 0, 0, 0, 0, 100, 3, 132]);
  segment(0x14, start, [0, 0, 1, 235, 128, 128, 255]);
  segment(0x15, start, [0, 0, 0, 0xC0, length >> 16, (length >> 8) & 0xff, length & 0xff, 0, 8, 0, 2, ...rle]);
  segment(0x80, start, []);
  segment(0x16, end, [7, 128, 4, 56, 0x10, 0, 2, 0x00, 0, 0, 0]);
  segment(0x80, end, []);
  return out.toBytes();
}

/// A player that only notes which subtitle it was told to show (-1: none);
/// no track named is the model's own, as for a real player.
class _RecordingPlayer extends BasePlayer {
  _RecordingPlayer({this.needsBitmapOverlay = false, this.serverDrawsUnreadablePictures = false});

  final List<int> picks = [];

  @override
  final bool needsBitmapOverlay;

  @override
  final bool serverDrawsUnreadablePictures;

  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async {
    final shown = (model ?? playbackModel.defaultSubStream)?.index ?? -1;
    picks.add(shown);
    return shown;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Notes each stream asked for again, with the subtitle it was for, and
/// which of them the server was to draw in.
class _Reloads extends PlaybackModelHelper {
  _Reloads(Ref ref) : super(ref: ref);

  final List<(int?, bool, bool)> asked = [];

  @override
  Future<void> shouldReload(PlaybackModel playbackModel, {bool isLocalTrackSwitch = false, bool playerHasPicks = false}) async {
    final sub = playbackModel.mediaStreams?.currentSubStream?.index;
    final serverDraws = ref.read(pgsSubtitlesProvider.notifier).serverDraws(
          playbackModel.item.id,
          playbackModel.mediaSourceId,
          sub,
        );
    asked.add((sub, isLocalTrackSwitch, serverDraws));
  }
}

/// The test binding answers every request itself; this does not.
class _RealHttp extends HttpOverrides {}

/// A server whose answers never end by themselves.
class _Trickle {
  int asked = 0;
  int open = 0;
  bool _finished = false;

  http.StreamedResponse answer() {
    asked++;
    _finished = false;
    late final StreamController<List<int>> bytes;
    Timer? sending;
    bytes = StreamController(
      onListen: () {
        open++;
        bytes.add(_sup());
        sending = Timer.periodic(const Duration(milliseconds: 10), (_) {
          if (!_finished) return bytes.add(const [0]);
          sending?.cancel();
          bytes.close();
        });
      },
      onCancel: () {
        open--;
        sending?.cancel();
      },
    );
    return http.StreamedResponse(bytes.stream, 200);
  }

  void finish() => _finished = true;
}

class _Player extends VideoPlayerNotifier {
  _Player(super.ref, BasePlayer player) {
    state = MediaControlsWrapper(ref: ref)..debugPlayer = player;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late Directory folder;

  // A read that failed for now is asked again by itself, twice, at once.
  final retryDelays = PgsSubtitlesNotifier.retryDelays;
  setUpAll(() => PgsSubtitlesNotifier.retryDelays = const [Duration(milliseconds: 20), Duration(milliseconds: 20)]);
  tearDownAll(() => PgsSubtitlesNotifier.retryDelays = retryDelays);
  int attempts() => 1 + PgsSubtitlesNotifier.retryDelays.length;

  setUp(() {
    container = ProviderContainer(
      overrides: [
        userProvider.overrideWith(AdminUser.new),
        // Nothing is asked of it: the address is only built.
        serverUrlProvider.overrideWith((ref) => 'http://media.invalid:8096'),
      ],
    );
    folder = Directory.systemTemp.createTempSync('pgs_provider_test');
  });

  tearDown(() {
    container.dispose();
    folder.deleteSync(recursive: true);
  });

  PgsSubtitlesNotifier notifier() => container.read(pgsSubtitlesProvider.notifier);

  test('DVD stays with the player when it can draw its own pictures', () {
    final text = _sub(2, 'subrip');
    final dvd = _sub(3, 'dvdsub');
    final playing = _playing([text, dvd]);
    expect(notifier().sourceFor(playing, text), isNull);
    expect(notifier().sourceFor(playing, dvd), isNull);
    expect(notifier().sourceFor(playing, SubStreamModel.no()), isNull);
    expect(notifier().take(playing, text), isFalse);
    expect(container.read(pgsSubtitlesProvider).active, isFalse);
  });

  test('direct TV output requests the selected DVD stream from the current version', () {
    for (final codec in ['DVDSUB', 'vobsub', 'dvd_subtitle']) {
      final dvd = _sub(3, codec);
      final source = notifier().sourceFor(_playing([dvd]), dvd, includeDvd: true)!;
      final uri = Uri.parse(source.location);
      expect(uri.path, '/Videos/film/source/Subtitles/3/0/Stream.dvdsub');
      expect(uri.queryParameters.keys, containsAll(['ApiKey', 'api_key']));
      expect(notifier().sourceFor(_playing([dvd]), SubStreamModel.no(), includeDvd: true), isNull);
    }
  });

  test('a PGS track in the video is read from the server, untouched, with both token names', () {
    final pgs = _sub(4, 'PGSSUB');
    final source = notifier().sourceFor(_playing([pgs]), pgs)!;
    final uri = Uri.parse(source.location);
    expect(uri.path, '/Videos/film/source/Subtitles/4/0/Stream.pgssub');
    expect(uri.queryParameters.keys, containsAll(['ApiKey', 'api_key']));
  });

  test('a picture track the server draws into the video is not drawn again on top', () {
    // What a browser is given for every picture subtitle: a transcode with
    // the track burned in.
    const burned = 'http://media.invalid:8096/videos/film/master.m3u8?MediaSourceId=source'
        '&SubtitleStreamIndex=4&SubtitleMethod=Encode&ApiKey=k';
    final pgs = _sub(4, 'pgssub');
    final dvd = _sub(4, 'dvdsub');
    expect(notifier().sourceFor(_playing([pgs], mediaUrl: burned), pgs), isNull);
    expect(notifier().sourceFor(_playing([dvd], mediaUrl: burned), dvd, includeDvd: true), isNull);
    expect(notifier().take(_playing([pgs], mediaUrl: burned), pgs), isFalse);
    expect(container.read(pgsSubtitlesProvider).active, isFalse);
    // Lower case, and without a track index, still names the pick.
    const anyTrack = 'http://media.invalid:8096/videos/film/master.m3u8?subtitlemethod=encode';
    expect(notifier().sourceFor(_playing([pgs], mediaUrl: anyTrack), pgs), isNull);
    // Another track burned in, or a subtitle the server hands out as a file
    // or inside the stream: this one is still the app's to draw.
    final other = _sub(5, 'pgssub');
    expect(notifier().sourceFor(_playing([pgs, other], mediaUrl: burned), other), isNotNull);
    for (final method in ['External', 'Embed']) {
      final url = burned.replaceFirst('Encode', method);
      expect(notifier().sourceFor(_playing([pgs], mediaUrl: url), pgs), isNotNull);
    }
  });

  test('a .sup on this device is read from the file, and drawn once read', () async {
    final file = File('${folder.path}/film.eng.sup')..writeAsBytesSync(_sup());
    final pgs = _sub(5, 'pgssub', url: file.path);
    final playing = _playing([pgs]);
    expect(notifier().sourceFor(playing, pgs)!.location, file.path);
    // The player draws it while it is read.
    expect(notifier().take(playing, pgs), isFalse);
    expect(container.read(pgsSubtitlesProvider).loading, isTrue);
    expect(container.read(pgsSubtitlesProvider).active, isFalse);
    for (var i = 0; i < 100 && container.read(pgsSubtitlesProvider).timeline == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final timeline = container.read(pgsSubtitlesProvider).timeline!;
    expect(container.read(pgsSubtitlesProvider).active, isTrue);
    expect(timeline.sets.single.start, const Duration(seconds: 1));
    expect(timeline.sets.single.end, const Duration(seconds: 2));
    expect(timeline.canvasSize, (1920, 1080));
    expect(timeline.sets.single.objects.single.y, 900);
    // Picking it again keeps what was read.
    expect(notifier().take(playing, pgs), isTrue);
    expect(container.read(pgsSubtitlesProvider).timeline, same(timeline));
    // Another track hands the drawing back to the player.
    expect(notifier().take(playing, _sub(2, 'subrip')), isFalse);
    expect(container.read(pgsSubtitlesProvider).active, isFalse);
  });

  test('a track that cannot be read goes back to the player, and stays there', () async {
    final file = File('${folder.path}/broken.sup')..writeAsBytesSync(List.filled(64, 7));
    final pgs = _sub(6, 'pgssub', url: file.path);
    final playing = _playing([pgs]);
    expect(notifier().take(playing, pgs), isFalse);
    for (var i = 0; i < 100 && container.read(pgsSubtitlesProvider).loading; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(container.read(pgsSubtitlesProvider).active, isFalse);
    expect(notifier().take(playing, pgs), isFalse);
  });

  test('a cast device or a player in its own screen draws its own', () async {
    final file = File('${folder.path}/film.sup')..writeAsBytesSync(_sup());
    final pgs = _sub(4, 'pgssub', url: file.path);
    expect(notifier().take(_playing([pgs]), pgs), isFalse);
    expect(container.read(pgsSubtitlesProvider).loading, isTrue);
    expect(notifier().release(), isFalse);
    expect(container.read(pgsSubtitlesProvider).loading, isFalse);
    expect(container.read(pgsSubtitlesProvider).active, isFalse);
    // The read under way comes back to nothing.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(container.read(pgsSubtitlesProvider).active, isFalse);
  });

  // Twelve Monkeys: an English .srt next to the film, and 18 PGS tracks in
  // it. The first time one of those is asked of the server, it extracts
  // every subtitle track from the whole remux - half a minute on the night
  // it was found - and the app had told mpv "no subtitle" for all of it:
  // the first pick showed nothing, a pick after the extraction did.
  group('a PGS track picked before the app has read it', () {
    late _RecordingPlayer player;
    late ProviderContainer playing;
    late Completer<void> serverDone;
    var requests = 0;
    final srt = _sub(0, 'subrip', url: 'http://media.invalid:8096/Videos/film/source/Subtitles/0/0/Stream.srt');
    final pgs = [for (var i = 5; i <= 22; i++) _sub(i, 'PGSSUB')];
    final film = _playing([srt, ...pgs]);

    setUp(() {
      player = _RecordingPlayer();
      requests = 0;
      serverDone = Completer<void>();
      playing = ProviderContainer(
        overrides: [
          userProvider.overrideWith(AdminUser.new),
          serverUrlProvider.overrideWith((ref) => 'http://media.invalid:8096'),
          videoPlayerProvider.overrideWith((ref) => _Player(ref, player)),
        ],
      );
      playing.read(playBackModel.notifier).state = film;
    });

    tearDown(() => playing.dispose());

    Future<T> withServer<T>(Future<T> Function() body) => http.runWithClient(
          body,
          () => MockClient((request) async {
            requests++;
            await serverDone.future;
            return http.Response.bytes(_sup(), 200);
          }),
        );

    MediaControlsWrapper wrapper() => playing.read(videoPlayerProvider);
    PgsSubtitles pgsState() => playing.read(pgsSubtitlesProvider);

    Future<void> settle() async {
      for (var i = 0; i < 50; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    test('the player draws it until it is read, then hands it to the app', () async {
      await withServer(() async {
        await wrapper().setSubtitleTrack(pgs.first, film);
        // mpv has the track in the video it is playing: on at once.
        expect(player.picks, [5]);
        expect(pgsState().loading, isTrue);
        expect(pgsState().active, isFalse, reason: 'the layer leaves the player its subtitles');

        serverDone.complete();
        await settle();
        expect(pgsState().active, isTrue);
        expect(player.picks, [5, -1], reason: 'read: the app draws it, the player no longer');
      });
    });

    test('picked away and back while it is read: one read, and the app draws it after', () async {
      await withServer(() async {
        await wrapper().setSubtitleTrack(pgs.first, film);
        await wrapper().setSubtitleTrack(srt, film);
        await wrapper().setSubtitleTrack(pgs.first, film);
        expect(player.picks, [5, 0, 5]);
        serverDone.complete();
        await settle();
        expect(requests, 1);
        expect(pgsState().active, isTrue);
        expect(player.picks.last, -1);

        // Read once, picked again later: the app's at once.
        await wrapper().setSubtitleTrack(srt, film);
        await wrapper().setSubtitleTrack(pgs.first, film);
        expect(player.picks.sublist(player.picks.length - 2), [0, -1]);
        expect(requests, 1);
      });
    });

    test('read after another track was picked: that track stays on', () async {
      await withServer(() async {
        await wrapper().setSubtitleTrack(pgs.first, film);
        await wrapper().setSubtitleTrack(srt, film);
        serverDone.complete();
        await settle();
        expect(pgsState().active, isFalse);
        expect(player.picks, [5, 0]);
      });
    });

    // Autoplay on a television: the next episode's track was read only at
    // the switch, and the TV's player cannot draw a picture subtitle, so the
    // episode played on with the track picked and nothing on screen for as
    // long as the server took to extract it.
    test('the next episode\'s track, read ahead as this one ends, is the app\'s from the first pick', () async {
      await withServer(() async {
        final next = _playing([pgs.first, srt], id: 'next');
        wrapper().readSubtitlesAhead(next);
        serverDone.complete();
        await settle();
        expect(pgsState().key, isNull, reason: 'nothing is drawn before it plays');

        playing.read(playBackModel.notifier).state = next;
        await wrapper().setSubtitleTrack(null, next);
        expect(pgsState().active, isTrue);
        expect(player.picks, [-1], reason: 'the app draws it at once, the player never needs to');
        expect(requests, 1);
      });
    });

    test('a track the server could not hand over ahead is asked for again at its pick', () async {
      var answers = 0;
      await http.runWithClient(
        () async {
          final next = _playing([pgs.first, srt], id: 'next');
          wrapper().readSubtitlesAhead(next);
          await settle();
          playing.read(playBackModel.notifier).state = next;
          await wrapper().setSubtitleTrack(null, next);
          await settle();
          expect(answers, 2);
          expect(pgsState().active, isTrue);
          expect(player.picks, [5, -1]);
        },
        () => MockClient((request) async {
          answers++;
          return answers == 1 ? http.Response('', 500) : http.Response.bytes(_sup(), 200);
        }),
      );
    });

    group('what is read leaves again', () {
      setUp(() {
        serverDone.complete();
        PgsSubtitlesNotifier.endedAfter = const Duration(milliseconds: 100);
        PgsSubtitlesNotifier.unwantedFor = const Duration(milliseconds: 100);
      });
      tearDown(() {
        PgsSubtitlesNotifier.endedAfter = const Duration(seconds: 10);
        PgsSubtitlesNotifier.unwantedFor = const Duration(seconds: 5);
      });

      PgsSubtitlesNotifier notifier() => playing.read(pgsSubtitlesProvider.notifier);
      bool kept(int index, {String item = 'film'}) => notifier().readAlready(item, 'source', index) != null;
      void plays(PlaybackModel? model) => playing.read(playBackModel.notifier).state = model;

      test('once playback has ended, and is read again on the next play', () async {
        await withServer(() async {
          await wrapper().setSubtitleTrack(pgs.first, film);
          await settle();
          expect(kept(5), isTrue);
          plays(null);
          await settle();
          expect(kept(5), isFalse);

          plays(film);
          await wrapper().setSubtitleTrack(pgs.first, film);
          await settle();
          expect(pgsState().active, isTrue);
          expect(requests, 2);
        });
      });

      test('not between two loads: a track read ahead is there for its episode', () async {
        await withServer(() async {
          await wrapper().setSubtitleTrack(pgs.first, film);
          final next = _playing([pgs.first, srt], id: 'next');
          wrapper().readSubtitlesAhead(next);
          await settle();
          plays(null);
          await Future<void>.delayed(const Duration(milliseconds: 20));
          plays(next);
          await settle();
          await wrapper().setSubtitleTrack(null, next);
          expect(pgsState().active, isTrue);
          expect(requests, 2);
        });
      });

      test('memory short: the track drawn and the one read ahead stay, the one before goes', () async {
        await withServer(() async {
          final next = _playing([pgs.first, srt], id: 'next');
          await wrapper().setSubtitleTrack(pgs[0], film);
          await settle();
          await wrapper().setSubtitleTrack(pgs[1], film);
          await settle();
          expect(kept(5) && kept(6), isTrue, reason: 'switching back is instant');
          WidgetsBinding.instance.handleMemoryPressure();
          expect(kept(5), isFalse);
          expect(kept(6), isTrue);
          wrapper().readSubtitlesAhead(next);
          await settle();
          WidgetsBinding.instance.handleMemoryPressure();
          expect(kept(6) && kept(5, item: 'next'), isTrue);
          expect(pgsState().active, isTrue);
        });
      });

      /// A server that sends a track bit by bit, for as long as anyone reads.
      Future<void> slowly(Future<void> Function(_Trickle server) body) async {
        final server = _Trickle();
        await http.runWithClient(() => body(server), () => MockClient.streaming((_, _) async => server.answer()));
        server.finish();
      }

      test('a download nobody wants is stopped, and a later pick starts it afresh', () async {
        await slowly((server) async {
          await wrapper().setSubtitleTrack(pgs.first, film);
          await settle();
          expect(server.open, 1);
          await wrapper().setSubtitleTrack(srt, film);
          await settle();
          expect(server.open, 0, reason: 'its answer was let go of');
          await wrapper().setSubtitleTrack(pgs.first, film);
          await settle();
          expect((server.asked, server.open), (2, 1));
          server.finish();
          await settle();
          expect(pgsState().active, isTrue);
        });
      });

      test('the film stopped: its download too', () async {
        await slowly((server) async {
          await wrapper().setSubtitleTrack(pgs.first, film);
          await settle();
          plays(null);
          await settle();
          expect((server.asked, server.open), (1, 0));
        });
      });

      test('picked away and back at once: the same download goes on', () async {
        await slowly((server) async {
          await wrapper().setSubtitleTrack(pgs.first, film);
          await settle();
          await wrapper().setSubtitleTrack(srt, film);
          await Future<void>.delayed(const Duration(milliseconds: 30));
          await wrapper().setSubtitleTrack(pgs.first, film);
          await settle();
          expect((server.asked, server.open), (1, 1));
        });
      });

      test('a track read ahead goes on through the change of episode, until another is picked', () async {
        await slowly((server) async {
          final next = _playing([pgs.first, srt], id: 'next');
          wrapper().readSubtitlesAhead(next);
          await settle();
          plays(next);
          await settle();
          expect((server.asked, server.open), (1, 1));
          await wrapper().setSubtitleTrack(srt, next);
          await settle();
          expect(server.open, 0);
        });
      });

      test('a request still waiting for its answer is never dropped', () async {
        serverDone = Completer<void>();
        await withServer(() async {
          await wrapper().setSubtitleTrack(pgs.first, film);
          await wrapper().setSubtitleTrack(srt, film);
          await settle();
          await wrapper().setSubtitleTrack(pgs.first, film);
          serverDone.complete();
          await settle();
          expect(requests, 1);
          expect(pgsState().active, isTrue);
        });
      });

      test('a real connection is closed when its download is stopped', () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final sup = _sup();
        var gone = false;
        server.listen((request) async {
          final response = request.response..bufferOutput = false;
          unawaited(response.done.then((_) => gone = true, onError: (_) => gone = true));
          // Damage is skipped over by the reader, so any bytes will do.
          for (var i = 0; !gone && i < 500; i++) {
            response.add(sup);
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
          if (!gone) await response.close();
        });
        final real = ProviderContainer(
          overrides: [
            userProvider.overrideWith(AdminUser.new),
            serverUrlProvider.overrideWith((ref) => 'http://127.0.0.1:${server.port}'),
            videoPlayerProvider.overrideWith((ref) => _Player(ref, player)),
          ],
        );
        await http.runWithClient(() async {
          real.read(playBackModel.notifier).state = film;
          await real.read(videoPlayerProvider).setSubtitleTrack(pgs.first, film);
          await settle();
          expect(gone, isFalse);
          await real.read(videoPlayerProvider).setSubtitleTrack(srt, film);
          await settle();
          expect(gone, isTrue);
        }, () => IOClient(HttpOverrides.runWithHttpOverrides(HttpClient.new, _RealHttp())));
        real.dispose();
        await server.close(force: true);
      });
    });

    test('a track the server cannot hand over stays with the player', () async {
      await http.runWithClient(
        () async {
          await wrapper().setSubtitleTrack(pgs[3], film);
          await settle();
          expect(pgsState().active, isFalse);
          expect(pgsState().loading, isFalse);
          expect(player.picks, [8]);
        },
        () => MockClient((request) async => http.Response('', 500)),
      );
    });

    // A television's player cannot draw it meanwhile: a track given up for
    // good after one server error stayed blank all session.
    test('a server error is not held against the track: read again on the next pick', () async {
      var answers = 0;
      await http.runWithClient(
        () async {
          await wrapper().setSubtitleTrack(pgs[3], film);
          await settle();
          expect(answers, attempts());
          await wrapper().setSubtitleTrack(srt, film);
          await wrapper().setSubtitleTrack(pgs[3], film);
          await settle();
          expect(answers, attempts() + 1);
          expect(pgsState().active, isTrue);
        },
        () => MockClient((request) async {
          answers++;
          return answers <= attempts() ? http.Response('', 503) : http.Response.bytes(_sup(), 200);
        }),
      );
    });

    test('the player draws it meanwhile: nothing says it is being read', () async {
      await withServer(() async {
        await wrapper().setSubtitleTrack(pgs.first, film);
        expect(pgsState().loading, isTrue);
        expect(pgsState().waiting, isFalse);
        serverDone.complete();
        await settle();
      });
    });
  });

  // A television hands the decoded frames straight to the screen, where
  // mpv cannot draw a DVD's subpictures: the app reads the track from the
  // server (Stream.dvdsub, a subtitle-only Matroska file) and draws it.
  group('a DVD track on a direct television output', () {
    late _RecordingPlayer player;
    late ProviderContainer playing;
    late Completer<void> serverDone;
    late http.Response Function(Uri) reply;
    var requests = 0;
    final srt = _sub(0, 'subrip', url: 'http://media.invalid:8096/Videos/film/source/Subtitles/0/0/Stream.srt');
    final dvd = _sub(3, 'dvdsub');
    final other = _sub(4, 'dvdsub');
    final film = _playing([srt, dvd, other]);
    final track = matroska(
      clusters: [
        (1000, blockGroup(1, 0, spu([1, 1, 2, 2], 2), duration: 1000)),
      ],
    );

    setUp(() {
      player = _RecordingPlayer(needsBitmapOverlay: true);
      requests = 0;
      serverDone = Completer<void>()..complete();
      reply = (_) => http.Response.bytes(track, 200);
      playing = ProviderContainer(
        overrides: [
          userProvider.overrideWith(_SwitchingUser.new),
          serverUrlProvider.overrideWith((ref) => 'http://media.invalid:8096'),
          videoPlayerProvider.overrideWith((ref) => _Player(ref, player)),
        ],
      );
      playing.read(playBackModel.notifier).state = film;
    });

    tearDown(() => playing.dispose());

    Future<T> withServer<T>(Future<T> Function() body) => http.runWithClient(
          body,
          () => MockClient((request) async {
            requests++;
            await serverDone.future;
            return reply(request.url);
          }),
        );

    MediaControlsWrapper wrapper() => playing.read(videoPlayerProvider);
    PgsSubtitles pgsState() => playing.read(pgsSubtitlesProvider);

    Future<void> settle() async {
      for (var i = 0; i < 50; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    test('read from the server and drawn by the app; mpv is told no subtitle', () async {
      await withServer(() async {
        await wrapper().setSubtitleTrack(dvd, film);
        await settle();
        expect(pgsState().active, isTrue);
        expect(pgsState().timeline!.sets.single.stretchToVideo, isTrue);
        expect(player.picks, [3, -1]);
        expect(requests, 1);
      });
    });

    test('a stream the server burns the track into is not drawn again: the app lets go of it', () async {
      // What a recovery's transcode step (or any reload into a conversion)
      // can come back with: this track encoded into the picture. Another
      // track burned in leaves this one the app's to draw.
      const burnedUrl = 'http://media.invalid:8096/videos/film/master.m3u8?MediaSourceId=source'
          '&SubtitleStreamIndex=3&SubtitleMethod=Encode';
      final burned = _playing([srt, dvd, other], mediaUrl: burnedUrl);
      final otherBurned = _playing([srt, dvd, other], mediaUrl: burnedUrl.replaceFirst('Index=3', 'Index=4'));
      await withServer(() async {
        await wrapper().setSubtitleTrack(dvd, film);
        await settle();
        expect(pgsState().active, isTrue);

        playing.read(playBackModel.notifier).state = burned;
        await wrapper().setSubtitleTrack(dvd, burned);
        await settle();
        expect(pgsState().active, isFalse);
        expect(pgsState().key, isNull);
        // The player is handed the track (the server's picture carries it).
        expect(player.picks.last, 3);

        playing.read(playBackModel.notifier).state = otherBurned;
        await wrapper().setSubtitleTrack(dvd, otherBurned);
        await settle();
        expect(pgsState().active, isTrue);
        expect(player.picks.last, -1);
        // Drawn from the cache: no second read.
        expect(requests, 1);
      });
    });

    test('a player that draws its own keeps the track', () async {
      final own = _RecordingPlayer();
      final container = ProviderContainer(
        overrides: [
          userProvider.overrideWith(AdminUser.new),
          serverUrlProvider.overrideWith((ref) => 'http://media.invalid:8096'),
          videoPlayerProvider.overrideWith((ref) => _Player(ref, own)),
        ],
      );
      addTearDown(container.dispose);
      container.read(playBackModel.notifier).state = film;
      await withServer(() async {
        await container.read(videoPlayerProvider).setSubtitleTrack(dvd, film);
        await settle();
      });
      expect(own.picks, [3]);
      expect(requests, 0);
      expect(container.read(pgsSubtitlesProvider).key, isNull);
    });

    for (final (name, response, retried) in [
      ('a refusal (400)', () => http.Response('', 400), false),
      ('a file that is not a DVD track', () => http.Response.bytes(List.generate(500, (i) => i * 31 & 255), 200), false),
      ('an empty track', () => http.Response.bytes(matroska(clusters: []), 200), false),
      ('a server error (500)', () => http.Response('', 500), true),
      ('a request timeout (408)', () => http.Response('', 408), true),
      ('too many requests (429)', () => http.Response('', 429), true),
    ]) {
      test(
          '$name: no crash, the pick stands, '
          '${retried ? 'asked again while picked, and on the next pick' : 'not asked for again'}', () async {
        reply = (_) => response();
        await withServer(() async {
          await wrapper().setSubtitleTrack(dvd, film);
          await settle();
          expect(pgsState().active, isFalse);
          expect(pgsState().loading, isFalse);
          expect(player.picks, [3]);
          expect(requests, retried ? attempts() : 1);
          await wrapper().setSubtitleTrack(srt, film);
          await wrapper().setSubtitleTrack(dvd, film);
          await settle();
          expect(requests, retried ? 2 * attempts() : 1);
          expect(player.picks, [3, 0, 3]);
        });
      });
    }

    test('a slow read: the track is picked meanwhile, and a pick again waits for the same read', () async {
      serverDone = Completer<void>();
      await withServer(() async {
        await wrapper().setSubtitleTrack(dvd, film);
        await settle();
        expect(pgsState().loading, isTrue);
        await wrapper().setSubtitleTrack(dvd, film);
        expect(requests, 1);
        serverDone.complete();
        await settle();
        expect(pgsState().active, isTrue);
      });
    });

    test('turned off while it is read: it stays off, and is ready for the next pick', () async {
      serverDone = Completer<void>();
      await withServer(() async {
        await wrapper().setSubtitleTrack(dvd, film);
        await wrapper().setSubtitleTrack(SubStreamModel.no(), film);
        serverDone.complete();
        await settle();
        expect(pgsState().key, isNull);
        expect(player.picks, [3, -1]);
        await wrapper().setSubtitleTrack(dvd, film);
        expect(pgsState().active, isTrue, reason: 'read already: the app draws it at once');
        expect(player.picks.last, -1);
        expect(requests, 1);
      });
    });

    test('switched to another DVD track while the first is read: the second is drawn', () async {
      serverDone = Completer<void>();
      await withServer(() async {
        await wrapper().setSubtitleTrack(dvd, film);
        await wrapper().setSubtitleTrack(other, film);
        serverDone.complete();
        await settle();
        expect(pgsState().active, isTrue);
        expect(pgsState().key, contains('|4|'));
        expect(player.picks, [3, 4, -1]);
        expect(requests, 2);
      });
    });

    // The first pick of a track inside a film: the server reads the whole
    // file before it answers, and a proxy in front of it may give up on the
    // wait first. The track stayed blank until it was picked again.
    test('a server that fails for now while the track is picked: asked again by itself, and drawn', () async {
      var answers = 0;
      reply = (_) => ++answers == 1 ? http.Response('', 504) : http.Response.bytes(track, 200);
      await withServer(() async {
        await wrapper().setSubtitleTrack(dvd, film);
        await settle();
        expect(requests, 2);
        expect(pgsState().active, isTrue);
        expect(player.picks, [3, -1]);
      });
    });

    test('picked away from before it is asked again: not asked again', () async {
      reply = (_) => http.Response('', 504);
      await withServer(() async {
        await wrapper().setSubtitleTrack(dvd, film);
        await Future<void>.delayed(Duration.zero);
        await wrapper().setSubtitleTrack(srt, film);
        await settle();
        expect(requests, 1);
        expect(pgsState().key, isNull);
        expect(player.picks, [3, 0]);
      });
    });

    test('nothing draws it while it is read: the pick says it is being read until it is in', () async {
      serverDone = Completer<void>();
      await withServer(() async {
        await wrapper().setSubtitleTrack(dvd, film);
        expect(pgsState().waiting, isTrue);
        serverDone.complete();
        await settle();
        expect(pgsState().waiting, isFalse);
        expect(pgsState().active, isTrue);
      });
    });

    group('a long track coming in slowly', () {
      // Three lines, at 1, 3 and 5 s; the download stops in the third.
      final long = matroska(
        clusters: [
          for (final at in [1000, 3000, 5000]) (at, blockGroup(1, 0, spu([1, 1, 2, 2], 2), duration: 1000)),
        ],
      );
      final firstPart = long.length - 6;
      late Completer<void> rest;
      final startBytes = PgsSubtitlesNotifier.startBytes;
      final startAfter = PgsSubtitlesNotifier.startAfter;

      setUp(() {
        rest = Completer<void>();
        PgsSubtitlesNotifier.startBytes = 1;
        PgsSubtitlesNotifier.startAfter = Duration.zero;
      });
      tearDown(() {
        PgsSubtitlesNotifier.startBytes = startBytes;
        PgsSubtitlesNotifier.startAfter = startAfter;
      });

      Future<T> slowServer<T>(Future<T> Function() body) => http.runWithClient(
            body,
            () => MockClient.streaming((request, _) async {
              requests++;
              final chunks = StreamController<List<int>>();
              chunks.add(long.sublist(0, firstPart));
              unawaited(rest.future.then((_) {
                chunks.add(long.sublist(firstPart));
                return chunks.close();
              }));
              return http.StreamedResponse(chunks.stream, 200, contentLength: long.length);
            }),
          );

      test('the lines in so far are drawn while the rest comes', () async {
        await slowServer(() async {
          await wrapper().setSubtitleTrack(dvd, film);
          await settle();
          expect(pgsState().active, isTrue);
          expect(pgsState().complete, isFalse);
          expect(pgsState().timeline!.sets.map((set) => set.start), [
            const Duration(seconds: 1),
            const Duration(seconds: 3),
          ]);
          expect(player.picks, [3, -1]);

          rest.complete();
          await settle();
          expect(pgsState().complete, isTrue);
          expect(pgsState().timeline!.sets, hasLength(3));
          expect(player.picks, [3, -1], reason: 'handed over once');
          expect(requests, 1);
        });
      });

      test('picked away and back while it comes: what is in is drawn at once, read once', () async {
        await slowServer(() async {
          await wrapper().setSubtitleTrack(dvd, film);
          await settle();
          await wrapper().setSubtitleTrack(srt, film);
          expect(pgsState().key, isNull);
          await wrapper().setSubtitleTrack(dvd, film);
          expect(pgsState().active, isTrue);
          expect(pgsState().complete, isFalse);
          rest.complete();
          await settle();
          expect(pgsState().complete, isTrue);
          expect(requests, 1);
        });
      });

      // A television's wifi can drop a connection without closing it: the
      // read hung, and a pick again joined the same stuck read.
      test('a download that stalls is given up and asked for again', () async {
        final stall = PgsSubtitlesNotifier.stallTimeout;
        PgsSubtitlesNotifier.stallTimeout = const Duration(milliseconds: 50);
        addTearDown(() => PgsSubtitlesNotifier.stallTimeout = stall);
        await http.runWithClient(
          () async {
            await wrapper().setSubtitleTrack(dvd, film);
            await settle();
            expect(requests, 2);
            expect(pgsState().complete, isTrue);
            expect(pgsState().timeline!.sets, hasLength(3));
          },
          () => MockClient.streaming((request, _) async {
            requests++;
            final chunks = StreamController<List<int>>();
            chunks.add(long.sublist(0, firstPart));
            // The first answer never goes on; the second comes whole.
            if (requests > 1) {
              chunks.add(long.sublist(firstPart));
              unawaited(chunks.close());
            }
            return http.StreamedResponse(chunks.stream, 200);
          }),
        );
      });

      test('a player that draws it meanwhile keeps it until the whole track is in', () async {
        final own = _RecordingPlayer();
        final desktop = ProviderContainer(
          overrides: [
            userProvider.overrideWith(AdminUser.new),
            serverUrlProvider.overrideWith((ref) => 'http://media.invalid:8096'),
            videoPlayerProvider.overrideWith((ref) => _Player(ref, own)),
          ],
        );
        addTearDown(desktop.dispose);
        final sup = _sup();
        await http.runWithClient(
          () async {
            final pgs = _sub(5, 'PGSSUB');
            final pgsFilm = _playing([pgs]);
            desktop.read(playBackModel.notifier).state = pgsFilm;
            await desktop.read(videoPlayerProvider).setSubtitleTrack(pgs, pgsFilm);
            await settle();
            expect(desktop.read(pgsSubtitlesProvider).loading, isTrue);
            expect(desktop.read(pgsSubtitlesProvider).waiting, isFalse);
            expect(own.picks, [5]);
            rest.complete();
            await settle();
            expect(desktop.read(pgsSubtitlesProvider).active, isTrue);
            expect(own.picks, [5, -1]);
          },
          () => MockClient.streaming((request, _) async {
            final chunks = StreamController<List<int>>();
            chunks.add(sup.sublist(0, sup.length ~/ 2));
            unawaited(rest.future.then((_) {
              chunks.add(sup.sublist(sup.length ~/ 2));
              return chunks.close();
            }));
            return http.StreamedResponse(chunks.stream, 200);
          }),
        );
      });
    });

    group('the server asked to get the tracks ready while the film plays', () {
      test('one track asked for, nothing drawn, once per version', () async {
        await withServer(() async {
          wrapper().prepareSubtitles(film);
          wrapper().prepareSubtitles(film);
          await settle();
          expect(requests, 1);
          expect(pgsState().key, isNull);
          expect(player.picks, isEmpty);
        });
      });

      test('a track read already, or being read: nothing more is asked', () async {
        serverDone = Completer<void>();
        await withServer(() async {
          await wrapper().setSubtitleTrack(dvd, film);
          wrapper().prepareSubtitles(film);
          serverDone.complete();
          await settle();
          expect(requests, 1);
        });
      });

      test('the server failing: asked again on the next play', () async {
        reply = (_) => http.Response('', 500);
        await withServer(() async {
          wrapper().prepareSubtitles(film);
          await settle();
          wrapper().prepareSubtitles(film);
          await settle();
          expect(requests, 2);
        });
      });

      test('a player that draws picture tracks itself: nothing is asked', () async {
        final own = _RecordingPlayer();
        final desktop = ProviderContainer(
          overrides: [
            userProvider.overrideWith(AdminUser.new),
            serverUrlProvider.overrideWith((ref) => 'http://media.invalid:8096'),
            videoPlayerProvider.overrideWith((ref) => _Player(ref, own)),
          ],
        );
        addTearDown(desktop.dispose);
        await withServer(() async {
          desktop.read(videoPlayerProvider).prepareSubtitles(_playing([_sub(5, 'PGSSUB'), dvd]));
          await settle();
        });
        expect(requests, 0);
      });

      test('subtitles off: nothing is asked', () async {
        await withServer(() async {
          wrapper().prepareSubtitles(_playing([SubStreamModel.no(), dvd, other]));
          await settle();
        });
        expect(requests, 0);
      });

      test('only text tracks, or none inside the video: nothing is asked', () async {
        await withServer(() async {
          wrapper().prepareSubtitles(_playing([srt, _sub(2, 'subrip')]));
          await settle();
        });
        expect(requests, 0);
      });
    });

    for (final code in [401, 403]) {
      for (final (change, apply) in <(String, void Function())>[
        ('a new sign-in', () => (playing.read(userProvider.notifier) as _SwitchingUser).become(token: 'renewed')),
        ('another user', () => (playing.read(userProvider.notifier) as _SwitchingUser).become(id: 'someone else')),
        ('another server', () => playing.read(serverUrlProvider.notifier).state = 'http://other.invalid:8096'),
      ]) {
        test('refused ($code), then $change: asked for again', () async {
          reply = (_) => http.Response('', code);
          await withServer(() async {
            await wrapper().setSubtitleTrack(dvd, film);
            await settle();
            await wrapper().setSubtitleTrack(srt, film);
            await wrapper().setSubtitleTrack(dvd, film);
            await settle();
            expect(requests, 1, reason: 'the same account is not asked twice');
            apply();
            reply = (_) => http.Response.bytes(track, 200);
            await wrapper().setSubtitleTrack(srt, film);
            await wrapper().setSubtitleTrack(dvd, film);
            await settle();
            expect(requests, 2);
            expect(pgsState().active, isTrue);
          });
        });
      }
    }
  });

  // A browser's video shows no picture subtitle at all. The web profile asks
  // for PGS and DVD as files, so the film plays directly, and the app draws
  // both; the player is never handed one to show.
  group('in a browser', () {
    late _RecordingPlayer player;
    late ProviderContainer playing;
    final requested = <String>[];
    // What the server hands a browser now: the file itself, no transcode.
    const direct = 'http://media.invalid:8096/Videos/film/stream?Static=true&mediaSourceId=source&ApiKey=k';
    const base = 'http://media.invalid:8096/Videos/film/source/Subtitles';
    final pgs = _sub(2, 'PGSSUB', url: '$base/2/0/Stream.pgssub?ApiKey=k').copyWith(isExternal: false);
    final dvd = _sub(3, 'DVDSUB', url: '$base/3/0/Stream.dvdsub?ApiKey=k').copyWith(isExternal: false);
    final dvb = _sub(4, 'DVBSUB');
    final film = _playing([pgs, dvd, dvb], mediaUrl: direct);
    final track = matroska(
      clusters: [
        (1000, blockGroup(1, 0, spu([1, 1, 2, 2], 2), duration: 1000)),
      ],
    );

    setUp(() {
      // LibMPV.needsBitmapOverlay in a browser (see appDrawsPictureSubtitles).
      player = _RecordingPlayer(needsBitmapOverlay: true);
      requested.clear();
      playing = ProviderContainer(
        overrides: [
          userProvider.overrideWith(AdminUser.new),
          serverUrlProvider.overrideWith((ref) => 'http://media.invalid:8096'),
          videoPlayerProvider.overrideWith((ref) => _Player(ref, player)),
        ],
      );
      playing.read(playBackModel.notifier).state = film;
    });

    tearDown(() => playing.dispose());

    Future<T> withServer<T>(Future<T> Function() body) => http.runWithClient(
          body,
          () => MockClient((request) async {
            requested.add(request.url.pathSegments.last);
            return switch (request.url.pathSegments.last) {
              'Stream.pgssub' => http.Response.bytes(_sup(), 200),
              'Stream.dvdsub' => http.Response.bytes(track, 200),
              _ => http.Response('', 404),
            };
          }),
        );

    MediaControlsWrapper wrapper() => playing.read(videoPlayerProvider);
    PgsSubtitles pgsState() => playing.read(pgsSubtitlesProvider);

    Future<void> settle() async {
      for (var i = 0; i < 50; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    test('PGS and DVD are drawn by the app, switched between and turned off', () async {
      await withServer(() async {
        // The pick does not wait for the read: the film plays on meanwhile.
        await wrapper().setSubtitleTrack(pgs, film);
        expect(pgsState().loading, isTrue);
        await settle();
        expect(pgsState().active, isTrue);
        expect(pgsState().timeline!.sets.single.stretchToVideo, isFalse);

        await wrapper().setSubtitleTrack(dvd, film);
        await settle();
        expect(pgsState().active, isTrue);
        expect(pgsState().key, contains('|3|'));
        expect(pgsState().timeline!.sets.single.stretchToVideo, isTrue);

        await wrapper().setSubtitleTrack(SubStreamModel.no(), film);
        expect(pgsState().key, isNull);

        // Back to a track read before: drawn at once, not read again.
        await wrapper().setSubtitleTrack(pgs, film);
        expect(pgsState().active, isTrue);
        expect(requested, ['Stream.pgssub', 'Stream.dvdsub']);
        expect(player.picks, [2, -1, 3, -1, -1, -1]);
      });
    });

    test('DVB stays with the server, which draws it into a transcode', () async {
      await withServer(() async {
        await wrapper().setSubtitleTrack(dvb, film);
        await settle();
      });
      expect(pgsState().key, isNull);
      expect(requested, isEmpty);
      expect(player.picks, [4]);
    });

    test('the next film starts with nothing drawn', () async {
      await withServer(() async {
        await wrapper().setSubtitleTrack(pgs, film);
        await settle();
        expect(pgsState().active, isTrue);
        playing.read(playBackModel.notifier).state = _playing([pgs, dvd, dvb], mediaUrl: direct, id: 'next');
        expect(pgsState().key, isNull);
        expect(pgsState().timeline, isNull);
      });
    });
  });

  // Before the browser was handed picture tracks as files, the server drew
  // every one into the video. A track the app cannot read there goes back to
  // that: the stream is asked for again with the track burned in.
  group('in a browser, a picture track that cannot be read', () {
    late _RecordingPlayer player;
    late _Reloads reloads;
    late ProviderContainer playing;
    final requested = <String>[];
    late http.Response Function() reply;
    // Holds the server's answer back while set.
    Completer<void>? answer;
    const direct = 'http://media.invalid:8096/Videos/film/stream?Static=true&mediaSourceId=source&ApiKey=k';
    const base = 'http://media.invalid:8096/Videos/film/source/Subtitles';
    final pgs = _sub(2, 'PGSSUB', url: '$base/2/0/Stream.pgssub?ApiKey=k').copyWith(isExternal: false);
    final dvd = _sub(3, 'DVDSUB', url: '$base/3/0/Stream.dvdsub?ApiKey=k').copyWith(isExternal: false);
    final srt = _sub(5, 'subrip', url: '$base/5/0/Stream.vtt?ApiKey=k');

    ProviderContainer start({bool browser = true, PlaybackModel? film}) {
      player = _RecordingPlayer(needsBitmapOverlay: true, serverDrawsUnreadablePictures: browser);
      requested.clear();
      final container = ProviderContainer(
        overrides: [
          userProvider.overrideWith(AdminUser.new),
          serverUrlProvider.overrideWith((ref) => 'http://media.invalid:8096'),
          videoPlayerProvider.overrideWith((ref) => _Player(ref, player)),
          playbackModelHelper.overrideWith((ref) => reloads = _Reloads(ref)),
          isSyncPlayActiveProvider.overrideWithValue(false),
        ],
      );
      container.read(playBackModel.notifier).state = film ?? _playing([pgs, dvd, srt], mediaUrl: direct);
      container.read(playbackModelHelper);
      return container;
    }

    setUp(() {
      reply = () => http.Response('', 404);
      answer = null;
      playing = start();
    });

    tearDown(() => playing.dispose());

    Future<T> withServer<T>(Future<T> Function() body) => http.runWithClient(
          body,
          () => MockClient((request) async {
            requested.add(request.url.pathSegments.last);
            await answer?.future;
            return reply();
          }),
        );

    MediaControlsWrapper wrapper() => playing.read(videoPlayerProvider);
    PlaybackModel film() => playing.read(playBackModel)!;
    PgsSubtitlesNotifier notifier() => playing.read(pgsSubtitlesProvider.notifier);
    PgsSubtitles pgsState() => playing.read(pgsSubtitlesProvider);

    Future<void> settle() async {
      for (var i = 0; i < 50; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    for (final (name, response) in [
      ('a refusal (404)', () => http.Response('', 404)),
      ('a server error (500)', () => http.Response('', 500)),
      ('a file that is not a track', () => http.Response.bytes(List.generate(500, (i) => i * 31 & 255), 200)),
    ]) {
      for (final (kind, sub) in [('PGS', pgs), ('DVD', dvd)]) {
        test('$kind, $name: asked for once more, burned in by the server, from where it plays', () async {
          reply = response;
          await withServer(() async {
            await wrapper().setSubtitleTrack(sub, film());
            expect(reloads.asked, isEmpty, reason: 'nothing extra while it is read');
            await settle();
          });
          expect(requested, hasLength(1));
          expect(pgsState().key, isNull);
          expect(notifier().serverDraws('film', 'source', sub.index), isTrue);
          // Picked again, as a track switch: the stream is asked for with
          // this track drawn in.
          expect(reloads.asked, [(sub.index, true, true)]);
        });
      }
    }

    test('once per track: picked away and back, it is not read again and stays drawn in', () async {
      await withServer(() async {
        await wrapper().setSubtitleTrack(pgs, film());
        await settle();
        await wrapper().setSubtitleTrack(srt, film());
        await wrapper().setSubtitleTrack(pgs, film());
        await settle();
      });
      expect(requested, ['Stream.pgssub']);
      expect(reloads.asked, hasLength(1));
      expect(notifier().serverDraws('film', 'source', pgs.index), isTrue);
      // Another track is not drawn in for it.
      expect(notifier().serverDraws('film', 'source', dvd.index), isFalse);
      expect(notifier().serverDraws('another', 'source', pgs.index), isFalse);
    });

    test('a track the server burns in already is not read, nor asked for again', () async {
      const burned = 'http://media.invalid:8096/videos/film/master.m3u8?SubtitleMethod=Encode&SubtitleStreamIndex=2';
      playing.read(playBackModel.notifier).state = _playing([pgs, dvd, srt], mediaUrl: burned);
      await withServer(() async {
        await wrapper().setSubtitleTrack(pgs, film());
        await settle();
      });
      expect(requested, isEmpty);
      expect(reloads.asked, isEmpty);
      expect(player.picks, [2]);
    });

    test('read fine: drawn by the app, the stream left as it is', () async {
      reply = () => http.Response.bytes(_sup(), 200);
      await withServer(() async {
        await wrapper().setSubtitleTrack(pgs, film());
        await settle();
      });
      expect(pgsState().active, isTrue);
      expect(reloads.asked, isEmpty);
      expect(notifier().serverDraws('film', 'source', pgs.index), isFalse);
    });

    test('another track picked while it was read: that one stays, nothing is asked for', () async {
      final held = answer = Completer<void>();
      await withServer(() async {
        await wrapper().setSubtitleTrack(pgs, film());
        await wrapper().setSubtitleTrack(srt, film());
        playing.read(playBackModel.notifier).state = (film() as DirectPlaybackModel)
            .copyWith(mediaStreams: () => film().mediaStreams!.copyWith(defaultSubStreamIndex: srt.index));
        held.complete();
        await settle();
      });
      expect(reloads.asked, isEmpty);
      // Picked again later, it is asked for drawn in by itself (see _reload).
      expect(notifier().serverDraws('film', 'source', pgs.index), isTrue);
    });

    test('the next film playing by then: nothing is asked for', () async {
      final held = answer = Completer<void>();
      await withServer(() async {
        await wrapper().setSubtitleTrack(pgs, film());
        playing.read(playBackModel.notifier).state = _playing([pgs, dvd, srt], mediaUrl: direct, id: 'next');
        held.complete();
        await settle();
      });
      expect(reloads.asked, isEmpty);
    });

    test('a player that draws pictures of its own: never asked for burned in', () async {
      playing.dispose();
      playing = start(browser: false);
      await withServer(() async {
        await wrapper().setSubtitleTrack(dvd, film());
        await settle();
      });
      expect(requested, hasLength(1));
      expect(reloads.asked, isEmpty);
      expect(notifier().serverDraws('film', 'source', dvd.index), isFalse);
    });

    for (final (name, response) in [
      ('the read timed out', () => throw TimeoutException('no answer')),
      ('the server timed out (408)', () => http.Response('', 408)),
    ]) {
      test('$name: burned in for this pick, read again on a later one', () async {
        reply = response;
        await withServer(() async {
          await wrapper().setSubtitleTrack(pgs, film());
          await settle();
        });
        expect(reloads.asked, [(pgs.index, true, true)]);
        expect(notifier().serverDraws('film', 'source', pgs.index), isFalse);

        reply = () => http.Response.bytes(_sup(), 200);
        await withServer(() async {
          await wrapper().setSubtitleTrack(srt, film());
          await wrapper().setSubtitleTrack(pgs, film());
          await settle();
        });
        expect(requested, ['Stream.pgssub', 'Stream.pgssub']);
        expect(pgsState().active, isTrue);
        expect(reloads.asked, hasLength(1));
      });
    }

    test('a new sign-in forgets it: read again on the next pick', () async {
      playing.dispose();
      playing = start();
      await withServer(() async {
        await wrapper().setSubtitleTrack(pgs, film());
        await settle();
        expect(notifier().serverDraws('film', 'source', pgs.index), isTrue);
        playing.read(serverUrlProvider.notifier).state = 'http://other.invalid:8096';
        expect(notifier().serverDraws('film', 'source', pgs.index), isFalse);
      });
    });
  });
}

/// The signed-in administrator, who can sign in again or be someone else.
class _SwitchingUser extends AdminUser {
  void become({String? id, String? token}) {
    final account = state!;
    state = account.copyWith(
      id: id ?? account.id,
      credentials: account.credentials.copyWith(token: token ?? account.credentials.token),
    );
  }
}
