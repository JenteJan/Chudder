// A dialog over a page leaves the side bar in sight and undimmed: the bar
// faded out for every dialog, menu and sheet, and the app's way around went
// with it for as long as one was open.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/widgets/shared/rail_clear_scrim.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

import 'harness/screen_app.dart';

void main() {
  renderScreen('rail_under_dialog', sizes: [ScreenSize.desktop], (r) async {
    await r.open('/dashboard');
    final rail = find.byKey(const Key('navigation_rail'));
    expect(rail, findsOneWidget);
    final railRect = r.tester.getRect(rail);

    final page = r.tester.element(find.byType(Scaffold).first);
    showTvDialog<void>(
      context: page,
      builder: (context) => const Dialog(child: SizedBox(width: 300, height: 160, child: Text('A dialog'))),
    );
    await r.settle();
    expect(find.text('A dialog'), findsOneWidget);
    await r.capture('rail_under_dialog');

    final fades = find.ancestor(of: rail, matching: find.byType(AnimatedOpacity));
    for (final fade in r.tester.widgetList<AnimatedOpacity>(fades)) {
      expect(fade.opacity, 1, reason: 'the bar was taken away under the dialog');
    }
    final dim = r.tester.getRect(
      find.byWidgetPredicate((w) => w is ColoredBox && w.color == RailClearScrim.color),
    );
    expect(dim.left, closeTo(railRect.right, 1), reason: 'the dim covers the bar: $dim, bar $railRect');
  });
}
