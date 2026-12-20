// The Search tab on a television, worked with nothing but the remote: down
// off the field, OK to open the app's keyboard, the arrows and OK to type,
// done, and down to the result.
//
// The keyboard slid in under the side bar, which floats over every page and
// dialog: the bar covered the keys down its left edge and the line being
// typed into. And the first up or down on the field after it was built - on
// opening the tab, or after the keyboard closed - moved nothing: the shut
// type-ahead took it for its list.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/websocket/jellyfin_websocket.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket_provider.dart';
import 'package:chudder/screens/library_search/library_search_screen.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/keyboard/alpha_numeric_keyboard.dart';
import 'package:chudder/widgets/keyboard/slide_in_keyboard.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import '../screens_render/harness/screen_app.dart';

Rect get _focused => FocusManager.instance.primaryFocus!.rect;

Rect _field(ScreenRender r) => r.tester.getRect(find.byType(OutlinedTextField).first);

Finder _key(String label) => find.descendant(
  of: find.byType(AlphaNumericKeyboard),
  matching: label.isEmpty
      // Done: the keyboard's one main button.
      ? find.byWidgetPredicate((widget) => widget is LookButton && widget.role == LookRole.primary)
      : find.widgetWithText(LookButton, label),
);

/// Walks the selection to [label]'s key with the arrows, then presses OK.
Future<void> _type(ScreenRender r, String label) async {
  final target = r.tester.getRect(_key(label));
  for (var step = 0; step < 12 && !target.contains(_focused.center); step++) {
    final from = _focused.center;
    final dx = target.center.dx - from.dx;
    final dy = target.center.dy - from.dy;
    final vertical = dy.abs() > target.height / 2;
    await press(
      r,
      vertical
          ? (dy > 0 ? LogicalKeyboardKey.arrowDown : LogicalKeyboardKey.arrowUp)
          : (dx > 0 ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft),
    );
  }
  expect(target.contains(_focused.center), isTrue, reason: 'the arrows reach "$label"');
  await press(r, LogicalKeyboardKey.select);
}

/// No socket: this walk runs long enough for the socket to the pretend
/// server to fail, back off and leave a reconnect timer behind it.
class _NoSocket extends JellyfinWebSocketController {
  @override
  WebSocketConnectionState build() => WebSocketConnectionState.disconnected;
}

void main() {
  renderScreen('tv search by remote', sizes: const [ScreenSize.tv], (r) async {
    await r.open('/search', overrides: [jellyfinWebSocketControllerProvider.overrideWith(_NoSocket.new)]);
    final sideBar = AdaptiveLayout.of(r.tester.element(find.byType(LibrarySearchScreen))).sideBarWidth;
    expect(sideBar, greaterThan(0), reason: 'a television has the side bar');
    expect(_focused.overlaps(_field(r)), isTrue, reason: 'the Search tab starts on its field');

    // One press down leaves the field, and one up comes back.
    await press(r, LogicalKeyboardKey.arrowDown);
    expect(_focused.top, greaterThanOrEqualTo(_field(r).bottom), reason: 'the first press down leaves the field');
    await press(r, LogicalKeyboardKey.arrowUp);
    expect(_focused.overlaps(_field(r)), isTrue, reason: 'up comes back to the field');

    await press(r, LogicalKeyboardKey.select);
    expect(isKeyboardOpen.value, isTrue, reason: 'OK on the field opens the keyboard');

    // All of the keyboard is beside the bar, none of it under it: the keys
    // down its left edge and the line being typed into.
    final panel = r.tester.getRect(find.byType(AlphaNumericKeyboard));
    expect(panel.left, greaterThanOrEqualTo(sideBar), reason: 'the keys are clear of the side bar');
    expect(r.tester.getRect(_key('a')).left, greaterThanOrEqualTo(sideBar), reason: 'the first column too');
    final line = r.tester.getRect(find.descendant(of: find.byType(Card), matching: find.byType(TextField)).first);
    expect(line.left, greaterThanOrEqualTo(sideBar), reason: 'what is typed shows beside the bar');
    expect(panel.right, lessThanOrEqualTo(_field(r).left), reason: 'and the page beside it is not covered');
    expect(_focused.left, greaterThanOrEqualTo(sideBar), reason: 'the selection starts on a key that can be seen');

    for (final letter in 'paper'.split('')) {
      await _type(r, letter);
    }
    await r.settle(rounds: 16);
    expect(find.text('Northbound'), findsNothing, reason: 'the grid follows the typing');

    await _type(r, '');
    await r.settle(rounds: 12);
    expect(isKeyboardOpen.value, isFalse, reason: 'done closes the keyboard');
    expect(_focused.overlaps(_field(r)), isTrue, reason: 'and hands the selection back to the field');

    // Down, press by press, to the film that was searched for: the first
    // press leaves the field again.
    await press(r, LogicalKeyboardKey.arrowDown);
    expect(
      _focused.top,
      greaterThanOrEqualTo(_field(r).bottom),
      reason: 'the first press down after done leaves the field',
    );
    final film = find.text('Paper Satellites');
    expect(film, findsOneWidget, reason: 'the film is the one result');
    // Its poster: the title is under the picture, which is what takes the
    // selection.
    bool onFilm() {
      final title = r.tester.getRect(film);
      return _focused.left <= title.center.dx &&
          title.center.dx <= _focused.right &&
          _focused.top < title.top &&
          title.top - _focused.bottom < 40;
    }

    for (var i = 0; i < 4 && !onFilm(); i++) {
      await press(r, LogicalKeyboardKey.arrowDown);
    }
    expect(onFilm(), isTrue, reason: 'down reaches it');
  });
}
