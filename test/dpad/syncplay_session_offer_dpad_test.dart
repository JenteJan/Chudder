// The SyncPlay session offers, by remote: back into the group the app was in
// when it closed, and starting the same item again when that group is gone -
// after a restart, or when a dropped connection ended it.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/syncplay/syncplay_models.dart';
import 'package:chudder/providers/syncplay/syncplay_group_gone.dart';
import 'package:chudder/providers/syncplay/syncplay_session_record.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/syncplay/syncplay_session_offer.dart';

import '../widgets/syncplay/syncplay_fakes.dart';
import 'dpad_walk.dart';

final _dialog = find.byType(LookAlertDialog);

final _record = SyncPlaySessionRecord(
  userId: 'admin',
  groupId: 'g1',
  groupName: 'Movie night',
  itemId: 'film',
  itemName: 'Big Buck Bunny',
  positionTicks: 10 * 60 * 10000000,
  savedAt: DateTime.utc(2026, 12, 16, 3, 29),
);

final _film = const ItemBaseModel(
  name: 'Big Buck Bunny',
  id: 'film',
  overview: OverviewModel(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: UserData(),
  canDownload: null,
  canDelete: null,
  jellyType: null,
);

Finder _button(String label) => find.ancestor(of: find.text(label), matching: find.byType(LookButton));

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

void main() {
  testWidgets('rejoin: cancel and rejoin in reach, select on rejoin joins the group', (tester) async {
    final syncPlay = FixedSyncPlay(SyncPlayState(isConnected: true));
    await openDpad(
      tester,
      (context) => askSyncPlaySessionOffer(
        context,
        context as WidgetRef,
        SyncPlaySessionOffer(kind: SyncPlaySessionOfferKind.rejoin, record: _record),
      ),
      overrides: await syncPlayOverrides(syncPlay: syncPlay, playerOpen: false),
    );
    expect(find.text('Rejoin "Movie night"?'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectStartsInside(_dialog);
    walk.expectAllReachable(within: _dialog);
    await expectPress(tester, from: _button('Cancel'), key: LogicalKeyboardKey.arrowRight, to: _button('Rejoin'));

    focusNodeIn(_button('Rejoin')).requestFocus();
    await _settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _settle(tester);
    expect(syncPlay.joined, ['g1']);
    expect(syncPlay.forgotten, 0);
    expect(_dialog, findsNothing);
  });

  testWidgets('rejoin turned down: the group is not offered again', (tester) async {
    final syncPlay = FixedSyncPlay(SyncPlayState(isConnected: true));
    await openDpad(
      tester,
      (context) => askSyncPlaySessionOffer(
        context,
        context as WidgetRef,
        SyncPlaySessionOffer(kind: SyncPlaySessionOfferKind.rejoin, record: _record),
      ),
      overrides: await syncPlayOverrides(syncPlay: syncPlay, playerOpen: false),
    );
    focusNodeIn(_button('Cancel')).requestFocus();
    await _settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _settle(tester);
    expect(syncPlay.joined, isEmpty);
    expect(syncPlay.forgotten, 1);
  });

  testWidgets('start again after a drop: says why, and starts a group with the item where it was', (tester) async {
    final syncPlay = FixedSyncPlay(SyncPlayState(isConnected: true))..item = _film;
    final played = <(String, Duration)>[];
    await openDpad(
      tester,
      (context) => askSyncPlaySessionOffer(
        context,
        context as WidgetRef,
        SyncPlaySessionOffer(
          kind: SyncPlaySessionOfferKind.startAgain,
          record: _record,
          reason: SyncPlayGroupGone.connectionLost,
        ),
        play: (item, at) async => played.add((item.id, at)),
      ),
      overrides: await syncPlayOverrides(syncPlay: syncPlay, playerOpen: false),
    );
    expect(find.text('The SyncPlay group ended when the connection dropped'), findsOneWidget);
    expect(find.text('Start a new group with Big Buck Bunny at 10:00?'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectStartsInside(_dialog);
    walk.expectAllReachable(within: _dialog);

    focusNodeIn(_button('Start group')).requestFocus();
    await _settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _settle(tester);
    expect(syncPlay.created, ["admin's group"]);
    expect(played, [('film', const Duration(minutes: 10))]);
  });

  testWidgets('the launch offer is put by the host the app starts with', (tester) async {
    final syncPlay = FixedSyncPlay(SyncPlayState(isConnected: true))
      ..launch = SyncPlaySessionOffer(kind: SyncPlaySessionOfferKind.rejoin, record: _record);
    SyncPlaySessionOfferHost.debugLookAgainAtLaunch();
    await pumpDpad(
      tester,
      overrides: await syncPlayOverrides(syncPlay: syncPlay, playerOpen: false),
      child: const SyncPlaySessionOfferHost(child: SizedBox.expand()),
    );
    await _settle(tester);
    expect(find.text('Rejoin "Movie night"?'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectStartsInside(_dialog);
  });
}
