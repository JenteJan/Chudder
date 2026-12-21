// A library's search field, chips and actions over the posters scrolled under
// them. Nothing blurs those, so with blur effects off (a television's default)
// each control's own pane has to keep its words readable.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library_search/library_search_screen.dart';
import 'package:chudder/screens/library_search/widgets/library_filter_chips.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/navigation_scaffold/components/playback_chrome_actions.dart';

import 'harness/screen_app.dart';

void main() {
  for (final blur in [false, true]) {
    renderScreen('library_bar_over_posters_${blur ? 'blur' : 'no_blur'}', sizes: const [ScreenSize.tvSmall], (r) async {
      await r.open('/dashboard', settings: (settings) => settings.copyWith(enableBlurEffects: blur));
      await r.push(LibrarySearchRoute(parentId: const ['lib-movies']));
      await press(r, LogicalKeyboardKey.arrowDown, 2);
      await r.settle();
      await r.capture('library_bar_over_posters_${blur ? 'blur' : 'no_blur'}');

      final chips = r.tester.element(find.byType(LibraryFilterChips));
      final page = r.tester.element(find.byType(LibrarySearchScreen));
      final look = ButtonLookData.of(chips);
      if (blur) {
        expect(look.secondaryFill, ButtonLookData.of(page).secondaryFill, reason: 'the look as it is');
        return;
      }
      for (final fill in [look.secondaryFill, look.selectedFill, chromeOverArtFill(chips)]) {
        expect(fill.a, greaterThan(0.85), reason: 'solid enough to read over a poster');
      }
      // On the page's own colour a pane looks as it did.
      final surface = Theme.of(page).colorScheme.surface;
      Color shown(Color fill) => Color.alphaBlend(fill, surface);
      final was = shown(ButtonLookData.of(page).secondaryFill), now = shown(look.secondaryFill);
      for (final channel in [(was.r, now.r), (was.g, now.g), (was.b, now.b)]) {
        expect(channel.$1, closeTo(channel.$2, 0.02));
      }
    });
  }
}
