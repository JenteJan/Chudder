import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pgs_subtitles/pgs_subtitles.dart';

import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/subtitles/pgs_subtitles_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/base_player.dart';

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

PlaybackModel _playing(List<SubStreamModel> subs, {String id = 'film'}) {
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
    media: Media(url: id),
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
  final List<int> picks = [];

  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async {
    final shown = (model ?? playbackModel.defaultSubStream)?.index ?? -1;
    picks.add(shown);
    return shown;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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

  test('only PGS is the app\'s to draw', () {
    final text = _sub(2, 'subrip');
    final dvd = _sub(3, 'dvdsub');
    final playing = _playing([text, dvd]);
    expect(notifier().sourceFor(playing, text), isNull);
    expect(notifier().sourceFor(playing, dvd), isNull);
    expect(notifier().sourceFor(playing, SubStreamModel.no()), isNull);
    expect(notifier().take(playing, text), isFalse);
    expect(container.read(pgsSubtitlesProvider).active, isFalse);
  });

  test('a PGS track in the video is read from the server, untouched, with both token names', () {
    final pgs = _sub(4, 'PGSSUB');
    final source = notifier().sourceFor(_playing([pgs]), pgs)!;
    final uri = Uri.parse(source.location);
    expect(uri.path, '/Videos/film/source/Subtitles/4/0/Stream.pgssub');
    expect(uri.queryParameters.keys, containsAll(['ApiKey', 'api_key']));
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
  });
}
