// A dialog dims the page beside the side rail, not the rail: opening one
// darkened the whole window, the rail with it.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/widgets/shared/rail_clear_scrim.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

void main() {
  Future<void> pump(WidgetTester tester, {required bool rail}) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                if (rail) const RailWidthReporter(width: 72, child: SizedBox(width: 72, child: Text('Rail'))),
                Expanded(
                  child: Builder(
                    builder: (context) => TextButton(
                      onPressed: () => showTvDialog<void>(
                        context: context,
                        builder: (context) => const Dialog(child: SizedBox(width: 300, height: 200, child: Text('Hi'))),
                      ),
                      child: const Text('Open'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Rect dim(WidgetTester tester) =>
      tester.getRect(find.byWidgetPredicate((w) => w is ColoredBox && w.color == RailClearScrim.color));

  testWidgets('the dim starts beside the rail, and the dialog centres in that room', (tester) async {
    await pump(tester, rail: true);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(dim(tester).left, 72, reason: 'the rail is dimmed with the page');
    expect(dim(tester).right, 1600);
    final dialog = tester.getRect(find.byType(Dialog));
    expect(dialog.center.dx, closeTo(72 + (1600 - 72) / 2, 1));
    // Beside the dialog closes it, as a barrier would.
    await tester.tapAt(const Offset(200, 450));
    await tester.pumpAndSettle();
    expect(find.text('Hi'), findsNothing);
  });

  testWidgets('with no rail the whole window dims', (tester) async {
    await pump(tester, rail: false);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(dim(tester), const Rect.fromLTWH(0, 0, 1600, 900));
  });
}
