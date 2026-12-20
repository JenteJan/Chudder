import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mpv;
import 'package:path/path.dart' as p;

import 'package:chudder/models/local_media/local_media_entry.dart';
import 'package:chudder/models/local_media/local_media_scanner.dart';
import 'package:chudder/models/playback/local_playback_model.dart';
import 'package:chudder/util/local_file_access.dart';

void main() {
  group('scanning a folder', () {
    late Directory root;

    setUp(() => root = Directory.systemTemp.createTempSync('local_media_scan'));
    tearDown(() => root.deleteSync(recursive: true));

    void touch(String relative) => File(p.join(root.path, relative))
      ..createSync(recursive: true)
      ..writeAsStringSync('x');

    test('finds videos at any depth, with their own subtitles', () async {
      touch('Films/Sintel (2010)/Sintel.2010.1080p.mkv');
      touch('Films/Sintel (2010)/Sintel.2010.1080p.en.srt');
      touch('Films/Sintel (2010)/Sintel.2010.1080p.nl.forced.srt');
      touch('Films/Sintel (2010)/notes.txt');
      touch('Shows/Pioneer One/Season 1/Pioneer.One.S01E01.mp4');
      touch('Shows/Pioneer One/Season 1/Pioneer.One.S01E01.eng.ass');
      touch('Shows/Pioneer One/Season 1/Pioneer.One.S01E02.mp4');

      final videos = (await scanLocalFolder(root.path)).videos;
      expect(videos.map((v) => p.basename(v.path)), [
        'Sintel.2010.1080p.mkv',
        'Pioneer.One.S01E01.mp4',
        'Pioneer.One.S01E02.mp4',
      ]);

      final sintel = videos.first.subtitles;
      expect(sintel, hasLength(2));
      expect(sintel.map((s) => s.language), containsAll(['eng', 'dut']));
      expect(sintel.firstWhere((s) => s.language == 'dut').forced, isTrue);

      expect(videos[1].subtitles.single.language, 'eng');
      // Another episode's subtitles are not this one's.
      expect(videos[2].subtitles, isEmpty);
    });

    test('a lone film takes the subtitles in its Subs folder, whatever their names', () async {
      touch('Big Buck Bunny/Big.Buck.Bunny.2008.mkv');
      touch('Big Buck Bunny/Subs/2_English.srt');
      touch('Big Buck Bunny/Subs/3_Dutch.srt');

      final videos = (await scanLocalFolder(root.path)).videos;
      expect(videos.single.subtitles.map((s) => s.language), containsAll(['eng', 'dut']));
    });

    test('samples, trailers, extras and hidden folders are left out', () async {
      touch('Film/Film.2020.mkv');
      touch('Film/Film.2020.sample.mkv');
      touch('Film/sample-film.mkv');
      touch('Film/Sample/film.mkv');
      touch('Film/Trailers/trailer.mp4');
      touch('Film/Extras/making-of.mkv');
      touch('.hidden/other.mkv');

      final videos = (await scanLocalFolder(root.path)).videos;
      expect(videos.map((v) => p.basename(v.path)), ['Film.2020.mkv']);
    });

    test('a home folder of code projects gives no videos: TypeScript is not MPEG-TS', () async {
      touch('Projects/web/src/index.ts');
      touch('Projects/web/src/util.mts');
      File(p.join(root.path, 'Projects/web/src/types.d.ts')).writeAsStringSync('export type Video = { id: string };');
      // "G" is MPEG-TS's sync byte: a source file that starts with one is still text.
      File(p.join(root.path, 'Projects/web/src/Game.ts')).writeAsStringSync('Game logic ${'x' * 400}');
      touch('Projects/web/node_modules/typescript/lib/lib.d.ts');
      touch('Projects/web/node_modules/some-player/demo.mp4');
      touch('Projects/app/build/ios/SourcePackages/firebase/Sources/Messaging.ts');
      touch('Projects/app/ios/Pods/Thing/clip.mov');
      touch('Projects/app/DerivedData/Build/sample.ts');

      expect((await scanLocalFolder(root.path)).videos, isEmpty);
    });

    test('a real transport stream is still found: packet forms, a cut start, Blu-ray .m2ts', () async {
      // 400 packets: more than the 64 KB below which a .ts is taken as source.
      List<int> packets(int size, int offset, {int lead = 0}) {
        final bytes = List<int>.filled(lead + size * 400, 0);
        for (var i = 0; i < 400; i++) {
          bytes[lead + i * size + offset] = 0x47;
        }
        return bytes;
      }

      void write(String path, List<int> bytes) => File(p.join(root.path, path))
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes);

      write('Recordings/broadcast.ts', packets(188, 0));
      write('AVCHD/00001.mts', packets(192, 4));
      write('Recordings/dvb.ts', packets(204, 0));
      write('Recordings/cut.ts', packets(188, 0, lead: 77));
      // Not sniffed: TypeScript never uses .m2ts, and an encrypted rip reads as noise.
      write('BDMV/STREAM/00000.m2ts', List<int>.filled(1000, 1));
      // A .ts under 64 KB is source code, whatever its bytes.
      write('Recordings/tiny.ts', packets(188, 0).take(188 * 40).toList());

      final videos = (await scanLocalFolder(root.path)).videos;
      expect(videos.map((v) => p.basename(v.path)), ['00001.mts', '00000.m2ts', 'broadcast.ts', 'cut.ts', 'dvb.ts']);
    });

    test('a large TypeScript file that only has a few G-s in it is no video', () async {
      final text = StringBuffer();
      while (text.length < 100 * 1024) {
        text.write('const Game = new GameLoop(Graphics.get("G"));\n');
      }
      File(p.join(root.path, 'Projects/web/src/bundle.ts'))
        ..createSync(recursive: true)
        ..writeAsStringSync(text.toString());

      expect((await scanLocalFolder(root.path)).videos, isEmpty);
    });

    test('a folder that is not there finds nothing, and says it is missing', () async {
      final gone = p.join(root.path, 'gone');
      final scan = await scanLocalFolder(gone);
      expect(scan.videos, isEmpty);
      expect(scan.failureOf(gone), LocalReadFailure.missing);
    });

    test('a folder that may not be read is not an empty one', () async {
      touch('Films/Sintel.2010.mkv');
      final scan = await scanLocalFolder(
        root.path,
        list: (directory) async =>
            throw FileSystemException('Directory listing failed', directory.path, const OSError('Operation not permitted', 1)),
      );
      expect(scan.videos, isEmpty);
      expect(scan.failureOf(root.path), Platform.isWindows ? LocalReadFailure.failed : LocalReadFailure.noAccess);
      expect(scan.unseen(p.join(root.path, 'Films', 'Sintel.2010.mkv')), isTrue);
    });

    test('a folder under it that cannot be listed: what it held is unseen, not gone', () async {
      touch('Readable/Big.Buck.Bunny.2008.mkv');
      touch('Locked/Sintel.2010.mkv');
      final locked = p.join(root.path, 'Locked');
      final scan = await scanLocalFolder(root.path, list: (directory) async {
        if (directory.path == locked) {
          throw FileSystemException('Directory listing failed', directory.path, const OSError('denied', 13));
        }
        return listDirectory(directory);
      });
      expect(scan.videos.map((video) => p.basename(video.path)), ['Big.Buck.Bunny.2008.mkv']);
      expect(scan.failureOf(root.path), isNull);
      expect(scan.unread.keys, [locked]);
      expect(scan.unseen(p.join(locked, 'Sintel.2010.mkv')), isTrue);
      expect(scan.unseen(p.join(root.path, 'Readable', 'Gone.mkv')), isFalse);
    });
  });

  group('why a file could not be read', () {
    FileSystemException error(int code) => FileSystemException('x', '/x', OSError('x', code));

    test('POSIX: not there, no access (what the Mac sandbox answers), or something else', () {
      expect(readFailureOf(error(2), windows: false), LocalReadFailure.missing);
      expect(readFailureOf(error(20), windows: false), LocalReadFailure.missing);
      expect(readFailureOf(error(1), windows: false), LocalReadFailure.noAccess);
      expect(readFailureOf(error(13), windows: false), LocalReadFailure.noAccess);
      expect(readFailureOf(error(5), windows: false), LocalReadFailure.failed);
      expect(readFailureOf(const FileSystemException('x'), windows: false), LocalReadFailure.failed);
    });

    test('Windows', () {
      expect(readFailureOf(error(2), windows: true), LocalReadFailure.missing);
      expect(readFailureOf(error(3), windows: true), LocalReadFailure.missing);
      expect(readFailureOf(error(5), windows: true), LocalReadFailure.noAccess);
      expect(readFailureOf(error(32), windows: true), LocalReadFailure.failed);
      // A drive or network share that is not connected.
      expect(readFailureOf(error(21), windows: true), LocalReadFailure.missing);
      expect(readFailureOf(error(53), windows: true), LocalReadFailure.missing);
    });

    test('a file probe: there, not there', () async {
      final dir = Directory.systemTemp.createTempSync('local_probe');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File(p.join(dir.path, 'a.mkv'))..writeAsStringSync('x');
      expect(await probeLocalFile(file.path), isNull);
      expect(probeLocalFileSync(file.path), isNull);
      expect(await probeLocalFile(p.join(dir.path, 'gone.mkv')), LocalReadFailure.missing);
      expect(probeLocalFileSync(p.join(dir.path, 'gone.mkv')), LocalReadFailure.missing);
    });
  });

  group('sidecar names', () {
    test('a subtitle belongs to the video whose name it starts with', () {
      final subs = findSidecarSubtitles('/m/Film.mkv', [
        '/m/Film.srt',
        '/m/Film.en.srt',
        '/m/Film_fr.srt',
        '/m/Film 2.srt',
        '/m/Filmography.srt',
        '/m/Other.srt',
      ]);
      expect(subs.map((s) => s.fileName), unorderedEquals(['Film.srt', 'Film.en.srt', 'Film_fr.srt', 'Film 2.srt']));
    });

    test('language words are read in English and Dutch, codes in two and three letters', () {
      expect(subtitleLanguageCode('en'), 'eng');
      expect(subtitleLanguageCode('eng'), 'eng');
      expect(subtitleLanguageCode('English'), 'eng');
      expect(subtitleLanguageCode('nl'), 'dut');
      expect(subtitleLanguageCode('Nederlands'), 'dut');
      expect(subtitleLanguageCode('1080p'), isNull);
    });

    test('hearing-impaired copies are marked', () {
      final subs = findSidecarSubtitles('/m/Film.mkv', ['/m/Film.en.sdh.srt', '/m/Film.en.hi.srt']);
      expect(subs.every((s) => s.hearingImpaired), isTrue);
    });

    test('file types are told by extension', () {
      expect(isLocalVideoFile('/a/B.MKV'), isTrue);
      expect(isLocalVideoFile('/a/b.srt'), isFalse);
      expect(isLocalSubtitleFile('/a/b.ASS'), isTrue);
    });
  });

  group('stored entries', () {
    test('an entry round-trips through storage', () {
      final entry = LocalMediaEntry(
        path: r'C:\Films\Sintel.2010.mkv',
        addedAt: DateTime.utc(2026, 12, 4, 10),
        folder: r'C:\Films',
        size: 1234,
        subtitles: const [LocalSubtitle(path: r'C:\Films\Sintel.2010.en.srt', language: 'eng', forced: true)],
        matches: const {
          'user-a': LocalMediaMatch(source: LocalMatchSource.remote, name: 'Sintel', year: 2010, pinned: true),
        },
        resume: LocalResume(
          position: const Duration(minutes: 3),
          duration: const Duration(minutes: 15),
          lastPlayed: DateTime.utc(2026, 12, 4, 11),
        ),
      );
      final back = LocalMediaEntry.fromJson(entry.toJson())!;
      expect(back.toJson(), entry.toJson());
      expect(back.id, entry.id);
      expect(back.matchFor('user-a')?.name, 'Sintel');
      expect(back.matchFor('user-b'), isNull);
    });

    test('ids are stable per path and ignore case', () {
      expect(localMediaIdFor(r'C:\Films\A.mkv'), localMediaIdFor(r'c:\films\a.mkv'));
      expect(localMediaIdFor(r'C:\Films\A.mkv'), isNot(localMediaIdFor(r'C:\Films\B.mkv')));
      expect(isLocalMediaId(localMediaIdFor('/x.mkv')), isTrue);
      expect(isLocalMediaId('0123456789abcdef'), isFalse);
    });
  });

  group('what mpv read', () {
    test('pseudo tracks and already-offered sidecars are not listed twice', () {
      final streams = localStreamsFromTracks(
        fileName: 'Film.mkv',
        audio: [
          mpv.AudioTrack.auto(),
          mpv.AudioTrack.no(),
          const mpv.AudioTrack('1', 'Main', 'eng', codec: 'eac3', audiochannels: 6),
          const mpv.AudioTrack('2', 'Commentary', 'eng', codec: 'aac', audiochannels: 2),
        ],
        subtitles: [
          mpv.SubtitleTrack.auto(),
          mpv.SubtitleTrack.no(),
          const mpv.SubtitleTrack('1', 'English', 'eng', codec: 'subrip'),
          const mpv.SubtitleTrack('2', 'Film.en.srt', 'eng', codec: 'subrip'),
        ],
        videoSize: const Size(1920, 1080),
        selectedAudioId: '2',
        sidecars: const [LocalSubtitle(path: '/m/Film.en.srt', language: 'eng')],
      );
      expect(streams.audioStreams, hasLength(2));
      expect(streams.audioStreams.first.displayTitle, contains('5.1'));
      expect(streams.defaultAudioStreamIndex, 1);
      expect(streams.subStreams.map((s) => s.title), ['English']);
      expect(streams.subStreams.single.index, localEmbeddedSubtitleIndexBase);
      expect(streams.videoStreams.single.height, 1080);
    });

    test('sidecar subtitles are external streams pointing at the file', () {
      final streams = sidecarSubtitleStreams(const [
        LocalSubtitle(path: '/m/Film.en.srt', language: 'eng'),
        LocalSubtitle(path: '/m/Film.nl.ass', language: 'dut'),
      ]);
      expect(streams.map((s) => s.url), ['/m/Film.en.srt', '/m/Film.nl.ass']);
      expect(streams.every((s) => s.isExternal), isTrue);
      expect(streams.map((s) => s.index), [localSidecarIndexBase, localSidecarIndexBase + 1]);
    });
  });

  group('episode order', () {
    LocalMediaEntry episode(String path) => LocalMediaEntry(path: path, addedAt: DateTime(2026));

    test('a show\'s files play on in season and episode order, other shows apart', () {
      final entries = [
        episode('/tv/Show.S01E03.mkv'),
        episode('/tv/Show.S02E01.mkv'),
        episode('/tv/Show.S01E01.mkv'),
        episode('/tv/Other.S01E02.mkv'),
        episode('/films/Film.2010.mkv'),
      ];
      final queue = localEpisodeQueue(entries.first, entries, null);
      expect(queue.map((e) => p.basename(e.path)), ['Show.S01E01.mkv', 'Show.S01E03.mkv', 'Show.S02E01.mkv']);
      expect(localEpisodeQueue(entries.last, entries, null), [entries.last]);
    });
  });
}
