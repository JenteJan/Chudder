// The timing check in a subtitle file's own menu, in the player's picker: it
// starts when the menu opens, says it is checking in a dimmed entry a remote
// passes over, then in the same place offers the fix it found - "Fix speed and
// shift", with what it found under it - which a remote reaches and which
// makes Bazarr's two mods. A file that fits gets a dimmed line, no fix. A
// menu closed before the check is done stops it. And the same entry by mouse,
// in the menu that hangs off the ⋯ button.
//
// "Correct while playing": the way for an account that cannot change the
// server's file (no subtitle rights, no Bazarr), and a second choice under
// the fix for one that can; the row says so after, and "Undo correction"
// takes it back - by remote and by mouse. And the player's own notice when
// the check finds the playing file out of sync: reached by remote at once,
// gone with Back.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/subtitles/subtitle_timing_fit.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_check.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_memory.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_watch.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/subtitles/subtitle_track_actions.dart';
import 'package:chudder/screens/video_player/components/subtitle_timing_notice.dart';
import 'package:chudder/screens/video_player/components/video_player_options_sheet.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/util/background_work.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_menu_button.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';

import '../helpers/fake_subtitle_player.dart';
import '../helpers/fake_subtitle_servers.dart';
import 'dpad_walk.dart';

typedef _Setup = ({FakeSubtitleServers servers, FakeVideo film, String path});

/// A film with an English text track inside it and an .en.srt next to it,
/// timed `video = file * rate.scale + offset`.
_Setup _film({SubtitleRatePair rate = const SubtitleRatePair(1, 1), double offset = 0}) {
  final film = FakeVideo.movie(
    itemId: 'film',
    title: 'The Film',
    folder: '/m/The Film',
    baseName: 'The Film',
    bazarrId: 7,
    embedded: ['eng'],
  );
  final servers = FakeSubtitleServers([film]);
  final reference = filmLineStarts(lines: 600, from: 120);
  servers.embeddedText[film.itemId] = {0: srtAt(reference)};
  final path = servers.addSubtitle(
    film,
    'en.srt',
    srtAt([for (final t in reference) (t - offset) / rate.scale].where((t) => t >= 0)),
  );
  return (servers: servers, film: film, path: path);
}

Finder _row(String path) => find.byWidgetPredicate((w) {
  final key = w.key;
  return w is LookChoiceRow && key is ValueKey<String> && key.value.endsWith('|$path');
});

Finder _entry(String label) => find.ancestor(
  of: find.descendant(of: find.byType(LookSheet), matching: find.text(label)),
  matching: find.byType(FocusButton),
);

Future<void> _pumpFor(WidgetTester tester, Duration total) async {
  for (var t = Duration.zero; t < total; t += const Duration(milliseconds: 250)) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

/// The picker open over the playing film, then the file's menu opened the
/// way a remote does - right from the row to its ⋯, OK - with the fake
/// servers answering the check it starts.
///
/// [canFix] false: an account that cannot change the server's subtitles.
Future<void> _openMenu(WidgetTester tester, _Setup setup, {bool canFix = true}) async {
  await openDpad(tester, (context) {
    _page = context;
    FladderSnack.setContext(context);
    showSubSelection(context);
  }, overrides: await playerOverrides(setup.servers, setup.film, setup.path, admin: canFix, bazarrConnected: canFix));
  await _pumpFor(tester, const Duration(seconds: 1));
  await _openRowMenu(tester, setup);
}

/// The page under the picker, to open it again.
late BuildContext _page;

/// The picker open again over the film.
Future<void> _reopenPicker(WidgetTester tester) async {
  showSubSelection(_page);
  await _pumpFor(tester, const Duration(seconds: 1));
}

/// The file's menu opened from its row the way a remote does.
Future<void> _openRowMenu(WidgetTester tester, _Setup setup) async {
  final row = _row(setup.path);
  final button = find.descendant(of: row, matching: find.byType(FocusButton)).first;
  final menu = find.descendant(of: row, matching: find.byType(LookMenuButton));
  await expectPress(tester, from: button, key: LogicalKeyboardKey.arrowRight, to: menu);
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  expect(find.byType(LookSheet), findsOneWidget, reason: 'a remote gets the menu as a sheet');
}

/// Whether [node] is the control showing [label].
bool _isIn(FocusNode node, String label) {
  final context = node.context;
  if (context == null) return false;
  return find.descendant(of: find.byWidget(context.widget), matching: find.text(label)).evaluate().isNotEmpty;
}

/// [body] with every request of the app - the check's own reads too, which
/// start as a menu builds - going to the fake servers.
Future<void> _withServers(_Setup setup, Future<void> Function() body) => setup.servers.run(body);

void main() {
  setUp(() => backgroundWorkInline = true);
  tearDown(() => backgroundWorkInline = false);

  testWidgets('a 25 fps file 72 s off: checking first, passed over; then "Fix speed and shift", reached by remote, '
      'which makes Bazarr\'s two mods', (tester) async {
    final setup = _film(rate: const SubtitleRatePair(25, 23.976), offset: -72.04);
    await _withServers(setup, () async {
      // The server extracts the track for a few seconds first.
      setup.servers.embeddedDelay = const Duration(seconds: 3);
      await _openMenu(tester, setup);

      final sheet = find.byType(LookSheet);
      expect(find.descendant(of: sheet, matching: find.text('Checking the timing…')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.textContaining('track inside the video')), findsOneWidget);
      final checking = tester.getRect(find.descendant(of: sheet, matching: find.text('Checking the timing…')));
      final sheetTop = tester.getRect(sheet).top;
      var walk = await walkDpad(tester);
      walk.expectStartsInside(sheet);
      expect(
        walk.reached.where((n) => _isIn(n, 'Checking the timing…')),
        isEmpty,
        reason: 'the entry while checking is no stop',
      );

      await _pumpFor(tester, const Duration(seconds: 5));
      final fix = _entry('Fix speed and shift');
      expect(fix, findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('Made for a 25 fps version and 72 s off')), findsOneWidget);
      expect(
        tester.getRect(find.descendant(of: sheet, matching: find.text('Fix speed and shift'))).top -
            tester.getRect(sheet).top,
        checking.top - sheetTop,
        reason: 'in the same place',
      );
      // The correction while playing, the choice that changes nothing on the
      // server, under it - the one entry the menu gained.
      final correct = tester.getRect(find.descendant(of: sheet, matching: find.text('Correct while playing')));
      expect(correct.top, greaterThan(tester.getRect(find.text('Fix speed and shift')).top));
      expect(correct.top, lessThan(tester.getRect(find.descendant(of: sheet, matching: find.text('Sync to the audio'))).top));
      walk = await walkDpad(tester);
      walk.expectAllReachable(within: sheet);

      focusNodeIn(fix).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      // Fixed, checked again, and said so.
      final said = find.text('The timing now matches the video');
      for (var i = 0; i < 80 && said.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(said, findsOneWidget, reason: 'checked again, and said');
      expect(setup.servers.toolCalls.map((c) => c.action), [
        'change_FPS(from=25,to=23.976)',
        'shift_offset(h=0,m=-1,s=-12,ms=-40)',
      ]);
      expect(setup.servers.embeddedReads, 1, reason: 'the track inside the video read once');
      await _pumpFor(tester, const Duration(seconds: 10));
    });
  });

  testWidgets('a file that fits: a dimmed line in the same place, no fix', (tester) async {
    final setup = _film();
    await _withServers(setup, () async {
      await _openMenu(tester, setup);
      await _pumpFor(tester, const Duration(seconds: 2));
      final sheet = find.byType(LookSheet);
      expect(find.descendant(of: sheet, matching: find.text('Timing matches the video')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.textContaining('Fix speed')), findsNothing);
      final walk = await walkDpad(tester);
      walk.expectAllReachable(within: sheet);
      expect(
        walk.reached.where((n) => _isIn(n, 'Timing matches the video')),
        isEmpty,
        reason: 'nothing to do there: no stop',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _pumpFor(tester, const Duration(seconds: 1));
    });
  });

  testWidgets('the menu closed while the server extracts the track: the check stops, nothing is kept', (tester) async {
    final setup = _film(rate: const SubtitleRatePair(25, 23.976), offset: -72.04);
    await _withServers(setup, () async {
      setup.servers.embeddedDelay = const Duration(seconds: 30);
      await _openMenu(tester, setup);
      await _pumpFor(tester, const Duration(seconds: 2));
      final container = ProviderScope.containerOf(tester.element(find.byType(LookSheet)));
      final key = setup.servers.fileRef(setup.film, setup.path).fixKey;
      expect(container.read(subtitleTimingChecksProvider)[key]?.running, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _pumpFor(tester, const Duration(seconds: 1));
      expect(find.byType(LookSheet), findsNothing);
      expect(container.read(subtitleTimingChecksProvider)[key], isNull);
      await _pumpFor(tester, const Duration(seconds: 31));
      expect(container.read(subtitleTimingChecksProvider)[key], isNull, reason: 'the late answer is dropped');
    });
  });

  testWidgets('the subtitle manager: the same entry in a file\'s sheet, the fix reached by remote', (tester) async {
    final setup = _film(rate: const SubtitleRatePair(25, 23.976), offset: -72.04);
    await _withServers(setup, () async {
      await openDpad(tester, (context) {
        FladderSnack.setContext(context);
        showSubtitleManager(
          context,
          itemId: setup.film.itemId,
          itemName: 'The Film',
          mediaSourceId: setup.film.sourceId,
        );
      }, overrides: await playerOverrides(setup.servers, setup.film, setup.path));
      await _pumpFor(tester, const Duration(seconds: 1));
      final row = find.ancestor(of: find.text('The Film.en.srt'), matching: find.byType(FocusButton)).first;
      focusNodeIn(row).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await _pumpFor(tester, const Duration(seconds: 2));
      final sheet = find.byType(LookSheet);
      expect(find.descendant(of: sheet, matching: find.text('Made for a 25 fps version and 72 s off')), findsOneWidget);
      final walk = await walkDpad(tester);
      walk.expectStartsInside(sheet);
      walk.expectAllReachable(within: sheet);
      expect(_entry('Fix speed and shift'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _pumpFor(tester, const Duration(seconds: 1));
    });
  });

  testWidgets('after Bazarr refused a sync: "Try again with speed correction", reached by remote, asks the wide sync', (
    tester,
  ) async {
    final setup = _film(rate: const SubtitleRatePair(25, 23.976), offset: -72.04);
    // No track inside the video to compare with: the wide sync is the way.
    setup.servers.embeddedText.clear();
    setup.servers.jobTime = const Duration(seconds: 5);
    await _withServers(setup, () async {
      await openDpad(tester, (context) {
        FladderSnack.setContext(context);
        ProviderScope.containerOf(
          context,
        ).read(subtitleTimingChecksProvider.notifier).syncRefused(setup.servers.fileRef(setup.film, setup.path).fixKey);
        showSubSelection(context);
      }, overrides: await playerOverrides(setup.servers, setup.film, setup.path));
      await _pumpFor(tester, const Duration(seconds: 1));
      final row = _row(setup.path);
      final button = find.descendant(of: row, matching: find.byType(FocusButton)).first;
      final menu = find.descendant(of: row, matching: find.byType(LookMenuButton));
      await expectPress(tester, from: button, key: LogicalKeyboardKey.arrowRight, to: menu);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _pumpFor(tester, const Duration(seconds: 2));
      final sheet = find.byType(LookSheet);
      final wide = _entry('Try again with speed correction');
      expect(wide, findsOneWidget);
      final walk = await walkDpad(tester);
      walk.expectAllReachable(within: sheet);
      focusNodeIn(wide).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _pumpFor(tester, const Duration(seconds: 30));
      final sync = setup.servers.toolCalls.single;
      expect(sync.action, 'sync');
      expect(sync.fields['max_offset_seconds'], '300');
      expect(sync.fields['no_fix_framerate'], 'False');
      await _pumpFor(tester, const Duration(seconds: 10));
    });
  });

  testWidgets('by mouse: the same entry in the menu off the ⋯ button, the fix offered once found', (tester) async {
    final setup = _film(rate: const SubtitleRatePair(25, 23.976), offset: -72.04);
    await _withServers(setup, () async {
      tester.view.physicalSize = tvSize;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late BuildContext page;
      await tester.pumpWidget(
        dpadApp(
          overrides: await playerOverrides(setup.servers, setup.film, setup.path),
          layout: const AdaptiveLayoutModel(
            viewSize: ViewSize.desktop,
            layoutMode: LayoutMode.dual,
            inputDevice: InputDevice.pointer,
            television: false,
            platform: TargetPlatform.windows,
            isDesktop: true,
            posterDefaults: PosterDefaults(size: 350, ratio: 0.55),
            controller: {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: Builder(
            builder: (context) {
              page = context;
              return const SizedBox.expand();
            },
          ),
        ),
      );
      showSubSelection(page);
      await _pumpFor(tester, const Duration(seconds: 1));
      final menu = find.descendant(of: _row(setup.path), matching: find.byType(LookMenuButton));
      await tester.tap(menu);
      await _pumpFor(tester, const Duration(seconds: 2));
      expect(find.text('Fix speed and shift'), findsOneWidget);
      expect(find.text('Made for a 25 fps version and 72 s off'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _pumpFor(tester, const Duration(seconds: 1));
    });
  });

  testWidgets('an account that cannot fix the file: "Correct while playing", reached by remote; the row says so; '
      '"Undo correction" takes it back', (tester) async {
    final setup = _film(rate: const SubtitleRatePair(25, 23.976), offset: -72.04);
    await _withServers(setup, () async {
      await _openMenu(tester, setup, canFix: false);
      await _pumpFor(tester, const Duration(seconds: 2));
      final sheet = find.byType(LookSheet);
      expect(find.descendant(of: sheet, matching: find.textContaining('Fix speed')), findsNothing);
      final correct = _entry('Correct while playing');
      expect(correct, findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('Made for a 25 fps version and 72 s off')), findsOneWidget);
      var walk = await walkDpad(tester);
      walk.expectAllReachable(within: sheet);
      focusNodeIn(correct).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _pumpFor(tester, const Duration(seconds: 2));
      expect(find.byType(LookSheet), findsNothing, reason: 'answered: the menu closes');
      expect(_row(setup.path), findsNothing, reason: 'and the picker: back to the film');
      final container = ProviderScope.containerOf(_page);
      final key = setup.servers.fileRef(setup.film, setup.path).fixKey;
      expect(container.read(subtitleFileCorrectedProvider(key)), isTrue);
      expect(setup.servers.toolCalls, isEmpty, reason: 'nothing asked of the server');
      await _reopenPicker(tester);
      expect(find.descendant(of: _row(setup.path), matching: find.textContaining('Speed corrected')), findsOneWidget);

      // The menu again: the correction can be undone, by remote.
      await _openRowMenu(tester, setup);
      final undo = _entry('Undo correction');
      expect(undo, findsOneWidget);
      expect(find.descendant(of: find.byType(LookSheet), matching: find.text('Corrected while playing')), findsOneWidget);
      walk = await walkDpad(tester);
      walk.expectAllReachable(within: find.byType(LookSheet));
      focusNodeIn(undo).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _pumpFor(tester, const Duration(seconds: 2));
      expect(container.read(subtitleFileCorrectedProvider(key)), isFalse);
      await _reopenPicker(tester);
      expect(find.descendant(of: _row(setup.path), matching: find.textContaining('corrected')), findsNothing);
      await _pumpFor(tester, const Duration(seconds: 5));
    });
  });

  testWidgets('who can fix it: the fix first, "Correct while playing" under it; corrected, the row asks to fix the file', (
    tester,
  ) async {
    final setup = _film(rate: const SubtitleRatePair(25, 23.976), offset: -72.04);
    await _withServers(setup, () async {
      await _openMenu(tester, setup);
      await _pumpFor(tester, const Duration(seconds: 2));
      final fix = _entry('Fix speed and shift');
      final correct = _entry('Correct while playing');
      expect(fix, findsOneWidget);
      expect(correct, findsOneWidget);
      expect(tester.getRect(correct).top, greaterThan(tester.getRect(fix).top));
      final walk = await walkDpad(tester);
      walk.expectAllReachable(within: find.byType(LookSheet));
      focusNodeIn(correct).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _pumpFor(tester, const Duration(seconds: 2));
      await _reopenPicker(tester);
      expect(
        find.descendant(of: _row(setup.path), matching: find.textContaining('Corrected while playing · Fix the file')),
        findsOneWidget,
      );
      expect(setup.servers.toolCalls, isEmpty);
      await _pumpFor(tester, const Duration(seconds: 5));
    });
  });

  testWidgets('by mouse, an account that cannot fix the file: "Correct while playing" off the ⋯ button', (tester) async {
    final setup = _film(rate: const SubtitleRatePair(25, 23.976), offset: -72.04);
    await _withServers(setup, () async {
      tester.view.physicalSize = tvSize;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late BuildContext page;
      await tester.pumpWidget(
        dpadApp(
          overrides: await playerOverrides(setup.servers, setup.film, setup.path, admin: false, bazarrConnected: false),
          layout: const AdaptiveLayoutModel(
            viewSize: ViewSize.desktop,
            layoutMode: LayoutMode.dual,
            inputDevice: InputDevice.pointer,
            television: false,
            platform: TargetPlatform.windows,
            isDesktop: true,
            posterDefaults: PosterDefaults(size: 350, ratio: 0.55),
            controller: {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: Builder(
            builder: (context) {
              page = context;
              FladderSnack.setContext(context);
              return const SizedBox.expand();
            },
          ),
        ),
      );
      showSubSelection(page);
      await _pumpFor(tester, const Duration(seconds: 1));
      await tester.tap(find.descendant(of: _row(setup.path), matching: find.byType(LookMenuButton)));
      await _pumpFor(tester, const Duration(seconds: 2));
      expect(find.text('Fix speed and shift'), findsNothing);
      await tester.tap(find.text('Correct while playing'));
      await _pumpFor(tester, const Duration(seconds: 2));
      showSubSelection(page);
      await _pumpFor(tester, const Duration(seconds: 1));
      expect(find.descendant(of: _row(setup.path), matching: find.textContaining('Speed corrected')), findsOneWidget);
      await _pumpFor(tester, const Duration(seconds: 5));
    });
  });

  group('the notice while watching', () {
    SubtitleTimingNotice notice(_Setup setup, SubtitleTimingNoticeKind kind) => SubtitleTimingNotice(
      kind: kind,
      file: setup.servers.fileRef(setup.film, setup.path),
      verdict: const SubtitleTimingVerdict(
        state: SubtitleTimingState.off,
        best: SubtitleTimingFit(SubtitleRatePair(25, 23.976), -72.05, 590),
        cues: 600,
        referenceCues: 600,
      ),
    );

    /// The notice over a player that has the focus, as the controls hold it.
    Future<void> show(WidgetTester tester, _Setup setup, SubtitleTimingNotice shown, {bool canFix = true}) async {
      await pumpDpad(
        tester,
        overrides: [
          ...await playerOverrides(setup.servers, setup.film, setup.path, admin: canFix, bazarrConnected: canFix),
          subtitleTimingWatchProvider.overrideWith(() => _Shown(shown)),
        ],
        child: Builder(
          builder: (context) {
            FladderSnack.setContext(context);
            return const Stack(
              children: [
                Focus(autofocus: true, child: SizedBox.expand()),
                SubtitleTimingNoticeLayer(),
              ],
            );
          },
        ),
      );
    }

    Finder answer(int index) => find.byKey(ValueKey('subtitle-timing-notice-$index'));

    testWidgets('who can fix it: "Correct while playing" holds the remote, "Fix the file" next to it - a stray OK '
        'does not rewrite the file; Back sends it away', (tester) async {
      final setup = _film(rate: const SubtitleRatePair(25, 23.976), offset: -72.04);
      await _withServers(setup, () async {
        await show(tester, setup, notice(setup, SubtitleTimingNoticeKind.offCanFix));
        final card = find.byType(SubtitleTimingNoticeCard);
        expect(find.text('These subtitles are out of sync'), findsOneWidget);
        expect(find.text('Made for a 25 fps version and 72 s off'), findsOneWidget);
        expect(find.descendant(of: answer(0), matching: find.text('Correct while playing')), findsOneWidget);
        expect(find.descendant(of: answer(1), matching: find.text('Fix the file')), findsOneWidget);
        final walk = await walkDpad(tester);
        walk.expectStartsInside(answer(0));
        walk.expectAllReachable(within: card);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _pumpFor(tester, const Duration(seconds: 1));
        expect(card, findsNothing);
      });
    });

    testWidgets('played corrected, fixing all there is: the remote lands on the close, not on "Fix the file"', (
      tester,
    ) async {
      final setup = _film(rate: const SubtitleRatePair(25, 23.976), offset: -72.04);
      await _withServers(setup, () async {
        await show(tester, setup, notice(setup, SubtitleTimingNoticeKind.correctedCanFix));
        expect(find.descendant(of: answer(0), matching: find.text('Fix the file')), findsOneWidget);
        expect(tester.widget<LookButton>(answer(0)).autofocus, isFalse);
        final walk = await walkDpad(tester);
        final close = find.byKey(const ValueKey('subtitle-timing-notice-close'));
        walk.expectStartsInside(close);
        walk.expectAllReachable(within: find.byType(SubtitleTimingNoticeCard));
        focusNodeIn(close).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await _pumpFor(tester, const Duration(seconds: 1));
        expect(find.byType(SubtitleTimingNoticeCard), findsNothing);
        await _pumpFor(tester, const Duration(seconds: 5));
      });
    });

    testWidgets('who cannot: "Correct while playing" first; pressed, the file plays corrected', (tester) async {
      final setup = _film(rate: const SubtitleRatePair(25, 23.976), offset: -72.04);
      await _withServers(setup, () async {
        await show(tester, setup, notice(setup, SubtitleTimingNoticeKind.offCannotFix), canFix: false);
        expect(find.descendant(of: answer(0), matching: find.text('Correct while playing')), findsOneWidget);
        expect(answer(1), findsNothing);
        expect(find.text('Fix the file'), findsNothing);
        final walk = await walkDpad(tester);
        walk.expectStartsInside(answer(0));
        walk.expectAllReachable(within: find.byType(SubtitleTimingNoticeCard));
        focusNodeIn(answer(0)).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await _pumpFor(tester, const Duration(seconds: 2));
        expect(find.byType(SubtitleTimingNoticeCard), findsNothing);
        final container = ProviderScope.containerOf(tester.element(find.byType(SubtitleTimingNoticeLayer)));
        final file = setup.servers.fileRef(setup.film, setup.path);
        expect(container.read(subtitleFileCorrectedProvider(file.fixKey)), isTrue);
        final correction = container.read(subtitleTimingMemoryProvider).single.correction!;
        expect(correction.rate, const SubtitleRatePair(25, 23.976));
        expect(correction.offset, const Duration(milliseconds: -72050));
        await _pumpFor(tester, const Duration(seconds: 5));
      });
    });

    testWidgets('by mouse: a tap on the answer, nothing held', (tester) async {
      final setup = _film(rate: const SubtitleRatePair(25, 23.976), offset: -72.04);
      await _withServers(setup, () async {
        tester.view.physicalSize = tvSize;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          dpadApp(
            overrides: [
              ...await playerOverrides(setup.servers, setup.film, setup.path, admin: false, bazarrConnected: false),
              subtitleTimingWatchProvider.overrideWith(
                () => _Shown(notice(setup, SubtitleTimingNoticeKind.offCannotFix)),
              ),
            ],
            layout: const AdaptiveLayoutModel(
              viewSize: ViewSize.desktop,
              layoutMode: LayoutMode.dual,
              inputDevice: InputDevice.pointer,
              television: false,
              platform: TargetPlatform.windows,
              isDesktop: true,
              posterDefaults: PosterDefaults(size: 350, ratio: 0.55),
              controller: {},
              sideBarWidth: 0,
              topBarHeight: 0,
              statusBarHeight: 0,
            ),
            child: const SubtitleTimingNoticeLayer(),
          ),
        );
        await _pumpFor(tester, const Duration(milliseconds: 500));
        expect(tester.widget<LookButton>(answer(0)).autofocus, isFalse, reason: 'a mouse is not held');
        await tester.tap(answer(0));
        await _pumpFor(tester, const Duration(seconds: 2));
        expect(find.byType(SubtitleTimingNoticeCard), findsNothing);
        await _pumpFor(tester, const Duration(seconds: 5));
      });
    });
  });
}

/// The watch with [notice] up, as it is once the check found the file off.
class _Shown extends SubtitleTimingWatch {
  _Shown(this.notice);
  final SubtitleTimingNotice notice;

  @override
  SubtitleTimingNotice? build() => notice;
}
