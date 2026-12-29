// A label's own page: its titles go by on top one at a time, by themselves
// and by hand, hold still while one is being chosen, and the grid under them
// stays where it is; and the whole label plays mixed.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/shared/media/components/page_dots.dart';
import 'package:chudder/screens/shared/media/detailed_banner.dart' show kDetailedBannerInterval;
import 'package:chudder/widgets/shared/subtle_icon_button.dart';

import 'harness/screen_app.dart';

int _at(ScreenRender r) => r.tester.widget<PageDots>(find.byType(PageDots)).current;

int _count(ScreenRender r) => r.tester.widget<PageDots>(find.byType(PageDots)).count;

Future<void> _open(ScreenRender r, List<String> titles) async {
  await r.open('/dashboard');
  final labels = r.container.read(labelsProvider.notifier);
  final id = labels.create('Halloween', icon: 'ghost');
  labels.setItems(id, titles, inside: true);
  await r.settle();
  await r.push(LabelRoute(labelId: id));
  await r.settle();
}

Future<void> _wait(ScreenRender r) async {
  await r.tester.pump(kDetailedBannerInterval + const Duration(seconds: 1));
  await r.settle(rounds: 3);
}

SubtleIconButton _shuffle(ScreenRender r) => r.tester.widget<SubtleIconButton>(
  find.byWidgetPredicate((widget) => widget is SubtleIconButton && widget.icon == IconsaxPlusLinear.shuffle),
);

void main() {
  renderScreen('label: titles go by', (r) async {
    await _open(r, ['movie-0', 'movie-1', 'movie-2', 'movie-3']);
    await r.capture('label_carousel');
    expect(find.text('For today'), findsNothing);
    expect(_shuffle(r).onTap, isNotNull);
    final under = r.tester.getTopLeft(find.byType(PageDots));
    final first = _at(r);
    await _wait(r);
    expect(_at(r), (first + 1) % _count(r), reason: 'by itself');
    expect(r.tester.getTopLeft(find.byType(PageDots)), under, reason: 'what is under it stays');
    await r.capture('label_carousel_next');

    if (r.size.isTv) {
      // On what is about the title shown it stays.
      await r.tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await r.settle(rounds: 3);
      final held = _at(r);
      await _wait(r);
      expect(_at(r), held, reason: 'about to play this one');
      // Under it the dots, turned with the arrows.
      await r.tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await r.settle(rounds: 3);
      await r.tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await r.settle(rounds: 3);
      expect(_at(r), (held + 1) % _count(r), reason: 'by the remote');
      await r.capture('label_carousel_dots');
    } else {
      final now = _at(r);
      await r.tester.fling(find.byType(PageDots), const Offset(-200, 0), 1000);
      await r.settle(rounds: 3);
      expect(_at(r), (now + 1) % _count(r), reason: 'by a swipe');
    }
  });

  renderScreen('label: one title does not move, and has nothing to mix', sizes: [ScreenSize.phone], (r) async {
    await _open(r, ['movie-0']);
    expect(find.byType(PageDots), findsNothing);
    expect(_shuffle(r).onTap, isNull);
    await _wait(r);
    expect(r.tester.takeException(), isNull);
  });
}
