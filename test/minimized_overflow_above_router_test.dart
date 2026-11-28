// The floating window and the mini bar over a details page live in an overlay
// above the router - no Navigator above them. Their ⋯ was a popup menu, which
// needs one, and did nothing there.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/widgets/navigation_scaffold/components/shared/player_bar_shared.dart';
import 'package:chudder/widgets/shared/item_actions.dart';

void main() {
  testWidgets('the ⋯ opens and its entries run without a Navigator above it', (tester) async {
    var muted = false;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: Text('page')),
        // As main.dart does it: an Overlay of its own beside the navigator.
        builder: (context, child) => Stack(
          children: [
            child!,
            Overlay(
              initialEntries: [
                OverlayEntry(
                  builder: (context) => Material(
                    type: MaterialType.transparency,
                    child: Center(
                      child: MinimizedOverflowButton(
                        entries: [
                          ItemActionButton(
                            label: const Text('Mute'),
                            icon: const Icon(Icons.volume_off),
                            action: () => muted = true,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    final button = find.byType(MinimizedOverflowButton);
    expect(Navigator.maybeOf(tester.element(button)), isNull, reason: 'the setup has to match the app');

    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Mute'), findsOneWidget);

    await tester.tap(find.text('Mute'));
    await tester.pumpAndSettle();
    expect(muted, isTrue);
    expect(find.text('Mute'), findsNothing, reason: 'the menu closes on a pick');
  });
}
