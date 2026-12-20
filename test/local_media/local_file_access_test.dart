// Local files on a sandboxed Mac: each picked file and folder gets a
// security-scoped bookmark, kept with the library and opened again before the
// file is read, so a later launch can still play it. The host side is faked.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/local_media/local_media_entry.dart';
import 'package:chudder/models/local_media/local_media_matcher.dart';
import 'package:chudder/providers/local_media_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/src/directory_bookmark.g.dart';
import 'package:chudder/util/local_file_access.dart';

import '../dpad/dpad_fakes.dart';

/// The host: a bookmark is the path's bytes; opening one hands the path back
/// (or where it was moved to), and counts what is open.
class _FakeHost implements BookmarkHost {
  final created = <String>[];
  final opened = <String>[];
  final closed = <String>[];

  /// Paths whose bookmark has gone stale, and where they point now.
  final moved = <String, String>{};
  bool failOpen = false;
  bool failCreate = false;

  @override
  Future<Uint8List> create(String path) async {
    if (failCreate) throw Exception('no grant for $path');
    created.add(path);
    return Uint8List.fromList(utf8.encode(path));
  }

  @override
  Future<OpenedBookmark> open(Uint8List bookmark) async {
    if (failOpen) throw Exception('volume gone');
    final path = utf8.decode(bookmark);
    final now = moved[path];
    opened.add(now ?? path);
    return OpenedBookmark(path: now ?? path, refreshed: now == null ? null : Uint8List.fromList(utf8.encode(now)));
  }

  @override
  Future<void> close(String path) async => closed.add(path);
}

class _NoMatches implements LocalMatchApi {
  @override
  bool get canSearchRemote => false;

  @override
  Future<List<LocalEpisodeCandidate>> libraryEpisodes(String seriesId, {int? season}) async => const [];

  @override
  Future<List<LocalMatchCandidate>> searchLibrary(String query, {required bool series}) async => const [];

  @override
  Future<List<LocalMatchCandidate>> searchRemote(String query, {int? year, required bool series}) async => const [];
}

String _encoded(String path) => base64Encode(utf8.encode(path));

void main() {
  group('LocalFileAccess', () {
    test('without bookmarks on this platform: none made, the path is read as it is', () async {
      final host = _FakeHost();
      final access = LocalFileAccess(host: host, supported: false);
      expect(await access.bookmark('/films/a.mkv'), isNull);
      final grant = await access.open('/films/a.mkv', _encoded('/films/a.mkv'));
      expect(grant.path, '/films/a.mkv');
      expect(grant.opened, isFalse);
      await grant.release();
      expect(host.created, isEmpty);
      expect(host.opened, isEmpty);
      expect(host.closed, isEmpty);
    });

    test('a bookmark is kept as text and opened back to its path, then closed once', () async {
      final host = _FakeHost();
      final access = LocalFileAccess(host: host, supported: true);
      final bookmark = await access.bookmark('/films/a.mkv');
      expect(bookmark, _encoded('/films/a.mkv'));

      final grant = await access.open('/films/a.mkv', bookmark);
      expect(grant.path, '/films/a.mkv');
      expect(grant.opened, isTrue);
      expect(grant.refreshedBookmark, isNull);
      // Copies of a playback model share the grant: released twice, closed once.
      await grant.release();
      await grant.at('/films/a.mkv').release();
      expect(host.closed, ['/films/a.mkv']);
      expect(grant.released, isTrue);
    });

    test('a stale bookmark opens where the file is now and hands a fresh one to keep', () async {
      final host = _FakeHost()..moved['/films/a.mkv'] = '/films/moved/a.mkv';
      final access = LocalFileAccess(host: host, supported: true);
      final grant = await access.open('/films/a.mkv', _encoded('/films/a.mkv'));
      expect(grant.path, '/films/moved/a.mkv');
      expect(grant.refreshedBookmark, _encoded('/films/moved/a.mkv'));
      await grant.release();
      expect(host.closed, ['/films/moved/a.mkv']);
    });

    test('a bookmark that will not open or be made falls back to the bare path', () async {
      final host = _FakeHost()
        ..failOpen = true
        ..failCreate = true;
      final access = LocalFileAccess(host: host, supported: true);
      expect(await access.bookmark('/films/a.mkv'), isNull);
      final grant = await access.open('/films/a.mkv', _encoded('/films/a.mkv'));
      expect(grant.path, '/films/a.mkv');
      expect(grant.opened, isFalse);
      await grant.release();
      expect(host.closed, isEmpty);
    });

    test('nothing kept for an entry from before bookmarks: the path, nothing opened', () async {
      final host = _FakeHost();
      final grant = await LocalFileAccess(host: host, supported: true).open('/films/a.mkv', null);
      expect(grant.path, '/films/a.mkv');
      expect(host.opened, isEmpty);
    });
  });

  group('the local library keeps bookmarks', () {
    late Directory root;
    late _FakeHost host;
    late SharedPreferences preferences;

    setUp(() async {
      root = Directory.systemTemp.createTempSync('local_file_access');
      host = _FakeHost();
      SharedPreferences.setMockInitialValues({});
      preferences = await SharedPreferences.getInstance();
    });
    tearDown(() => root.deleteSync(recursive: true));

    String touch(String relative) {
      final file = File(p.joinAll([root.path, ...relative.split('/')]))
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
      return file.path;
    }

    ProviderContainer container() {
      final container = ProviderContainer(
        overrides: [
          userProvider.overrideWith(AdminUser.new),
          sharedPreferencesProvider.overrideWithValue(preferences),
          localMatchApiProvider.overrideWithValue(_NoMatches()),
          localFileAccessProvider.overrideWithValue(LocalFileAccess(host: host, supported: true)),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('a picked file is kept with its bookmark, and a later launch opens it through it', () async {
      final film = touch('Sintel.2010.mkv');
      final first = container();
      expect(await first.read(localMediaProvider.notifier).addFiles([film]), 1);
      expect(first.read(localMediaProvider).entries.single.bookmark, _encoded(film));

      // The next launch reads the library back from the preferences.
      final next = container();
      final entry = next.read(localMediaProvider).entries.single;
      expect(entry.bookmark, _encoded(film));
      final grant = await next.read(localMediaProvider.notifier).openForReading(entry);
      expect(grant.path, film);
      expect(host.opened, [film]);
      await grant.release();
      expect(host.closed, [film]);
    });

    test('a file picked again takes a new bookmark, without a second entry', () async {
      final film = touch('Sintel.2010.mkv');
      final first = container();
      // Added before bookmarks were kept: an entry with none.
      host.failCreate = true;
      await first.read(localMediaProvider.notifier).addFiles([film]);
      expect(first.read(localMediaProvider).entries.single.bookmark, isNull);

      host.failCreate = false;
      expect(await first.read(localMediaProvider.notifier).addFiles([film]), 0);
      final entries = first.read(localMediaProvider).entries;
      expect(entries, hasLength(1));
      expect(entries.single.bookmark, _encoded(film));
      expect(container().read(localMediaProvider).entries.single.bookmark, _encoded(film), reason: 'not saved');
    });

    test("a folder's files open through the folder's bookmark, where the folder is now", () async {
      final film = touch('Show/Pioneer.One.S01E01.mp4');
      final folder = p.join(root.path, 'Show');
      final first = container();
      await first.read(localMediaProvider.notifier).addFolder(folder);
      expect(first.read(localMediaProvider).folderBookmarks, {folder: _encoded(folder)});

      final next = container();
      final entry = next.read(localMediaProvider).entries.single;
      expect(entry.path, film);
      expect(entry.bookmark, isNull, reason: 'a file of a folder goes through the folder');
      final movedTo = p.join(root.path, 'Moved');
      host.moved[folder] = movedTo;
      final grant = await next.read(localMediaProvider.notifier).openForReading(entry);
      expect(grant.path, p.join(movedTo, 'Pioneer.One.S01E01.mp4'));
      expect(host.opened, [movedTo]);
      // The stale bookmark was kept afresh.
      expect(container().read(localMediaProvider).folderBookmarks[folder], _encoded(movedTo));
      await grant.release();
      expect(host.closed, [movedTo]);
    });

    test('a rescan reads each folder and file through its bookmark and lets go after', () async {
      final single = touch('Sintel.2010.mkv');
      touch('Show/Pioneer.One.S01E01.mp4');
      final folder = p.join(root.path, 'Show');
      final first = container();
      await first.read(localMediaProvider.notifier).addFiles([single]);
      await first.read(localMediaProvider.notifier).addFolder(folder);
      touch('Show/Pioneer.One.S01E02.mp4');

      final next = container();
      await next.read(localMediaProvider.notifier).rescan();
      expect(next.read(localMediaProvider).entries, hasLength(3));
      expect(host.opened..sort(), [folder, single]..sort());
      expect(host.closed..sort(), [folder, single]..sort());
    });

    group('a folder or file this launch may not read', () {
      // What the sandbox answers for a path with no grant: EPERM (or, in a
      // run on Windows, access denied).
      final denied = OSError('Operation not permitted', Platform.isWindows ? 5 : 1);
      final locked = <String>{};
      final lockedFiles = <String>{};
      setUp(() {
        locked.clear();
        lockedFiles.clear();
      });

      ProviderContainer sandboxed({bool supported = true}) {
        final container = ProviderContainer(
          overrides: [
            userProvider.overrideWith(AdminUser.new),
            sharedPreferencesProvider.overrideWithValue(preferences),
            localMatchApiProvider.overrideWithValue(_NoMatches()),
            localFileAccessProvider.overrideWithValue(LocalFileAccess(
              host: host,
              supported: supported,
              lister: (directory) async {
                if (locked.any((path) => p.equals(path, directory.path) || p.isWithin(path, directory.path))) {
                  throw FileSystemException('Directory listing failed', directory.path, denied);
                }
                return listDirectory(directory);
              },
              fileProbe: (path) async => lockedFiles.contains(path) ? LocalReadFailure.noAccess : probeLocalFile(path),
              fileProbeSync: (path) => lockedFiles.contains(path) ? LocalReadFailure.noAccess : probeLocalFileSync(path),
            )),
          ],
        );
        addTearDown(container.dispose);
        return container;
      }

      /// A folder added by a build from before bookmarks: its films, one
      /// with progress, and no bookmark.
      Future<(String folder, String sintelId)> oldFolder() async {
        touch('Films/Sintel.2010.mkv');
        touch('Films/Big.Buck.Bunny.2008.mkv');
        touch('Films/Extras/Tears.of.Steel.2012.mkv');
        touch('Films/More/Elephants.Dream.2006.mkv');
        final folder = p.join(root.path, 'Films');
        host.failCreate = true;
        final first = sandboxed();
        expect(await first.read(localMediaProvider.notifier).addFolder(folder), 3);
        host.failCreate = false;
        final sintel = first.read(localMediaProvider).entries.firstWhere((e) => e.fileName == 'Sintel.2010.mkv');
        first.read(localMediaProvider.notifier).updateResume(sintel.id, const LocalResume(position: Duration(minutes: 7)));
        expect(first.read(localMediaProvider).folderBookmarks, isEmpty);
        return (folder, sintel.id);
      }

      test('Scan again keeps every film and its progress, and the folder asks for access', () async {
        final (folder, sintelId) = await oldFolder();
        locked.add(folder);

        final next = sandboxed();
        // The next launch looks, and marks the folder before any scan.
        await next.read(localMediaProvider.notifier).checkAccess();
        expect(next.read(localMediaProvider).folderProblems, {folder: LocalReadFailure.noAccess});

        await next.read(localMediaProvider.notifier).rescan();
        final state = next.read(localMediaProvider);
        expect(state.entries, hasLength(3));
        expect(state.byId(sintelId)!.resume.position, const Duration(minutes: 7));
        expect(state.folderProblems, {folder: LocalReadFailure.noAccess});
        expect(state.entries.every(state.needsAccess), isTrue);
        expect(sandboxed().read(localMediaProvider).entries, hasLength(3), reason: 'the kept list was not saved');
      });

      test('picking the folder again takes a bookmark and keeps the films and their progress', () async {
        final (folder, sintelId) = await oldFolder();
        locked.add(folder);
        final next = sandboxed();
        await next.read(localMediaProvider.notifier).rescan();

        // Another folder picked: nothing changes.
        expect(await next.read(localMediaProvider.notifier).regrantFolder(folder, root.path), isFalse);
        expect(next.read(localMediaProvider).folderProblems, {folder: LocalReadFailure.noAccess});

        // The picker's grant lets the app in for this launch.
        locked.clear();
        expect(await next.read(localMediaProvider.notifier).regrantFolder(folder, folder), isTrue);
        final state = next.read(localMediaProvider);
        expect(state.folderBookmarks, {folder: _encoded(folder)});
        expect(state.folderProblems, isEmpty);
        expect(state.entries, hasLength(3));
        expect(state.byId(sintelId)!.resume.position, const Duration(minutes: 7));
        expect(state.entries.any(state.needsAccess), isFalse);
        final again = sandboxed().read(localMediaProvider);
        expect(again.folderBookmarks, {folder: _encoded(folder)}, reason: 'the bookmark was not saved');
        expect(again.byId(sintelId)!.resume.position, const Duration(minutes: 7));
      });

      test('a folder under it that cannot be listed keeps its films; one really gone goes', () async {
        final (folder, _) = await oldFolder();
        File(p.join(folder, 'Big.Buck.Bunny.2008.mkv')).deleteSync();
        locked.add(p.join(folder, 'More'));
        final next = sandboxed();
        await next.read(localMediaProvider.notifier).rescan();
        expect(
          next.read(localMediaProvider).entries.map((e) => e.fileName),
          unorderedEquals(['Sintel.2010.mkv', 'Elephants.Dream.2006.mkv']),
        );
        expect(next.read(localMediaProvider).folderProblems, isEmpty);
      });

      test('where picking again cannot grant anything, a denied folder is a read error, not "needs access"', () async {
        touch('Films/Sintel.2010.mkv');
        final folder = p.join(root.path, 'Films');
        final first = sandboxed(supported: false);
        await first.read(localMediaProvider.notifier).addFolder(folder);
        locked.add(folder);
        await first.read(localMediaProvider.notifier).rescan();
        final state = first.read(localMediaProvider);
        expect(state.entries, hasLength(1));
        expect(state.folderProblems, {folder: LocalReadFailure.failed});
        expect(state.entries.any(state.needsAccess), isFalse);
      });

      test('a single file out of reach is readable again once the folder it is in is added', () async {
        final film = touch('Films/Sintel.2010.mkv');
        host.failCreate = true;
        final first = sandboxed();
        await first.read(localMediaProvider.notifier).addFiles([film]);
        host.failCreate = false;
        lockedFiles.add(film);
        final next = sandboxed();
        await next.read(localMediaProvider.notifier).checkAccess();
        expect(next.read(localMediaProvider).noAccess, hasLength(1));
        await next.read(localMediaProvider.notifier).addFolder(p.join(root.path, 'Films'));
        final state = next.read(localMediaProvider);
        expect(state.entries, hasLength(1));
        expect(state.needsAccess(state.entries.single), isFalse);
      });

      test('a single file without a bookmark keeps its details, asks for access, and picked again is readable', () async {
        final film = touch('Sintel.2010.mkv');
        touch('Sintel.2010.en.srt');
        host.failCreate = true;
        final first = sandboxed();
        await first.read(localMediaProvider.notifier).addFiles([film]);
        host.failCreate = false;
        final id = first.read(localMediaProvider).entries.single.id;
        first.read(localMediaProvider.notifier).updateResume(id, const LocalResume(position: Duration(minutes: 3)));
        expect(first.read(localMediaProvider).entries.single.subtitles, hasLength(1));

        lockedFiles.add(film);
        final next = sandboxed();
        await next.read(localMediaProvider.notifier).checkAccess();
        expect(next.read(localMediaProvider).noAccess, {id});
        await next.read(localMediaProvider.notifier).rescan();
        var state = next.read(localMediaProvider);
        final entry = state.entries.single;
        expect(state.needsAccess(entry), isTrue);
        expect(entry.subtitles, hasLength(1));
        expect(entry.size, 1);
        expect(entry.resume.position, const Duration(minutes: 3));

        lockedFiles.clear();
        expect(await next.read(localMediaProvider.notifier).addFiles([film]), 0);
        state = next.read(localMediaProvider);
        expect(state.needsAccess(state.entries.single), isFalse);
        expect(state.entries.single.bookmark, _encoded(film));
        expect(state.entries.single.resume.position, const Duration(minutes: 3));
      });
    });

    test('a removed folder takes its bookmark with it', () async {
      touch('Show/Pioneer.One.S01E01.mp4');
      final folder = p.join(root.path, 'Show');
      final first = container();
      await first.read(localMediaProvider.notifier).addFolder(folder);
      first.read(localMediaProvider.notifier).removeFolder(folder);
      expect(container().read(localMediaProvider).folderBookmarks, isEmpty);
    });

    // "Open with Chudder" from the Finder: the launch the file is opened in
    // may read it; a bookmark made then lets every later launch in.
    group('a file opened with Chudder from outside it', () {
      test('is added with a bookmark, resumes, and a later launch opens it through it', () async {
        final film = touch('Downloads/Sintel.2010.mkv');
        final first = container();
        final notifier = first.read(localMediaProvider.notifier);
        final entry = await notifier.entryForOpenedFile(film);
        expect(entry?.path, film);
        expect(entry?.bookmark, _encoded(film));
        notifier.updateResume(entry!.id, const LocalResume(position: Duration(minutes: 12)));

        // Opened again, in a later launch: the same entry, where it was left.
        final next = container();
        final again = await next.read(localMediaProvider.notifier).entryForOpenedFile(film);
        expect(next.read(localMediaProvider).entries, hasLength(1));
        expect(again?.resume.position, const Duration(minutes: 12));
        final grant = await next.read(localMediaProvider.notifier).openForReading(again!);
        expect(grant.path, film);
        expect(host.opened, [film]);
        await grant.release();
      });

      test('a content address another app lent plays as it is, never added', () async {
        final first = container();
        final entry = await first
            .read(localMediaProvider.notifier)
            .entryForOpenedFile('content://media/external/video/media/42', displayName: 'Holiday.2024.mp4');
        expect(entry?.path, 'content://media/external/video/media/42');
        expect(entry?.fileName, 'Holiday.2024.mp4');
        expect(entry?.parsed.title, 'Holiday');
        expect(first.read(localMediaProvider).entries, isEmpty);
        expect(host.created, isEmpty);
      });

      test('a file that is no video is not added', () async {
        final notes = touch('Downloads/notes.txt');
        final first = container();
        expect(await first.read(localMediaProvider.notifier).entryForOpenedFile(notes), isNull);
        expect(first.read(localMediaProvider).entries, isEmpty);
      });
    });
  });

  test('an entry keeps its bookmark through JSON, and one without stays without', () {
    final entry = LocalMediaEntry(path: '/films/a.mkv', addedAt: DateTime(2026), bookmark: 'Ym9va21hcms=');
    expect(LocalMediaEntry.fromJson(jsonDecode(jsonEncode(entry.toJson())))?.bookmark, 'Ym9va21hcms=');
    final bare = LocalMediaEntry(path: '/films/a.mkv', addedAt: DateTime(2026));
    expect(bare.toJson().containsKey('bookmark'), isFalse);
    expect(LocalMediaEntry.fromJson(bare.toJson())?.bookmark, isNull);
    expect(entry.copyWith(bookmark: () => null).bookmark, isNull);
  });
}
