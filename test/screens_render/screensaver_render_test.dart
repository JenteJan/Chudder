// The screensaver: library artwork over the whole app after a while with
// nothing pressed, gone again at the first press - which does nothing else.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/widgets/screensaver/poster_maze.dart';
import 'package:chudder/widgets/screensaver/screensaver.dart';

import 'harness/screen_app.dart';

void main() {
  // On a television it comes by itself, after five minutes.
  renderScreen('screensaver', sizes: const [ScreenSize.tv], (r) async {
    await r.open('/dashboard');
    await r.tester.pump(const Duration(minutes: 4));
    expect(find.byKey(screensaverKey), findsNothing, reason: 'not before its time');
    final before = FocusManager.instance.primaryFocus;

    await r.tester.pump(const Duration(minutes: 1, seconds: 1));
    await r.settle(rounds: 24);
    expect(find.byKey(screensaverKey), findsOneWidget, reason: 'five minutes without a press');
    await r.capture('screensaver');

    // A few pictures on: still up, still drawing.
    await r.tester.pump(const Duration(seconds: 12));
    await r.settle(rounds: 12);
    await r.capture('screensaver_later');

    final url = r.router.currentUrl;
    await press(r, LogicalKeyboardKey.select);
    expect(find.byKey(screensaverKey), findsNothing, reason: 'OK wakes it');
    expect(r.router.currentUrl, url, reason: 'the press that woke it opened nothing');
    expect(FocusManager.instance.primaryFocus, before, reason: 'the selection is where it was');

    // Pressing keeps it away; the wait starts again from the last press.
    await r.tester.pump(const Duration(minutes: 3));
    await press(r, LogicalKeyboardKey.arrowDown);
    await r.tester.pump(const Duration(minutes: 3));
    expect(find.byKey(screensaverKey), findsNothing, reason: 'a press three minutes in restarts the wait');
    await r.tester.pump(const Duration(minutes: 2, seconds: 1));
    await r.settle(rounds: 4);
    expect(find.byKey(screensaverKey), findsOneWidget);
    await press(r, LogicalKeyboardKey.escape);
    expect(find.byKey(screensaverKey), findsNothing, reason: 'back wakes it too');
    expect(r.router.currentUrl, url, reason: 'and does not go back');
    // The server connection's retry, started while the clock ran on.
    await r.tester.pump(const Duration(seconds: 30));
  });

  // Elsewhere only when asked for; a click wakes it.
  renderScreen('screensaver_desktop', sizes: const [ScreenSize.desktop], (r) async {
    await r.open('/dashboard');
    await r.tester.pump(const Duration(minutes: 10));
    expect(find.byKey(screensaverKey), findsNothing, reason: 'off by default away from a television');
  });

  // The poster maze: walked through over the app, and gone at the first
  // press, which reaches nothing under it.
  renderScreen('screensaver_maze', sizes: const [ScreenSize.tv], (r) async {
    await r.open('/dashboard', settings: (s) => s.copyWith(screensaverStyle: ScreensaverStyle.posterMaze));
    final before = FocusManager.instance.primaryFocus;
    await r.tester.pump(const Duration(minutes: 5, seconds: 1));
    await r.settle(rounds: 24);
    expect(find.byKey(screensaverKey), findsOneWidget);
    expect(find.byType(PosterMaze), findsOneWidget, reason: 'the maze, not the drifting artwork');
    await r.capture('screensaver_maze');
    await r.tester.pump(const Duration(seconds: 3));
    await r.settle(rounds: 4);
    await r.capture('screensaver_maze_later');

    final url = r.router.currentUrl;
    await press(r, LogicalKeyboardKey.select);
    expect(find.byKey(screensaverKey), findsNothing, reason: 'OK wakes it');
    expect(find.byType(PosterMaze), findsNothing);
    expect(r.router.currentUrl, url, reason: 'the press that woke it opened nothing');
    expect(FocusManager.instance.primaryFocus, before, reason: 'the selection is where it was');

    await r.tester.pump(const Duration(minutes: 5, seconds: 1));
    await r.settle(rounds: 4);
    expect(find.byType(PosterMaze), findsOneWidget);
    await press(r, LogicalKeyboardKey.arrowDown);
    expect(find.byType(PosterMaze), findsNothing, reason: 'any key wakes it');
    expect(FocusManager.instance.primaryFocus, before, reason: 'and the arrow moved nothing under it');
    // The server connection's retry, started while the clock ran on.
    await r.tester.pump(const Duration(seconds: 30));
  });

  // The setting for it, reached by remote from the wait above it.
  renderScreen('screensaver_maze_setting', sizes: const [ScreenSize.tv], (r) async {
    await r.open('/settings/client?category=visual');
    expect(await r.scrollTo(find.text('Screensaver look')), isTrue);
    Focus.of(r.tester.element(find.text('Screensaver'))).requestFocus();
    await r.settle(rounds: 2);
    await press(r, LogicalKeyboardKey.arrowDown);
    final focused = FocusManager.instance.primaryFocus?.context;
    expect(focused, isNotNull);
    expect(
      find.descendant(of: find.byWidget(focused!.widget), matching: find.text('Screensaver look')),
      findsOneWidget,
      reason: 'down from the wait lands on the look',
    );
    await r.capture('screensaver_maze_setting');
  });

  renderScreen('screensaver_desktop_on', sizes: const [ScreenSize.desktop], (r) async {
    await r.open('/dashboard', settings: (s) => s.copyWith(screensaver: ScreensaverDelay.two));
    await r.tester.pump(const Duration(minutes: 2, seconds: 1));
    await r.settle(rounds: 12);
    expect(find.byKey(screensaverKey), findsOneWidget);
    final url = r.router.currentUrl;
    await r.tester.tapAt(const Offset(800, 450));
    await r.settle(rounds: 4);
    expect(find.byKey(screensaverKey), findsNothing, reason: 'a click wakes it');
    expect(r.router.currentUrl, url, reason: 'and clicks nothing under it');
    // The server connection's retry, started while the clock ran on.
    await r.tester.pump(const Duration(seconds: 30));
  });
}
