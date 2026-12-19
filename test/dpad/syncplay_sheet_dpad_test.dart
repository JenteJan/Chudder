// The SyncPlay group sheet, by remote: in a group and outside one, from the
// player (its side panel) and from the app (the bottom sheet).

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/syncplay/syncplay_models.dart';
import 'package:chudder/providers/settings/syncplay_settings_provider.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/syncplay/syncplay_group_sheet.dart';
import 'package:chudder/widgets/syncplay/syncplay_utils.dart';

import '../widgets/syncplay/syncplay_fakes.dart';
import 'dpad_walk.dart';

final _sheet = find.byType(SyncPlayGroupSheet);

/// Lets the "created"/"joined" note time out, so no timer is left behind.
Future<void> _letNotesGo(WidgetTester tester) async {
  for (var i = 0; i < 7; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

void main() {
  for (final playerOpen in [true, false]) {
    final where = playerOpen ? 'from the player' : 'from the app';

    testWidgets('outside a group, $where: every group and the one create button', (tester) async {
      final syncPlay = FixedSyncPlay(SyncPlayState(isConnected: true));
      await openDpad(
        tester,
        showSyncPlaySheet,
        overrides: await syncPlayOverrides(syncPlay: syncPlay, groups: [movieNight], playerOpen: playerOpen),
      );
      expect(find.text('Movie night'), findsOneWidget);
      expect(find.text("Create admin's group"), findsOneWidget);
      expect(find.byType(TextField), findsNothing, reason: 'no name to type any more');

      final walk = await walkDpad(tester);
      walk.expectStartsInside(_sheet);
      walk.expectAllReachable(within: _sheet);

      await tester.tap(find.text("Create admin's group"));
      await tester.pump();
      expect(syncPlay.created, ["admin's group"]);
      await _letNotesGo(tester);
      expect(_sheet, findsNothing);
    });

    testWidgets('outside a group with none to join, $where: create is where the remote starts', (tester) async {
      final syncPlay = FixedSyncPlay(SyncPlayState(isConnected: true));
      await openDpad(
        tester,
        showSyncPlaySheet,
        overrides: await syncPlayOverrides(syncPlay: syncPlay, playerOpen: playerOpen),
      );
      expect(find.text('No active groups'), findsOneWidget);
      final walk = await walkDpad(tester);
      expect(
        walk.start,
        focusNodeIn(find.ancestor(of: find.text("Create admin's group"), matching: find.byType(LookButton))),
      );
      walk.expectAllReachable(within: _sheet);
    });

    testWidgets('in a group, $where: the card, who is in it, the offset and leave', (tester) async {
      final syncPlay = FixedSyncPlay(inGroup(groupState: SyncPlayGroupState.paused));
      await openDpad(
        tester,
        showSyncPlaySheet,
        overrides: await syncPlayOverrides(syncPlay: syncPlay, playerOpen: playerOpen),
      );
      expect(find.text('Movie night'), findsOneWidget);
      expect(find.text('Paused'), findsOneWidget);
      expect(find.text('3 participants'), findsWidgets);
      for (final initial in ['A', 'M', 'S']) {
        expect(find.text(initial), findsOneWidget);
      }
      expect(find.text('Playback offset'), findsOneWidget);
      expect(find.text('0 ms'), findsOneWidget);
      // From the app with the group's item not open here, it can be rejoined.
      expect(find.text('Resume group playback'), playerOpen ? findsNothing : findsOneWidget);

      final walk = await walkDpad(tester);
      walk.expectStartsInside(_sheet);
      walk.expectAllReachable(within: _sheet);

      // Two presses later, then reset.
      final container = ProviderScope.containerOf(tester.element(_sheet));
      final later = find.bySemanticsLabel('Later');
      await tester.tap(later);
      await tester.pump();
      await tester.tap(later);
      await tester.pump();
      expect(container.read(syncPlaySettingsProvider).timeOffsetMs, 200);
      expect(find.text('+200 ms'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Earlier'));
      await tester.pump();
      expect(container.read(syncPlaySettingsProvider).timeOffsetMs, 100);
      await tester.tap(find.text('Reset'));
      await tester.pump();
      expect(container.read(syncPlaySettingsProvider).timeOffsetMs, 0);

      final toggle = find.text('Pause the group when someone leaves or disconnects');
      expect(container.read(syncPlaySettingsProvider).pauseOnDisconnect, isFalse);
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(container.read(syncPlaySettingsProvider).pauseOnDisconnect, isTrue);
      await tester.ensureVisible(find.text('Leave'));

      await tester.tap(find.text('Leave'));
      await tester.pump();
      expect(syncPlay.left, 1);
      await _letNotesGo(tester);
      expect(_sheet, findsNothing);
    });
  }
}
