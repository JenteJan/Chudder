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

    test('a removed folder takes its bookmark with it', () async {
      touch('Show/Pioneer.One.S01E01.mp4');
      final folder = p.join(root.path, 'Show');
      final first = container();
      await first.read(localMediaProvider.notifier).addFolder(folder);
      first.read(localMediaProvider.notifier).removeFolder(folder);
      expect(container().read(localMediaProvider).folderBookmarks, isEmpty);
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
