// What a row coming into view costs on a television: a step down Home may not
// build a whole row of posters in one frame.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';

import 'harness/screen_app.dart';

/// Widgets built in one frame, at most. A row in one go was 640 to 1180 on
/// 2026-12-30, and some 90 ms on a television.
const _perFrame = 450;

void main() {
  renderScreen('rows: a step down Home', sizes: [ScreenSize.tv], (r) async {
    await r.open('/dashboard');
    final labels = r.container.read(labelsProvider.notifier);
    for (var i = 0; i < 12; i++) {
      labels.setItems(labels.create('Label $i'), [for (var n = i % 4; n < 12; n++) 'movie-$n'], inside: true);
    }
    await r.settle(rounds: 40);
    var built = 0;
    debugOnRebuildDirtyWidget = (_, _) => built++;
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    final most = <int>[];
    for (var step = 0; step < 9; step++) {
      most.add(0);
      await r.tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      for (var i = 0; i < 45; i++) {
        built = 0;
        await r.tester.pump(const Duration(milliseconds: 16));
        if (built > most.last) most.last = built;
      }
      // Nothing is left waiting for its turn.
      final selected = FocusManager.instance.primaryFocus!.context!;
      expect(selected.findAncestorWidgetOfExactType<PosterWidget>(), isNotNull, reason: 'step $step is on a card');
    }
    debugOnRebuildDirtyWidget = null;
    debugPrint('most in a frame, per step: $most');
    for (final frame in most) {
      expect(frame, lessThan(_perFrame));
    }

    // Held down, each press before the row it goes to is whole.
    for (var i = 0; i < 9; i++) {
      await r.tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await r.tester.pump(const Duration(milliseconds: 16));
      expect(FocusManager.instance.primaryFocus!.context, isNotNull);
    }
    await r.settle();
    for (var i = 0; i < 6; i++) {
      await r.tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await r.tester.pump(const Duration(milliseconds: 16));
    }
    await r.settle(rounds: 12);
    final selected = FocusManager.instance.primaryFocus!.context!;
    expect(selected.findAncestorWidgetOfExactType<PosterWidget>(), isNotNull);
    final row = selected.findAncestorWidgetOfExactType<ListView>();
    expect(
      find.descendant(of: find.byWidget(row!), matching: find.byType(PosterWidget)).evaluate().length,
      greaterThan(6),
      reason: 'the whole row is there',
    );
  });
}
