// What a step of a row being moved costs, with many labels on Home: only what
// is in view may be built again.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';

import 'harness/screen_app.dart';

/// Widgets built again per step, at most. With 20 labels on Home it was some
/// thousands on 2026-12-29, and 125 ms on a television, as the small Home
/// next to the list had every row and poster built again.
const _perStep = 900;

void main() {
  renderScreen('arrange: a step with many labels', sizes: [ScreenSize.tv], (r) async {
    await r.open('/dashboard');
    final labels = r.container.read(labelsProvider.notifier);
    for (var i = 0; i < 20; i++) {
      labels.setItems(labels.create('Label $i'), [for (var n = i % 4; n < 12; n++) 'movie-$n'], inside: true);
    }
    await r.settle(rounds: 12);
    await r.push(ArrangeRoute());
    await r.settle(rounds: 12);
    await r.tester.sendKeyEvent(LogicalKeyboardKey.select);
    await r.settle();
    final built = <String, int>{};
    debugOnRebuildDirtyWidget = (element, _) =>
        built.update('${element.widget.runtimeType}', (count) => count + 1, ifAbsent: () => 1);
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    final steps = <int>[];
    for (final key in [
      for (var i = 0; i < 4; i++) LogicalKeyboardKey.arrowDown,
      for (var i = 0; i < 4; i++) LogicalKeyboardKey.arrowUp,
    ]) {
      built.clear();
      await r.tester.sendKeyEvent(key);
      for (var i = 0; i < 30; i++) {
        await r.tester.pump(const Duration(milliseconds: 16));
      }
      steps.add(built.values.fold(0, (sum, count) => sum + count));
    }
    debugOnRebuildDirtyWidget = null;
    final top = built.entries.toList()..sort((a, b) => b.value - a.value);
    debugPrint('steps $steps, most ${top.take(25).map((e) => '${e.key} ${e.value}').join(', ')}');
    for (final step in steps) {
      expect(step, lessThan(_perStep));
    }
  });
}
