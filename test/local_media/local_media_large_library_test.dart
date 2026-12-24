// What keeps the Local files page quick with hundreds of files: names read
// once, the list grouped only when it changed, folders listed once, and a
// playing file's place written apart from the library.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/local_media/local_media_entry.dart';
import 'package:chudder/models/local_media/local_media_scanner.dart';
import 'package:chudder/providers/local_media_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/local_media/local_media_screen.dart';
import 'package:chudder/util/local_file_access.dart';

import '../dpad/dpad_fakes.dart';
import '../dpad/dpad_walk.dart';

void main() {
  LocalMediaEntry film(String name) => LocalMediaEntry(path: '/films/$name.mkv', addedAt: DateTime(2026));

  Future<SharedPreferences> stored(List<LocalMediaEntry> entries) async {
    SharedPreferences.setMockInitialValues({
      localMediaLibraryKey: jsonEncode({
        'folders': ['/films'],
        'entries': [for (final entry in entries) entry.toJson()],
      }),
    });
    return SharedPreferences.getInstance();
  }

  ProviderContainer launch(SharedPreferences preferences) {
    final container = ProviderContainer(
      overrides: [...playerFakes, sharedPreferencesProvider.overrideWithValue(preferences)],
    );
    addTearDown(container.dispose);
    return container;
  }

  group('names', () {
    test('a file name is read once, for the entry and every copy of it', () {
      final entry = film('Sintel.2010');
      final parsed = entry.parsed;
      expect(identical(entry.parsed, parsed), isTrue);
      expect(identical(entry.copyWith(size: 3).withMatch('user', null).parsed, parsed), isTrue);
    });

    test('films are in order of title, matched or not', () {
      final entries = [
        film('Tears.of.Steel.2012'),
        film('b').withMatch('user', const LocalMediaMatch(source: LocalMatchSource.remote, name: 'Cosmos')),
        film('sintel.2010'),
      ];
      final films = groupLocalEntries(entries, 'user').single;
      expect(films.entries, [entries[1], entries[2], entries[0]]);
    });

    test('the groups are kept until the files change', () async {
      final container = launch(await stored([film('Sintel.2010'), film('Cosmos.2015')]));
      container.listen(localMediaGroupsProvider, (_, _) {});
      final groups = container.read(localMediaGroupsProvider);
      final notifier = container.read(localMediaProvider.notifier);

      // A scan with nothing to scan: the state changes, the files do not.
      notifier.state = notifier.state.copyWith(scanning: true, matching: {'x'});
      expect(identical(container.read(localMediaGroupsProvider), groups), isTrue);

      notifier.remove(film('Sintel.2010').id);
      expect(container.read(localMediaGroupsProvider).single.entries, hasLength(1));
    });
  });

  group('where a file was left', () {
    test('is kept apart from the library, and is there at the next start', () async {
      final entries = [film('Sintel.2010'), film('Cosmos.2015')];
      final preferences = await stored(entries);
      final library = preferences.getString(localMediaLibraryKey);
      final first = launch(preferences);
      first.read(localMediaProvider.notifier)
        ..updateResume(entries[0].id, const LocalResume(position: Duration(minutes: 1)))
        ..updateResume(entries[1].id, const LocalResume(position: Duration(minutes: 2)))
        ..updateResume(entries[0].id, const LocalResume(position: Duration(minutes: 3)));
      expect(preferences.getString(localMediaLibraryKey), library, reason: 'the library was written again');

      final next = launch(preferences);
      expect(next.read(localMediaProvider).entries.map((e) => e.resume.position.inMinutes), [3, 2]);

      // One more played keeps the place of the others.
      next.read(localMediaProvider.notifier).updateResume(
            entries[1].id,
            const LocalResume(position: Duration(minutes: 5)),
          );
      expect(launch(preferences).read(localMediaProvider).entries.map((e) => e.resume.position.inMinutes), [3, 5]);
    });

    test('goes into the library when that is written', () async {
      final entries = [film('Sintel.2010'), film('Cosmos.2015')];
      final preferences = await stored(entries);
      launch(preferences).read(localMediaProvider.notifier)
        ..updateResume(entries[0].id, const LocalResume(position: Duration(minutes: 3)))
        ..remove(entries[1].id);
      expect(preferences.containsKey(localMediaResumeKey), isFalse);
      expect(
        launch(preferences).read(localMediaProvider).entries.single.resume.position,
        const Duration(minutes: 3),
      );
    });

    test('does not go back to before what an older version of the app wrote', () async {
      final entry = film('Sintel.2010').copyWith(
        resume: LocalResume(position: const Duration(minutes: 9), lastPlayed: DateTime(2026, 6)),
      );
      final preferences = await stored([entry]);
      await preferences.setString(
        localMediaResumeKey,
        jsonEncode({
          entry.id: LocalResume(position: const Duration(minutes: 2), lastPlayed: DateTime(2026, 5)).toJson(),
        }),
      );
      expect(launch(preferences).read(localMediaProvider).entries.single.resume.position, const Duration(minutes: 9));
    });
  });

  group('folders', () {
    late Directory root;

    setUp(() => root = Directory.systemTemp.createTempSync('local_media_large'));
    tearDown(() => root.deleteSync(recursive: true));

    String touch(String relative) {
      final file = File(p.join(root.path, relative))
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
      return file.path;
    }

    test('a folder and its Subs are listed once, however many videos they hold', () async {
      for (var episode = 1; episode <= 12; episode++) {
        final name = 'Show.S01E${episode.toString().padLeft(2, '0')}';
        touch('$name.mkv');
        touch('$name.en.srt');
        touch('Subs/$name.nl.srt');
      }
      final listed = <String>[];
      final scan = await scanLocalFolder(root.path, list: (directory) {
        listed.add(p.basename(directory.path));
        return listDirectory(directory);
      });
      expect(listed, [p.basename(root.path), 'Subs']);
      expect(scan.videos, hasLength(12));
      for (final video in scan.videos) {
        final own = p.basenameWithoutExtension(video.path);
        expect(video.subtitles.map((sub) => sub.fileName), ['$own.nl.srt', '$own.en.srt']);
      }
    });

    test('a folder finds the same subtitles as looking through them all', () {
      final files = [
        for (final name in ['Film', 'Film 2', 'film.en', 'Film_nl', 'Filmography', 'Film 2.fr', 'Other', 'A'])
          ...['/m/$name.srt', '/m/Subs/$name.ass'],
        '/m/Film.mkv',
        '/m/notes.txt',
      ];
      for (final videos in [1, 2]) {
        final folder = LocalVideoFolder(videos: videos, subtitleFiles: files);
        for (final video in ['/m/Film.mkv', '/m/Film 2.mkv', '/m/Nothing.mkv']) {
          expect(
            findSidecarSubtitles(video, folder.subtitlesFor(video), onlyVideoInFolder: videos == 1),
            findSidecarSubtitles(video, files, onlyVideoInFolder: videos == 1),
            reason: '$video of $videos',
          );
        }
      }
    });

    testWidgets('a file that is gone is marked once the disk has answered', (tester) async {
      final gone = LocalMediaEntry(path: p.join(root.path, 'Gone.2010.mkv'), addedAt: DateTime(2026));
      final preferences = await stored([gone]);
      await pumpDpad(
        tester,
        overrides: [...playerFakes, sharedPreferencesProvider.overrideWithValue(preferences)],
        child: const Material(child: LocalMediaView()),
      );
      // The page did not wait for the disk.
      expect(find.byType(LocalMediaRow), findsOneWidget);
      expect(find.textContaining('File not found'), findsNothing);

      for (var i = 0; i < 20 && find.textContaining('File not found').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      expect(find.textContaining('File not found'), findsOneWidget);
      // The remote can still get to it, and to the button beside it.
      final walk = await walkDpad(tester);
      walk.expectAllReachable(within: find.byType(LocalMediaView));
    });
  });
}
