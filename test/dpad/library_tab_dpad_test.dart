// A remote on the Library tab's own page: down from the library cards is the
// row of buttons under them - "Search Movies...", "Show full library", "My
// labels", "Arrange this page", then "Scan library" and "Local files" - walked along in that order and back, up
// again is the cards, and nothing on the page is out of reach.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/library/library_screen.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import '../screens_render/harness/screen_app.dart';
import 'dpad_walk.dart';

const _row = ['Search Movies...', 'Show full library', 'My labels', 'Arrange this page', 'Scan library', 'Local files'];

/// The buttons under the library cards.
Finder get _buttonRow => find.ancestor(of: find.text('Search Movies...'), matching: find.byType(ListView)).first;

BuildContext? get _focused => FocusManager.instance.primaryFocus?.context;

/// What the focused button of the row says, if a button of the row is focused.
String? _focusedButton() {
  final button = _focused?.findAncestorWidgetOfExactType<LookButton>();
  if (button == null) return null;
  for (final label in _row) {
    if (find.descendant(of: find.byWidget(button), matching: find.text(label)).evaluate().isNotEmpty) return label;
  }
  return null;
}

bool _onCard() =>
    _focused != null &&
    find.descendant(of: find.byType(LibraryRow), matching: find.byWidget(_focused!.widget)).evaluate().isNotEmpty;

void main() {
  renderScreen('library tab dpad', sizes: const [ScreenSize.tv], (r) async {
    await r.open('/libraries');
    final card = find.descendant(of: find.byType(LibraryRow), matching: find.byKey(const Key('lib-movies')));
    focusNodeIn(card).requestFocus();
    await r.settle(rounds: 2);

    await press(r, LogicalKeyboardKey.arrowDown);
    expect(_focusedButton(), isNotNull, reason: 'down from the cards is the row of buttons');
    for (var i = 0; i < 4 && _focusedButton() != _row.first; i++) {
      await press(r, LogicalKeyboardKey.arrowLeft);
    }

    final along = [_focusedButton()];
    for (var i = 1; i < _row.length; i++) {
      await press(r, LogicalKeyboardKey.arrowRight);
      along.add(_focusedButton());
    }
    expect(along, _row, reason: 'search, the whole library, then the rest');
    for (var i = 1; i < _row.length; i++) {
      await press(r, LogicalKeyboardKey.arrowLeft);
    }
    expect(_focusedButton(), _row.first, reason: 'and back along it');

    await press(r, LogicalKeyboardKey.arrowUp);
    expect(_onCard(), isTrue, reason: 'up from the row is the cards');

    // Everything on the page within reach. The walk can end far down the
    // page, so the top is brought back before looking at what it reached.
    // Outwards from the cards, so not into every row further down: the page
    // holds a library's whole set of them.
    final walk = await walkDpad(r.tester, maxStops: 60);
    expect(find.byType(LibraryScreen), findsOneWidget, reason: 'the walk stays on the page');
    final page = find.descendant(of: find.byType(LibraryScreen), matching: find.byType(Scrollable)).first;
    r.tester.state<ScrollableState>(page).position.jumpTo(0);
    await r.settle(rounds: 2);
    walk.expectAllReachable(within: find.byType(LibraryRow));
    walk.expectAllReachable(within: _buttonRow);
  });
}
