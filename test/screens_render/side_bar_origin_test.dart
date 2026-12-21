// A film opened from Movies, a show from Shows: the side bar keeps the
// library it came from lit, beside the Library tab it is on. It lit
// Dashboard - the tab the library had been opened on, before libraries had a
// tab of their own - once the film's page was on top. And the
// entry that had held the selection kept its focus mark after the selection
// had gone, which in keyboard mode read as a second focus.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/routes/library_pages.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_button.dart';
import 'package:chudder/widgets/navigation_scaffold/components/side_navigation_bar.dart';

import 'harness/screen_app.dart';

void main() {
  renderScreen('side_bar_origin', sizes: [ScreenSize.deskKeys, ScreenSize.desktop, ScreenSize.tv], (r) async {
    await r.open('/dashboard');
    final rail = find.byKey(const Key('navigation_rail'));
    final lit = find.descendant(
      of: rail,
      matching: find.byWidgetPredicate((widget) => widget is NavigationButton && widget.selected),
    );
    List<String> litLabels() => [
      for (final element in lit.evaluate()) (element.widget as NavigationButton).label ?? '',
    ];

    for (final (library, item, name) in [('lib-movies', 'movie-0', 'Movies'), ('lib-shows', 'show-0', 'Shows')]) {
      // As the bar's entry opens it: on the Library tab.
      showLibraryPage(r.router, LibrarySearchRoute(parentId: [library], sortingOptions: SortingOptions.sortName));
      await r.settle();
      expect(litLabels(), unorderedEquals(['Libraries', name]), reason: 'the library page lights its own entry');

      // The way a remote or the arrow keys go there: the library's entry
      // holds the selection, then the page does.
      if (r.size.input != ScreenSize.desktop.input) {
        for (var i = 0; i < 8 && !(chromeNavBarNode?.hasPrimaryFocus ?? false); i++) {
          await press(r, LogicalKeyboardKey.arrowLeft);
        }
        expect(chromeNavBarNode?.hasPrimaryFocus, isTrue, reason: 'Left did not reach the lit entry');
      }

      await r.push(DetailsRoute(id: item));
      expect(
        litLabels(),
        unorderedEquals(['Libraries', name]),
        reason: 'a page opened from $name lit ${litLabels()} instead',
      );

      // No entry of the bar wears a focus mark the selection is not on.
      final primary = FocusManager.instance.primaryFocus?.context;
      final marked = find.descendant(
        of: rail,
        matching: find.byWidgetPredicate((widget) => widget is LookFocusMark && widget.visible),
      );
      for (final mark in marked.evaluate()) {
        final holds =
            primary != null &&
            find
                .descendant(of: find.byWidget(mark.widget), matching: find.byWidget(primary.widget))
                .evaluate()
                .isNotEmpty;
        expect(holds, isTrue, reason: 'an entry of the bar keeps a focus mark without the selection');
      }

      await r.tester.binding.handlePopRoute();
      await r.settle();
      await r.tester.binding.handlePopRoute();
      await r.settle();
    }
  });
}
