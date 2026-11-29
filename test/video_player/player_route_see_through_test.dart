// Pulling the upright player down shows the page it goes back to under it -
// it showed black: the route made its see-through barrier see-through, which
// it already was, and left the page's own layer hiding everything below.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/video_player/video_player_route.dart';

void main() {
  testWidgets('the page under the player is painted only while it is pulled', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: const Scaffold(
          body: ColoredBox(key: Key('page'), color: Colors.red, child: SizedBox.expand()),
        ),
      ),
    );
    final route = VideoPlayerRoute(builder: (context) => const ColoredBox(color: Colors.black));
    navigator.currentState!.push(route);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('page')), findsNothing, reason: 'not painted under a player that is up');

    route.seeThrough(true);
    await tester.pump();
    expect(find.byKey(const Key('page')), findsOneWidget, reason: 'there, under the pull');

    route.seeThrough(false);
    await tester.pump();
    expect(find.byKey(const Key('page')), findsNothing, reason: 'and gone again once it springs back');
    expect(
      find.byType(ColoredBox).evaluate().where((e) => (e.widget as ColoredBox).color == Colors.black),
      isNotEmpty,
      reason: 'the player itself still shows',
    );
  });
}
