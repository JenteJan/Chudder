// A page opening over another one, or closing again, is no reason to build the
// cards on the page beneath: only the card with the selection minds.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/widgets/shared/focus_ring.dart';

void main() {
  testWidgets('a lit card is let down while a page covers it, and the others are left alone', (tester) async {
    final lit = ValueNotifier(true);
    final unlit = ValueNotifier(false);
    addTearDown(lit.dispose);
    addTearDown(unlit.dispose);
    final navigator = GlobalKey<NavigatorState>();
    final built = <String>[];
    debugOnRebuildDirtyWidget = (element, _) {
      final widget = element.widget;
      if (widget is FocusScale) built.add(widget.highlight == lit ? 'lit' : 'unlit');
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        builder: (context, child) => AdaptiveLayout(data: _tv, child: child!),
        home: Row(
          children: [
            FocusScale(highlight: lit, child: const SizedBox(width: 50, height: 50)),
            FocusScale(highlight: unlit, child: const SizedBox(width: 50, height: 50)),
          ],
        ),
      ),
    );
    double scale(int index) =>
        tester.widgetList<AnimatedScale>(find.byType(AnimatedScale, skipOffstage: false)).elementAt(index).scale;
    expect(scale(0), greaterThan(1));
    expect(scale(1), 1);

    built.clear();
    navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => const SizedBox()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(scale(0), 1, reason: 'down for the flight to measure');
    await tester.pumpAndSettle();
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(scale(0), greaterThan(1), reason: 'lit again once the page has gone');
    expect(built, isNot(contains('unlit')));

    unlit.value = true;
    await tester.pumpAndSettle();
    expect(scale(1), greaterThan(1));
    debugOnRebuildDirtyWidget = null;
  });
}

const _tv = AdaptiveLayoutModel(
  viewSize: ViewSize.television,
  layoutMode: LayoutMode.dual,
  inputDevice: InputDevice.dPad,
  platform: TargetPlatform.android,
  isDesktop: false,
  posterDefaults: PosterDefaults(size: 350, ratio: 0.55),
  controller: {},
  sideBarWidth: 0,
  topBarHeight: 0,
  statusBarHeight: 0,
);
