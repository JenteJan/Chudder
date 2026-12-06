import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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

PlaybackModel _playing(List<SubStreamModel> subs) {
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
      id: 'film',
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
    media: const Media(url: 'film'),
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

void main() {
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
    expect(notifier().take(playing, pgs), isTrue);
    expect(container.read(pgsSubtitlesProvider).active, isTrue);
    for (var i = 0; i < 100 && container.read(pgsSubtitlesProvider).timeline == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final timeline = container.read(pgsSubtitlesProvider).timeline!;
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
    expect(notifier().take(playing, pgs), isTrue);
    for (var i = 0; i < 100 && container.read(pgsSubtitlesProvider).active; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(container.read(pgsSubtitlesProvider).active, isFalse);
    expect(notifier().take(playing, pgs), isFalse);
  });

  test('a cast device or a player in its own screen draws its own', () async {
    final file = File('${folder.path}/film.sup')..writeAsBytesSync(_sup());
    final pgs = _sub(4, 'pgssub', url: file.path);
    expect(notifier().take(_playing([pgs]), pgs), isTrue);
    expect(notifier().release(), isFalse);
    expect(container.read(pgsSubtitlesProvider).active, isFalse);
    // The read under way comes back to nothing.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(container.read(pgsSubtitlesProvider).active, isFalse);
  });
}
