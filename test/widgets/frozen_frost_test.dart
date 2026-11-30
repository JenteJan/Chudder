// A frosted dialog blurs the page behind it once and keeps that, instead of
// a live backdrop blur redone with every frame it changes; a frosted panel
// on the page itself keeps its live blur.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/frozen_frost.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

void main() {
  testWidgets('a glass dialog freezes its frost once the page is captured; a panel on the page stays live', (
    tester,
  ) async {
    final theme = FladderTheme.theme(
      FladderTheme.defaultScheme(Brightness.dark),
      DynamicSchemeVariant.tonalSpot,
      look: ButtonLook.glass,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        builder: (context, child) => FrozenFrost.scope(child: child!),
        home: const Scaffold(
          body: Stack(
            children: [
              ColoredBox(color: Colors.orange, child: SizedBox.expand()),
              Align(
                alignment: Alignment.bottomCenter,
                child: LookPanel(key: Key('page panel'), child: SizedBox(width: 200, height: 60)),
              ),
            ],
          ),
        ),
      ),
    );
    final page = find.byKey(const Key('page panel'));
    expect(find.descendant(of: page, matching: find.byType(BackdropFilter)), findsOneWidget);

    showDialog<void>(
      context: tester.element(page),
      builder: (_) => const Center(
        child: LookPanel(key: Key('dialog panel'), child: SizedBox(width: 240, height: 160)),
      ),
    );
    await tester.pump();
    final dialog = find.byKey(const Key('dialog panel'));
    expect(
      find.descendant(of: dialog, matching: find.byType(BackdropFilter)),
      findsOneWidget,
      reason: 'live until the capture is ready',
    );

    // The capture and its blur are real image work, off the fake clock.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    expect(find.descendant(of: dialog, matching: find.byType(BackdropFilter)), findsNothing, reason: 'frozen');
    expect(find.descendant(of: page, matching: find.byType(BackdropFilter)), findsOneWidget, reason: 'still live');
  });
}
