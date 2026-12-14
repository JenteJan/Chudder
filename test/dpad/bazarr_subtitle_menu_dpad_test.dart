// The Bazarr actions in the player's subtitle picker: a track's own menu has
// them only for a file next to the video that the connected Bazarr lists -
// not for one it doesn't know, not for a track inside the video, not while
// Bazarr can't be reached - and a remote reaches every one of them.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/video_player/components/video_player_options_sheet.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_menu_button.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';

import '../helpers/fake_subtitle_player.dart';
import '../helpers/fake_subtitle_servers.dart';
import 'dpad_walk.dart';

const _bazarrActions = ['Sync to the audio', 'Translate into…', 'Fix common errors', 'Fix ALL CAPS'];

/// A film with a track inside it, an .srt Bazarr lists and one it doesn't.
({FakeSubtitleServers servers, FakeVideo film, String known, String unknown}) _film() {
  final film = FakeVideo.movie(
    itemId: 'film',
    title: 'The Film',
    folder: '/m/The Film',
    baseName: 'The Film',
    embedded: ['eng'],
  );
  final servers = FakeSubtitleServers([film]);
  final known = servers.addSubtitle(film, 'en.srt', sampleSrt);
  final unknown = servers.addSubtitle(film, 'nl.srt', sampleSrt, bazarrKnows: false);
  return (servers: servers, film: film, known: known, unknown: unknown);
}

/// The picker open, with Bazarr's answer about the film in.
Future<void> _openPicker(WidgetTester tester, FakeSubtitleServers servers, FakeVideo film, String playing) async {
  await openDpad(
    tester,
    (context) => showSubSelection(context),
    overrides: await playerOverrides(servers, film, playing),
  );
  await tester.pump(const Duration(seconds: 1));
  await tester.pumpAndSettle();
}

/// The row of a file by its path, or of the track inside the video by its
/// number; rows are keyed 'index|path'.
Finder _row(String path) => find.byWidgetPredicate((w) {
  final key = w.key;
  if (w is! LookChoiceRow || key is! ValueKey<String>) return false;
  return path.startsWith('/') ? key.value.endsWith('|$path') : key.value == path;
});

/// Opens the menu of the row for [path] (see [_row]) the way a remote does - right from
/// the row to its menu button, OK - and returns the entries' labels. Null
/// when the row has no menu.
Future<List<String>?> _menuOf(WidgetTester tester, String path) async {
  final row = _row(path);
  expect(row, findsOneWidget, reason: '$path is listed');
  if ((tester.widget(row) as LookChoiceRow).menu == null) return null;
  final button = find.descendant(of: row, matching: find.byType(FocusButton)).first;
  final menu = find.descendant(of: row, matching: find.byType(LookMenuButton));
  await expectPress(tester, from: button, key: LogicalKeyboardKey.arrowRight, to: menu);
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
  final sheet = find.byType(LookSheet);
  expect(sheet, findsOneWidget, reason: 'a remote gets the menu as a sheet');
  return [
    for (final label in _bazarrActions)
      if (find.descendant(of: sheet, matching: find.text(label)).evaluate().isNotEmpty) label,
  ];
}

Future<void> _closeSheet(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a file Bazarr lists: its actions in the menu, every one reachable by remote', (tester) async {
    final setup = _film();
    await _openPicker(tester, setup.servers, setup.film, setup.known);
    expect(await _menuOf(tester, setup.known), _bazarrActions);
    final sheet = find.byType(LookSheet);
    final walk = await walkDpad(tester);
    walk.expectStartsInside(sheet);
    walk.expectAllReachable(within: sheet);
    for (final label in _bazarrActions) {
      final entry = find.ancestor(
        of: find.descendant(of: sheet, matching: find.text(label)),
        matching: find.byType(FocusButton),
      );
      expect(entry, findsWidgets, reason: '$label is a stop of its own');
    }
    await _closeSheet(tester);
  });

  testWidgets('a file Bazarr does not list, and a track inside the video: none of them', (tester) async {
    final setup = _film();
    await _openPicker(tester, setup.servers, setup.film, setup.known);
    expect(await _menuOf(tester, setup.unknown), isEmpty);
    await _closeSheet(tester);
    final inside = await _menuOf(tester, '1|null');
    expect(inside ?? const <String>[], isEmpty);
    if (inside != null) await _closeSheet(tester);
  });

  testWidgets('Bazarr unreachable: none of them, the rest of the menu still there', (tester) async {
    final setup = _film();
    setup.servers.failures['GET system/searches'] = const FakeFailure.status(503);
    await _openPicker(tester, setup.servers, setup.film, setup.known);
    expect(await _menuOf(tester, setup.known), isEmpty);
    expect(find.descendant(of: find.byType(LookSheet), matching: find.byType(FocusButton)), findsWidgets);
    await _closeSheet(tester);
  });
}
