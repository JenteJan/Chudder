// A season on its show's page: picking it swaps the episodes in place, and
// its menu has nothing that pushes the same page again.
//
// The season card's menu offered "Open parent" and "Show details", which both
// opened the show page the card sits on as a second copy on top of itself:
// it read as the page being replaced, and Back went to the copy under it
// rather than to where the show was opened from.

import 'package:flutter/gestures.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/shared/media/season_row.dart';

import 'harness/screen_app.dart';

void main() {
  renderScreen('season_menu_stack', sizes: [ScreenSize.desktop], (r) async {
    final tester = r.tester;
    await r.open('/dashboard');
    await r.push(DetailsRoute(id: 'show-0'));
    final depth = r.router.topMostRouter().stack.length;
    String top() => r.router.topRoute.name;
    expect(top(), DetailsRoute.name);

    // Scrolled to by the type: the seasons are built only as the page
    // nears them, and a `.first` of nothing yet throws.
    await r.scrollTo(find.byType(SeasonPoster));
    final season = find.byType(SeasonPoster).first;
    await tester.tap(season, buttons: kSecondaryButton);
    await r.settle();
    expect(
      find.text('Season Info'),
      findsOneWidget,
      reason: 'the season\'s menu is open',
    );
    expect(
      find.text('Open parent'),
      findsNothing,
      reason: 'its parent is this page',
    );
    expect(
      find.text('Show details'),
      findsNothing,
      reason: 'its details are this page',
    );
    await tester.tapAt(const Offset(5, 5));
    await r.settle();

    await tester.tap(find.byType(SeasonPoster).last);
    await r.settle();
    expect(
      r.router.topMostRouter().stack.length,
      depth,
      reason: 'a season is picked in place',
    );

    await tester.binding.handlePopRoute();
    await r.settle();
    expect(
      top(),
      DashboardRoute.name,
      reason: 'Back goes to where the show was opened from',
    );
  });
}
