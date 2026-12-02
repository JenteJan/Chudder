// The screensaver: library artwork over the whole app after a while with
// nothing pressed, gone again at the first press - which does nothing else.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/client_settings_model.dart';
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
