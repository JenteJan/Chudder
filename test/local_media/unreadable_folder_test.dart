// A folder the system will not let the app list - on a Mac, one added by a
// build from before bookmarks - must never read as an empty one: "Scan again"
// once dropped every film in it, watch progress included, while the files
// were still on disk. Here the folder is really made unreadable (a deny rule
// on Windows, mode 000 elsewhere); where that cannot be done (running as
// root) the test is skipped.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/local_media/local_media_entry.dart';
import 'package:chudder/models/local_media/local_media_matcher.dart';
import 'package:chudder/providers/local_media_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/local_file_access.dart';

import '../dpad/dpad_fakes.dart';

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

/// Takes the right to list [folder] away; returns how to give it back, or
/// null when the folder stays listable anyway.
Future<Future<void> Function()?> _lock(String folder) async {
  if (Platform.isWindows) {
    final user = Platform.environment['USERNAME'];
    if (user == null) return null;
    await Process.run('icacls', [folder, '/deny', '$user:(RD)']);
    Future<void> unlock() async => Process.run('icacls', [folder, '/remove:d', user]);
    try {
      await Directory(folder).list().toList();
      await unlock();
      return null;
    } on FileSystemException {
      return unlock;
    }
  }
  await Process.run('chmod', ['000', folder]);
  Future<void> unlock() async => Process.run('chmod', ['755', folder]);
  try {
    await Directory(folder).list().toList();
    await unlock();
    return null;
  } on FileSystemException {
    return unlock;
  }
}

void main() {
  late Directory root;
  late SharedPreferences preferences;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('unreadable_folder');
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
  });
  tearDown(() => root.deleteSync(recursive: true));

  ProviderContainer container() {
    final container = ProviderContainer(
      overrides: [
        userProvider.overrideWith(AdminUser.new),
        sharedPreferencesProvider.overrideWithValue(preferences),
        localMatchApiProvider.overrideWithValue(_NoMatches()),
        localFileAccessProvider.overrideWithValue(LocalFileAccess(supported: false)),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('Scan again over a folder that cannot be listed keeps every film and its progress', () async {
    final folder = p.join(root.path, 'Films');
    for (final name in ['Sintel.2010.mkv', 'Big.Buck.Bunny.2008.mkv']) {
      File(p.join(folder, name))
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
    }
    final first = container();
    expect(await first.read(localMediaProvider.notifier).addFolder(folder), 2);
    final sintel = first.read(localMediaProvider).entries.firstWhere((entry) => entry.fileName == 'Sintel.2010.mkv');
    first.read(localMediaProvider.notifier).updateResume(sintel.id, const LocalResume(position: Duration(minutes: 7)));

    final unlock = await _lock(folder);
    if (unlock == null) {
      markTestSkipped('this folder could not be made unreadable here');
      return;
    }
    addTearDown(unlock);

    // A later launch, which cannot read the folder.
    final next = container();
    await next.read(localMediaProvider.notifier).rescan();
    final entries = next.read(localMediaProvider).entries;
    expect(entries.map((entry) => entry.fileName), unorderedEquals(['Sintel.2010.mkv', 'Big.Buck.Bunny.2008.mkv']));
    expect(entries.firstWhere((entry) => entry.id == sintel.id).resume.position, const Duration(minutes: 7));
    expect(container().read(localMediaProvider).entries, hasLength(2), reason: 'the kept list was not saved');

    // Readable again (picked again): still both, still where it was left.
    await unlock();
    await next.read(localMediaProvider.notifier).addFolder(folder);
    final after = next.read(localMediaProvider).entries;
    expect(after, hasLength(2));
    expect(after.firstWhere((entry) => entry.id == sintel.id).resume.position, const Duration(minutes: 7));
  });
}
