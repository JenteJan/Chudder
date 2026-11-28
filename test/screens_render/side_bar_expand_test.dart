// Opening the side bar moves nothing that was already there: each entry's
// icon and the left edge of its ground stay put, and the ground stretches to
// the right to take the label.

import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_button.dart';

import 'harness/screen_app.dart';

void main() {
  renderScreen('side_bar_expand', sizes: [ScreenSize.desktop], (r) async {
    await r.open('/dashboard');
    final rail = find.byKey(const Key('navigation_rail'));
    final entries = find.descendant(of: rail, matching: find.byType(NavigationButton));

    // Each entry's icon (its first Icon) and its own left edge.
    // The profile at the bottom shows a picture, not an icon: not one of them.
    List<(Offset, double)> measure() => [
      for (final element in entries.evaluate())
        if (find.descendant(of: find.byWidget(element.widget), matching: find.byType(Icon)).evaluate().isNotEmpty)
          (
            r.tester.getCenter(find.descendant(of: find.byWidget(element.widget), matching: find.byType(Icon)).first),
            r.tester.getRect(find.byWidget(element.widget)).left,
          ),
    ];

    await r.capture('side_bar_folded');
    final folded = measure();
    expect(folded, isNotEmpty);

    r.container.read(clientSettingsProvider.notifier).toggleSideBar();
    await r.settle();
    await r.capture('side_bar_open');
    final open = measure();

    expect(open.length, folded.length);
    for (var i = 0; i < folded.length; i++) {
      expect(open[i].$1.dx, closeTo(folded[i].$1.dx, 0.5), reason: 'entry $i: its icon does not move sideways');
      expect(open[i].$2, closeTo(folded[i].$2, 0.5), reason: 'entry $i: its left edge stays');
    }
  });
}
