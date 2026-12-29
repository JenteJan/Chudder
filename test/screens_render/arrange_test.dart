// Home and the bar arranged by whoever uses them: the rows of Home moved and
// taken off, from the page for it and from the rows themselves; the bar of
// each kind of device on its own, with libraries and labels in it.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/settings/home_settings_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/routes/library_pages.dart';
import 'package:chudder/screens/arrange/arrange_screen.dart';
import 'package:chudder/screens/arrange/bar_editor.dart';
import 'package:chudder/screens/arrange/home_row_menu.dart';
import 'package:chudder/screens/labels/label_row.dart';
import 'package:chudder/screens/labels/label_screen.dart';
import 'package:chudder/screens/shared/media/poster_row.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_button.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';

import 'harness/screen_app.dart';

LabelsNotifier _labels(ScreenRender r) => r.container.read(labelsProvider.notifier);

Arrangement _arrangement(ScreenRender r) => r.container.read(arrangementProvider);

bool _phone(ScreenRender r) => r.size == ScreenSize.phone;

BarKind _kind(ScreenRender r) => _phone(r)
    ? BarKind.phone
    : r.size.isTv
    ? BarKind.television
    : BarKind.desktop;

List<String> _shown(List<Placed> places) => [
  for (final place in places)
    if (place.shown) place.key,
];

List<String> _home(ScreenRender r) => _shown(r.container.read(homeRowsProvider));

/// Those that can be moved: what there is to carry on with is in the banner.
List<String> _loose(ScreenRender r) => _home(r).where((key) => key != HomeRowKeys.carryOn).toList();

List<String> _bar(ScreenRender r) => _shown(r.container.read(barArrangementProvider(_kind(r))));

Finder _entry(String label) => find.byWidgetPredicate((widget) => widget is NavigationButton && widget.label == label);

String _filled(ScreenRender r, String name) {
  final id = _labels(r).create(name, icon: 'ghost');
  _labels(r).setItems(id, ['movie-0', 'movie-1', 'movie-2'], inside: true);
  return id;
}

Future<void> _tap(ScreenRender r, Finder what, {int buttons = kPrimaryButton}) async {
  await r.tester.ensureVisible(what.first);
  await r.settle(rounds: 3);
  await r.tester.tap(what.first, buttons: buttons, warnIfMissed: false);
  await r.settle();
}

/// Where it is on the page now, for what stands under the page's own buttons
/// once it is scrolled to the very top.
Future<void> _tapSeen(ScreenRender r, Finder what) async {
  await r.tester.tap(what.last, warnIfMissed: false);
  await r.settle();
}

void main() {
  renderScreen('arrange: Home', (r) async {
    await r.open('/dashboard');
    final id = _filled(r, 'Halloween');
    _labels(r).create('Nothing in it');
    await r.settle();
    expect(await r.scrollTo(find.text('Arrange Home')), isTrue, reason: 'offered under the rows');
    await r.capture('arrange_home_foot');
    await _tap(r, find.text('Arrange Home'));
    expect(find.byType(ArrangeScreen), findsOneWidget);
    await r.capture('arrange_home');
    expect(find.text('Empty, so not shown'), findsWidgets);

    _arrangement(r).setHome(
      r.container.read(homeRowsProvider).beside('l:$id', HomeRowKeys.carryOn, after: false),
      television: r.size.isTv,
    );
    await r.settle();
    expect(_home(r).first, 'l:$id');
    await r.scroll(700);
    await r.capture('arrange_home_below');
  });

  renderScreen('arrange: the rows of Home follow', (r) async {
    await r.open('/dashboard');
    final id = _filled(r, 'Halloween');
    await r.settle();
    final television = r.size.isTv;
    await _arrangement(r).showOnHome(HomeRowKeys.genres, false, television: television);
    _arrangement(r).setHome(
      r.container.read(homeRowsProvider).beside('l:$id', HomeRowKeys.suggestions, after: true),
      television: television,
    );
    await r.settle();
    expect(find.text('Documentary', skipOffstage: false), findsNothing, reason: 'a genre');
    final rows = r.tester.widgetList<PosterRow>(find.byType(PosterRow, skipOffstage: false)).toList();
    expect(rows.first.label, isNot('Halloween'));
    expect(await r.scrollTo(find.byType(LabelRow)), isTrue);
    // Everything as it was.
    _arrangement(r).resetHome(television: television);
    await r.settle();
    expect(_home(r).first, HomeRowKeys.carryOn);
  });

  renderScreen('arrange: suggestions that never come hold up nothing', sizes: [ScreenSize.desktop], (r) async {
    r.cat.responseDelay = (name, _) =>
        name == 'moviesRecommendationsGet' || name == 'genresGet' ? throw StateError('no answer') : null;
    await r.open('/dashboard');
    await r.settle();
    _arrangement(r).setHome(
      r.container
          .read(homeRowsProvider)
          .beside(HomeRowKeys.genres, HomeRowKeys.carryOn, after: false)
          .beside(HomeRowKeys.suggestions, HomeRowKeys.genres, after: false),
      television: false,
    );
    await r.settle();
    expect(_home(r).take(2), [HomeRowKeys.suggestions, HomeRowKeys.genres]);
    expect(find.byType(PosterRow), findsWidgets);
  });

  renderScreen('arrange: a row on Home by its own menu', sizes: [ScreenSize.phone, ScreenSize.desktop], (r) async {
    await r.open('/dashboard');
    final id = _filled(r, 'Halloween');
    await r.settle();
    expect(await r.scrollTo(find.byType(LabelRow)), isTrue);
    final menu = find.descendant(of: find.byType(LabelRow), matching: find.byType(HomeRowMenu));
    // Not under the page's own buttons.
    await r.scroll(-150);
    await _tapSeen(r, menu);
    await r.capture('arrange_row_menu');
    // What is there to carry on with is in the banner: this row is the first.
    expect(find.text('Move up'), findsNothing);
    await _tapSeen(r, find.text('Move down'));
    final first = _home(r).indexWhere((key) => key.startsWith('v:'));
    expect(_home(r).indexOf('l:$id'), first + 1);
    await _tapSeen(r, menu);
    await _tapSeen(r, find.text('Move up'));
    expect(_home(r).indexOf('l:$id'), lessThan(_home(r).indexWhere((key) => key.startsWith('v:'))));
    final before = _home(r);
    await _tapSeen(r, menu);
    await _tapSeen(r, find.text('Remove from Home'));
    expect(find.byType(LabelRow), findsNothing);
    expect(r.container.read(labelsProvider).label(id)!.onHome, isFalse);
    await r.capture('arrange_row_gone');
    await _tap(r, find.text('Undo'));
    expect(_home(r), before, reason: 'back where it was');
  });

  renderScreen('arrange: the bar', (r) async {
    await r.open('/dashboard');
    final id = _filled(r, 'Halloween');
    await r.settle();
    await r.push(ArrangeRoute(bar: true));
    await r.settle();
    await r.capture('arrange_bar');
    final kind = _kind(r);
    expect(_bar(r), isNot(contains('l:$id')));
    await _tap(
      r,
      _phone(r) ? find.widgetWithText(LookChip, 'Halloween') : find.widgetWithText(LookActionRow, 'Halloween'),
    );
    expect(_bar(r), contains('l:$id'));
    for (final other in BarKind.values.where((other) => other != kind)) {
      expect(_shown(r.container.read(barArrangementProvider(other))), isNot(contains('l:$id')));
    }
    await r.settle();
    await r.capture('arrange_bar_label');
    if (_entry('Halloween').evaluate().isEmpty) return;
    await _tap(r, _entry('Halloween'));
    expect(find.byType(LabelScreen), findsOneWidget);
    expect(shownBarPage(r.tester.element(find.byType(LabelScreen)).router.root), 'l:$id');
    final lit = r.tester.widgetList<NavigationButton>(find.byType(NavigationButton)).where((entry) => entry.selected);
    expect(lit.map((entry) => entry.label), contains('Halloween'));
    await r.capture('arrange_bar_open');
  });

  renderScreen('arrange: a phone bar that is full', sizes: [ScreenSize.phone], (r) async {
    await r.open('/dashboard', seerr: true);
    for (final view in ['lib-movies', 'lib-shows']) {
      _arrangement(r).showInBar(BarKind.phone, 'v:$view', true);
    }
    final id = _filled(r, 'Halloween');
    await r.settle();
    expect(_bar(r), hasLength(kPhoneBarEntries));
    await r.push(ArrangeRoute(bar: true));
    await r.settle();
    await _tap(r, find.text('Halloween'));
    expect(find.text('The bar is full. What should Halloween replace?'), findsOneWidget);
    await r.capture('arrange_bar_full');
    await _tap(r, find.descendant(of: find.byType(BarEditor), matching: find.text('Favorites')));
    expect(_bar(r), hasLength(kPhoneBarEntries));
    expect(_bar(r), contains('l:$id'));
    expect(_bar(r), isNot(contains('favorites')));
  });

  renderScreen('arrange: held in the bar', sizes: [ScreenSize.phone], (r) async {
    await r.open('/dashboard');
    final id = _filled(r, 'Halloween');
    await r.settle();
    await r.tester.longPress(_entry('Favorites'));
    await r.settle();
    await r.capture('bar_editor');
    final before = _bar(r);
    Finder inBar(String name) => find.descendant(of: find.byType(ReorderableList), matching: find.text(name));
    await _tap(r, find.widgetWithText(LookChip, 'Halloween'));
    expect(_bar(r), [...before, 'l:$id']);
    await _tap(r, inBar('Favorites'));
    expect(_bar(r), isNot(contains('favorites')), reason: 'a tap takes it out');
    // The label dragged to the front.
    final step = r.tester.getCenter(inBar('Search')) - r.tester.getCenter(find.descendant(of: find.byType(BarEditor), matching: find.text('Home')));
    final drag = await r.tester.startGesture(r.tester.getCenter(inBar('Halloween')));
    await r.tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 12; i++) {
      await drag.moveBy(step * -0.3);
      await r.tester.pump(const Duration(milliseconds: 30));
    }
    await drag.up();
    await r.settle();
    expect(_bar(r).take(2), ['dashboard', 'l:$id']);
    await r.capture('bar_editor_changed');
    await _tap(r, find.text('Undo'));
    expect(_bar(r), before);
  });

  renderScreen('arrange: Home held in the bar', sizes: [ScreenSize.phone], (r) async {
    await r.open('/dashboard');
    await r.settle();
    await r.tester.longPress(_entry('Home').first);
    await r.settle();
    await r.capture('bar_editor_home');
    expect(find.byType(BarEditor), findsOneWidget);
    await _tap(r, find.widgetWithText(LookChip, 'Arrange Home'));
    expect(find.byType(BarEditor), findsNothing);
    expect(find.byType(ArrangeScreen), findsOneWidget);
  });

  renderScreen('arrange: dragging', sizes: [ScreenSize.phone, ScreenSize.desktop], (r) async {
    await r.open('/dashboard');
    await r.push(ArrangeRoute());
    await r.settle();
    final before = _loose(r);
    final handles = find.byType(ReorderableDragStartListener);
    final step = r.tester.getCenter(handles.at(1)) - r.tester.getCenter(handles.at(0));
    final drag = await r.tester.startGesture(r.tester.getCenter(handles.first));
    await r.tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 5; i++) {
      await drag.moveBy(step * 0.2);
      await r.tester.pump(const Duration(milliseconds: 30));
    }
    await r.capture('arrange_dragging');
    await drag.up();
    await r.settle();
    expect(find.text('In the banner on top, see Home banner below'), findsOneWidget);
    expect(_loose(r).first, before[1]);
    expect(_loose(r)[1], before[0]);
  });

  renderScreen('arrange: televisions apart', sizes: [ScreenSize.phone], (r) async {
    await r.open('/dashboard');
    final id = _filled(r, 'Halloween');
    await r.settle();
    _arrangement(r).setTelevisionApart(true);
    await _arrangement(r).showOnHome('l:$id', false, television: true);
    expect(_home(r), contains('l:$id'), reason: 'the phone keeps it');
    expect(_shown(r.container.read(homeArrangementProvider(true))), isNot(contains('l:$id')));
    _arrangement(r).setTelevisionApart(false);
    expect(_shown(r.container.read(homeArrangementProvider(true))), _home(r));
    _arrangement(r).setTelevisionApart(true);
    expect(_shown(r.container.read(homeArrangementProvider(true))), isNot(contains('l:$id')), reason: 'remembered');
    expect(r.container.read(homeSettingsProvider).televisionApart, isTrue);
  });
}
