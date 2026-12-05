// Arrow keys on a library page at a desk: up from the chips goes into the
// search field and down comes back out of it, and each chip the keys reach
// wears the look's focus mark. The field used to keep the arrows for its
// caret, and keys that got into it never reached the chips again.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library_search/widgets/library_filter_chips.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import '../screens_render/harness/screen_app.dart';

Element? get _focused => FocusManager.instance.primaryFocus?.context as Element?;

bool _focusedWithin(Type type) {
  var within = false;
  _focused?.visitAncestorElements((element) {
    within = element.widget.runtimeType == type;
    return !within;
  });
  return within;
}

/// Whether the focused control paints the look's mark round it.
bool _focusedMarked() {
  var marked = false;
  _focused?.visitAncestorElements((element) {
    final widget = element.widget;
    // The ring or glow, or spotlight's lit control lifted on its shadow.
    if (widget is CustomPaint && widget.foregroundPainter is LookFocusMarkPainter) marked = true;
    if (widget is DecoratedBox && ((widget.decoration as BoxDecoration).boxShadow?.isNotEmpty ?? false)) marked = true;
    return !marked && widget is! LookButton;
  });
  return marked;
}

void main() {
  renderScreen('library search field arrows', sizes: const [ScreenSize.desktop], (r) async {
    await r.open('/dashboard');
    await r.push(LibrarySearchRoute(parentId: const ['lib-movies'], sortingOptions: SortingOptions.sortName));
    // Onto the chips: the back button first, then the row under it.
    await press(r, LogicalKeyboardKey.arrowDown, 2);
    expect(_focusedWithin(LibraryFilterChips), isTrue, reason: 'down reaches the chips');

    for (var i = 0; i < 4; i++) {
      expect(_focusedWithin(LibraryFilterChips), isTrue);
      expect(_focusedMarked(), isTrue, reason: 'chip $i shows that it has the keys');
      await press(r, LogicalKeyboardKey.arrowRight);
    }

    await press(r, LogicalKeyboardKey.arrowUp);
    expect(_focusedWithin(OutlinedTextField), isTrue, reason: 'up from the chips is the search field');
    await press(r, LogicalKeyboardKey.arrowDown);
    expect(_focusedWithin(LibraryFilterChips), isTrue, reason: 'down leaves the search field again');
  });
}
