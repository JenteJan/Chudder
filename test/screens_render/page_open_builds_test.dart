// What a page opening from a card on Home builds besides itself: not the side
// bar, whose lit entry stays the same, and of all the cards only the opened
// one is there for the poster's flight.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/routes/nested_details_screen.dart';
import 'package:chudder/screens/shared/media/components/poster_image.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_button.dart';
import 'package:chudder/widgets/navigation_scaffold/components/side_navigation_bar.dart';
import 'package:chudder/widgets/shared/focus_hero.dart';

import 'harness/screen_app.dart';

void main() {
  renderScreen('a page opens and closes without building the side bar', sizes: [ScreenSize.tv], (r) async {
    await r.open('/dashboard');
    Finder openCards() => find.descendant(
          of: find.byType(FocusHero, skipOffstage: false),
          matching: find.byWidgetPredicate((w) => w is HeroMode && w.enabled, skipOffstage: false),
          skipOffstage: false,
        );
    expect(find.byType(FocusHero, skipOffstage: false), findsWidgets);
    expect(openCards(), findsNothing);

    bool onCard() =>
        FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<PosterImage>() != null;
    for (var i = 0; i < 6 && !onCard(); i++) {
      await r.tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await r.settle();
    }
    expect(onCard(), isTrue);

    final built = <String>[];
    debugOnRebuildDirtyWidget = (element, _) {
      final widget = element.widget;
      if (widget is SideNavigationRailOverlay || widget is NavigationButton) built.add('${widget.runtimeType}');
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    await r.tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await r.tester.pump();
    await r.tester.pump(const Duration(milliseconds: 16));
    expect(openCards(), findsOneWidget);
    await r.settle();
    expect(find.byType(DetailsScreen), findsOneWidget);
    expect(built, isEmpty, reason: 'opening');

    Navigator.of(r.tester.element(find.byType(DetailsScreen))).pop();
    await r.settle();
    expect(find.byType(DetailsScreen), findsNothing);
    expect(onCard(), isTrue, reason: 'back on the card it was opened from');
    expect(built, isEmpty, reason: 'closing');
    debugOnRebuildDirtyWidget = null;
  });
}
