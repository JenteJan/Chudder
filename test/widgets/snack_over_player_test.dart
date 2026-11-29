// A glass snack frosts the page under it - but not over the player, where it
// sits above playing video and the blur ran again with every frame for as
// long as the snack stayed.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';

import '../dpad/dpad_walk.dart';

void main() {
  for (final playerOpen in [false, true]) {
    testWidgets('a glass snack ${playerOpen ? 'over the player: no blur' : 'over a page: frosted'}', (tester) async {
      final theme = FladderTheme.theme(
        FladderTheme.defaultScheme(Brightness.dark),
        DynamicSchemeVariant.tonalSpot,
        look: ButtonLook.glass,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [isVideoPlayerRouteOpenProvider.overrideWith((ref) => playerOpen)],
          child: AdaptiveLayout(
            data: dpadLayout(const Size(800, 600)),
            child: MaterialApp(theme: theme, home: const Scaffold(body: SizedBox.expand())),
          ),
        ),
      );
      FladderSnack.show('Subtitle saved', context: tester.element(find.byType(Scaffold)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Subtitle saved'), findsOneWidget);
      expect(find.byType(BackdropFilter), playerOpen ? findsNothing : findsWidgets);
      // Let the snack time out.
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
    });
  }
}
