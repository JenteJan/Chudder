// The Bazarr actions in the player's subtitle picker: a track's own menu has
// them only for a file next to the video that the connected Bazarr lists -
// not for one it doesn't know, not for a track inside the video, not while
// Bazarr can't be reached - and a remote reaches every one of them.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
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

/// [_closeSheet] while a notice's spinner turns, which never settles.
Future<void> _closeSheetByTime(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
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
  testWidgets('a fix picked by remote runs in the background: the menu closes at once, the notice takes no '
      'focus, the row says so and every stop is still reached', (tester) async {
    final setup = _film();
    // Bazarr's job takes a minute: long enough to look around meanwhile.
    setup.servers.jobTime = const Duration(minutes: 1);
    late BuildContext page;
    await pumpDpad(
      tester,
      overrides: await playerOverrides(setup.servers, setup.film, setup.known),
      child: Builder(
        builder: (context) {
          page = context;
          FladderSnack.setContext(context);
          return const SizedBox.expand();
        },
      ),
    );
    final localized = AppLocalizations.of(page);
    final container = ProviderScope.containerOf(page);
    Future<void> openPicker() async {
      showSubSelection(page);
      // Pumped by time, not settled: the notice's spinner never stops.
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    await openPicker();
    expect(await _menuOf(tester, setup.known), _bazarrActions);
    final entry = find.ancestor(
      of: find.descendant(of: find.byType(LookSheet), matching: find.text('Fix ALL CAPS')),
      matching: find.byType(FocusButton),
    );
    focusNodeIn(entry.first).requestFocus();
    await tester.pump();
    // Select, as the remote does; the fake servers answer the work it starts.
    await setup.servers.run(() => tester.sendKeyEvent(LogicalKeyboardKey.enter));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }

    expect(find.byType(LookSheet), findsNothing, reason: 'the menu closed straight away');
    expect(_row(setup.known), findsNothing, reason: 'and the picker with it, the film in view');
    final notice = find.text(localized.subtitleFixWorking);
    expect(notice, findsOneWidget, reason: 'a quiet notice says it is under way');
    final noticeRoot = find
        .ancestor(
          of: notice,
          matching: find.byWidgetPredicate((w) => '${w.runtimeType}' == '_NotificationOverlayWidget'),
        )
        .evaluate()
        .single;
    bool inNotice(FocusNode? node) {
      final context = node?.context;
      if (context == null) return false;
      var found = identical(context, noticeRoot);
      (context as Element).visitAncestorElements((ancestor) {
        found = found || identical(ancestor, noticeRoot);
        return !found;
      });
      return found;
    }

    expect(
      FocusManager.instance.rootScope.descendants.where((n) => n.canRequestFocus && !n.skipTraversal && inNotice(n)),
      isEmpty,
      reason: 'nothing in the notice takes the selection',
    );
    expect(inNotice(FocusManager.instance.primaryFocus), isFalse);
    expect(container.read(subtitleFixesRunningProvider), hasLength(1));

    // Back in the picker meanwhile: the row says it is being fixed, offers no
    // second fix, and the remote still reaches everything.
    await openPicker();
    final row = _row(setup.known);
    expect(find.descendant(of: row, matching: find.text(localized.subtitleFixRowBusy)), findsOneWidget);
    final list = find.ancestor(of: row, matching: find.byType(ListView)).first;
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: list);
    expect(await _menuOf(tester, setup.known), isEmpty, reason: 'no second fix while the first runs');
    await _closeSheetByTime(tester);

    // Bazarr's job done: the notice says so, the row is plain again.
    for (var i = 0; i < 120 && container.read(subtitleFixesRunningProvider).isNotEmpty; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text(localized.subtitleFixDone), findsOneWidget);
    expect(setup.servers.disk[setup.known], contains('\nWho is there?\n'));
    await tester.pump(const Duration(seconds: 6));
  });
}
