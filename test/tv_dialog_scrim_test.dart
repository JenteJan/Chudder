import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/theme/modal_scrim.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

/// Every dialog straight over the playing film dims it as the player's own
/// panels do; "still watching?" and the remember-languages question used to
/// get the lighter page dim.
void main() {
  final navigatorKey = GlobalKey<NavigatorState>();

  Future<void> open(WidgetTester tester, {required bool playerOpen}) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [isVideoPlayerRouteOpenProvider.overrideWith((ref) => playerOpen)],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          // As the app's theme sets it.
          theme: ThemeData(dialogTheme: DialogThemeData(barrierColor: ModalScrim.baseOf(ThemeData().colorScheme))),
          home: const Scaffold(),
        ),
      ),
    );
  }

  double dim(WidgetTester tester) => tester
      .widgetList<ModalBarrier>(find.byType(ModalBarrier))
      .map((barrier) => barrier.color?.a ?? 0)
      .reduce((a, b) => a > b ? a : b);

  Widget dialog(BuildContext context) => const Dialog(child: Text('A dialog'));

  testWidgets('asked from the navigator while the player is open, it dims as the panels over the film do', (
    tester,
  ) async {
    await open(tester, playerOpen: true);
    showTvDialog<void>(context: navigatorKey.currentContext!, builder: dialog);
    await tester.pumpAndSettle();
    expect(dim(tester), closeTo(ModalScrim.overVideoAlpha, 0.01));
  });

  testWidgets('asked from the page while the player is open, too', (tester) async {
    await open(tester, playerOpen: true);
    showTvDialog<void>(context: tester.element(find.byType(Scaffold)), builder: dialog);
    await tester.pumpAndSettle();
    expect(dim(tester), closeTo(ModalScrim.overVideoAlpha, 0.01));
  });

  testWidgets('with no player open, the page dim', (tester) async {
    await open(tester, playerOpen: false);
    showTvDialog<void>(context: navigatorKey.currentContext!, builder: dialog);
    await tester.pumpAndSettle();
    expect(dim(tester), closeTo(ModalScrim.baseAlpha, 0.01));
  });

  testWidgets('over another dialog over the film, the caller decides', (tester) async {
    await open(tester, playerOpen: true);
    showTvDialog<void>(context: navigatorKey.currentContext!, builder: dialog);
    await tester.pumpAndSettle();
    showTvDialog<void>(
      context: tester.element(find.text('A dialog')),
      builder: (context) => const Dialog(child: Text('Another')),
    );
    await tester.pumpAndSettle();
    final barriers = tester.widgetList<ModalBarrier>(find.byType(ModalBarrier)).toList();
    expect(barriers.last.color?.a, closeTo(ModalScrim.baseAlpha, 0.01));
  });
}
