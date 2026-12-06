// The Local files page, by remote and by pointer: where focus starts, that
// every control is in reach, adding a folder, and fixing a match.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/local_media/local_media_entry.dart';
import 'package:chudder/models/local_media/local_media_matcher.dart';
import 'package:chudder/providers/local_media_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/local_media/local_media_match_dialog.dart';
import 'package:chudder/screens/local_media/local_media_screen.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import '../dpad/dpad_fakes.dart';
import '../dpad/dpad_walk.dart';

class _FakePicker implements LocalMediaPicker {
  _FakePicker(this.folder);
  final String? folder;
  int folderPicks = 0;

  @override
  bool get canPickFiles => true;

  @override
  Future<List<String>> pickFiles(BuildContext context) async => const [];

  @override
  Future<String?> pickFolder(BuildContext context) async {
    folderPicks++;
    return folder;
  }
}

class _FakeApi implements LocalMatchApi {
  @override
  bool get canSearchRemote => true;

  @override
  Future<List<LocalEpisodeCandidate>> libraryEpisodes(String seriesId, {int? season}) async => const [];

  @override
  Future<List<LocalMatchCandidate>> searchLibrary(String query, {required bool series}) async => [
        if (!series && 'sintel'.contains(query.toLowerCase()))
          const LocalMatchCandidate(
            source: LocalMatchSource.library,
            id: 'sintel-id',
            name: 'Sintel',
            year: 2010,
            isSeries: false,
          ),
      ];

  @override
  Future<List<LocalMatchCandidate>> searchRemote(String query, {int? year, required bool series}) async => const [];
}

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('local_media_screen'));
  tearDown(() => root.deleteSync(recursive: true));

  String touch(String relative) {
    final file = File(p.join(root.path, relative))
      ..createSync(recursive: true)
      ..writeAsStringSync('x');
    return file.path;
  }

  Future<List<Override>> overrides({List<LocalMediaEntry> entries = const [], LocalMediaPicker? picker}) async {
    SharedPreferences.setMockInitialValues({
      if (entries.isNotEmpty)
        localMediaLibraryKey: jsonEncode({
          'folders': [root.path],
          'entries': entries.map((entry) => entry.toJson()).toList(),
        }),
    });
    return [
      ...playerFakes,
      sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
      localMatchApiProvider.overrideWithValue(_FakeApi()),
      localMediaPickerProvider.overrideWithValue(picker ?? _FakePicker(null)),
    ];
  }

  List<LocalMediaEntry> someEntries() => [
        LocalMediaEntry(
          path: touch('Sintel.2010.1080p.mkv'),
          addedAt: DateTime(2026),
          folder: root.path,
          subtitles: [LocalSubtitle(path: touch('Sintel.2010.1080p.en.srt'), language: 'eng')],
          matches: const {
            'user': LocalMediaMatch(source: LocalMatchSource.library, itemId: 'sintel-id', name: 'Sintel', year: 2010),
          },
          resume: const LocalResume(position: Duration(minutes: 4), duration: Duration(minutes: 15)),
        ),
        LocalMediaEntry(path: touch('Pioneer One/Pioneer.One.S01E02.mp4'), addedAt: DateTime(2026), folder: root.path),
        LocalMediaEntry(path: touch('Pioneer One/Pioneer.One.S01E01.mp4'), addedAt: DateTime(2026), folder: root.path),
      ];

  testWidgets('empty, a remote starts on adding a folder and reaches every control', (tester) async {
    await pumpDpad(tester, overrides: await overrides(), child: const Material(child: LocalMediaView()));
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.ancestor(of: find.text('Add folder'), matching: find.byType(LookButton)));
    walk.expectAllReachable(within: find.byType(LocalMediaView));
  });

  testWidgets('with files, a remote starts on the first film and reaches every row and button', (tester) async {
    await pumpDpad(
      tester,
      overrides: await overrides(entries: someEntries()),
      child: const Material(child: LocalMediaView()),
    );
    // Films first, then the show with its episodes in order.
    expect(find.text('Sintel (2010)'), findsOneWidget);
    expect(find.text('Pioneer One'), findsOneWidget);
    final first = tester.getTopLeft(find.text('S01E01'));
    final second = tester.getTopLeft(find.text('S01E02'));
    expect(first.dy < second.dy || (first.dy == second.dy && first.dx < second.dx), isTrue);

    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(LocalMediaRow).first);
    walk.expectAllReachable(within: find.byType(LocalMediaView));
  });

  testWidgets('adding a folder scans it and lists what it found', (tester) async {
    touch('Films/Sintel.2010.mkv');
    touch('Films/Sintel.2010.nl.srt');
    final picker = _FakePicker(p.join(root.path, 'Films'));
    await pumpDpad(tester, overrides: await overrides(picker: picker), child: const Material(child: LocalMediaView()));

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    // The scan reads the disk: give it real time.
    for (var i = 0; i < 10 && find.byType(LocalMediaRow).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    // Matching runs on (the fake library knows Sintel) and settles.
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('1 video added'), findsWidgets);
    // The snack goes away by itself.
    await tester.pump(const Duration(seconds: 6));
    expect(picker.folderPicks, 1);
    expect(find.byType(LocalMediaRow), findsOneWidget);
    expect(find.textContaining('Sintel'), findsWidgets);
  });

  testWidgets('the match dialog starts on the best result and can reach everything', (tester) async {
    final entry = someEntries().first;
    await openDpad(
      tester,
      (context) => showLocalMatchDialog(context, entry),
      overrides: await overrides(entries: [entry]),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sintel (2010)'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.ancestor(of: find.text('Sintel (2010)'), matching: find.byType(FocusButton)).first);
    walk.expectAllReachable(within: find.byType(LocalMatchDialog));
  });

  testWidgets('choosing to keep the file name pins it as unmatched', (tester) async {
    final entry = someEntries().first;
    late WidgetRef widgetRef;
    await pumpDpad(
      tester,
      overrides: await overrides(entries: [entry]),
      child: Material(
        child: Consumer(builder: (context, ref, _) {
          widgetRef = ref;
          return TextButton(onPressed: () => showLocalMatchDialog(context, entry), child: const Text('open'));
        }),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use the file name'), warnIfMissed: false);
    await tester.pumpAndSettle();
    final match = widgetRef.read(localMediaProvider).byId(entry.id)?.matchFor('user');
    expect(match?.source, LocalMatchSource.none);
    expect(match?.pinned, isTrue);
  });
}
