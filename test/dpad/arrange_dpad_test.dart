// Home and the side bar arranged with a remote: everything on the page within
// reach, a row picked up with OK, moved with the arrows, put down or let go
// of with Back; and the way there from Home and from the bar.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/arrange/arrange_screen.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_button.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';

import '../screens_render/harness/screen_app.dart';
import 'dpad_walk.dart';

const _tv = [ScreenSize.tv];

T? _around<T extends Widget>() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return null;
  return context.widget is T ? context.widget as T : context.findAncestorWidgetOfExactType<T>();
}

List<String> _shown(List<Placed> places) => [
  for (final place in places)
    if (place.shown) place.key,
];

/// The rows that can be moved: what there is to carry on with is in the banner.
List<String> _home(ScreenRender r) =>
    _shown(r.container.read(homeRowsProvider)).where((key) => key != HomeRowKeys.carryOn).toList();

Future<void> _hold(ScreenRender r) async {
  await r.tester.sendKeyDownEvent(LogicalKeyboardKey.select);
  await r.tester.pump(const Duration(milliseconds: 700));
  await r.tester.sendKeyUpEvent(LogicalKeyboardKey.select);
  await r.settle();
}

void main() {
  renderScreen('arrange by remote: everything within reach', sizes: _tv, (r) async {
    await r.open('/dashboard');
    r.container.read(labelsProvider.notifier).create('Kids');
    await r.push(ArrangeRoute());
    await r.settle();
    expect(_around<LookActionRow>(), isNotNull, reason: 'starts on the first row');
    expect((await walkDpad(r.tester)).unreached(find.byType(ArrangeScreen)), isEmpty);
  });

  renderScreen('arrange by remote: the side bar within reach', sizes: _tv, (r) async {
    await r.open('/dashboard');
    r.container.read(labelsProvider.notifier).create('Kids');
    await r.push(ArrangeRoute(bar: true));
    await r.settle();
    expect((await walkDpad(r.tester)).unreached(find.byType(ArrangeScreen)), isEmpty);
  });

  renderScreen('arrange by remote: a library page within reach, a row moved on it', sizes: _tv, (r) async {
    await r.open('/dashboard');
    r.container.read(labelsProvider.notifier).create('Kids');
    await r.push(ArrangeRoute(library: 'lib-movies'));
    await r.settle();
    final films = r.container.read(arrangedLibrariesProvider).firstWhere((view) => view.id == 'lib-movies').libraryKey;
    List<String> rows() => _shown(r.container.read(libraryRowsProvider(films)));
    final before = rows();
    expect(_around<LookActionRow>(), isNotNull, reason: 'starts on the first row');
    await press(r, LogicalKeyboardKey.select);
    await press(r, LogicalKeyboardKey.arrowDown);
    await press(r, LogicalKeyboardKey.select);
    await r.settle();
    expect(rows().take(2), [before[1], before[0]]);
    expect((await walkDpad(r.tester)).unreached(find.byType(ArrangeScreen)), isEmpty);
  });

  renderScreen('arrange by remote: pick up, move, put down', sizes: _tv, (r) async {
    await r.open('/dashboard');
    await r.push(ArrangeRoute());
    await r.settle();
    final before = _home(r);
    final name = _around<LookActionRow>()!.title;
    await press(r, LogicalKeyboardKey.select);
    expect(find.textContaining('OK puts it down'), findsOneWidget);
    await press(r, LogicalKeyboardKey.arrowDown, 2);
    await r.capture('arrange_tv_moving');
    expect(_around<LookActionRow>()!.title, name, reason: 'the selection goes along');
    expect(_home(r), before, reason: 'kept only once it is put down');
    await press(r, LogicalKeyboardKey.select);
    await r.settle();
    expect(_home(r).indexOf(before.first), 2);
    expect(_around<LookActionRow>()!.title, name);

    // Back lets go of it, on the page still.
    final after = _home(r);
    await press(r, LogicalKeyboardKey.select);
    await press(r, LogicalKeyboardKey.arrowUp);
    await r.tester.binding.handlePopRoute();
    await r.settle();
    expect(_home(r), after);
    expect(find.byType(ArrangeScreen), findsOneWidget);
    await r.tester.binding.handlePopRoute();
    await r.settle();
    expect(find.byType(ArrangeScreen), findsNothing);
  });

  renderScreen('arrange by remote: held for the menu, off Home and back on', sizes: _tv, (r) async {
    await r.open('/dashboard');
    await r.push(ArrangeRoute());
    await r.settle();
    final first = _home(r).first;
    final name = _around<LookActionRow>()!.title;
    await _hold(r);
    await r.capture('arrange_tv_menu');
    expect(find.text('Remove from Home'), findsOneWidget);
    await press(r, LogicalKeyboardKey.arrowDown);
    await press(r, LogicalKeyboardKey.select);
    await r.settle();
    expect(_home(r), isNot(contains(first)));
    expect(_around<LookActionRow>()?.title, name, reason: 'the selection goes along');
    await press(r, LogicalKeyboardKey.select);
    await r.settle();
    expect(_home(r), contains(first));
  });

  renderScreen('arrange by remote: from Home in the side bar', sizes: _tv, (r) async {
    await r.open('/dashboard');
    final entry = find.byWidgetPredicate((widget) => widget is NavigationButton && widget.label == 'Home');
    focusNodeIn(entry).requestFocus();
    await r.settle(rounds: 2);
    await _hold(r);
    await r.capture('arrange_tv_home_menu');
    expect(find.text('Arrange Home'), findsWidgets);
    expect(find.text('Arrange sidebar'), findsOneWidget);
  });
}
