// The cast remote held upright pulls down to the bar from its still or the
// room above it, never from its controls; and the phone's bottom bar comes
// back wherever its hiding no longer means anything.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/video_player/components/cast_remote_layout.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/widgets/shared/hide_on_scroll.dart';

import '../dpad/dpad_fakes.dart';
import '../dpad/dpad_walk.dart';

void main() {
  group('the cast remote held upright', () {
    late List<String> pulls;

    Future<void> pump(WidgetTester tester, {Size size = const Size(412, 915)}) async {
      pulls = [];
      await pumpDpad(
        tester,
        size: size,
        overrides: playerFakes,
        child: PlayerControlPlace(
          overMedia: false,
          child: CastRemoteLayout(
            deviceName: 'Living room TV',
            title: 'The Long Way Home',
            progress: const SizedBox(height: 40, key: Key('progress')),
            transport: [PlayerPlayButton(playing: false, size: 64, onPressed: () {})],
            trackButtons: const [],
            volume: null,
            onMinimize: () {},
            onDevice: () {},
            onPullStart: () => pulls.add('start'),
            onPullUpdate: (details) => pulls.add('update'),
            onPullEnd: (details) => pulls.add('end'),
          ),
        ),
      );
    }

    testWidgets('pulls from the room above the still', (tester) async {
      await pump(tester);
      await tester.dragFrom(const Offset(200, 130), const Offset(0, 200));
      await tester.pump();
      expect(pulls.first, 'start');
      expect(pulls, contains('update'));
      expect(pulls.last, 'end');
    });

    testWidgets('does not pull from its controls', (tester) async {
      await pump(tester);
      final progress = tester.getCenter(find.byKey(const Key('progress')));
      await tester.dragFrom(progress, const Offset(0, 200));
      await tester.pump();
      expect(pulls, isEmpty);
    });

    testWidgets('lying down there is nothing to pull', (tester) async {
      await pump(tester, size: const Size(915, 412));
      await tester.dragFrom(const Offset(200, 130), const Offset(0, 200));
      await tester.pump();
      expect(pulls, isEmpty);
    });
  });

  test('the travel: a short scroll leaves the bar, and a turn starts the count again', () {
    final bar = ScrollAwayController(threshold: 50);
    addTearDown(bar.dispose);
    bar.travel(30);
    expect(bar.value, isTrue, reason: 'not far enough');
    bar.travel(-10);
    bar.travel(30);
    expect(bar.value, isTrue, reason: 'the turn up started the count again');
    bar.travel(25);
    expect(bar.value, isFalse);
    bar.travel(-60);
    expect(bar.value, isTrue);
  });

  group('the bar that scrolls away', () {
    Widget bar(ScrollController controller, {bool canHide = true}) => MaterialApp(
      home: Scaffold(
        body: ListView(controller: controller, children: [for (var i = 0; i < 80; i++) Text('row $i')]),
        bottomNavigationBar: HideOnScroll(
          controller: controller,
          canHide: canHide,
          visibleBuilder: (visible) => Text(visible ? 'shown' : 'hidden'),
        ),
      ),
    );

    testWidgets('comes back for a page opened over the list it hid on', (tester) async {
      final tab = ScrollController();
      addTearDown(tab.dispose);
      await tester.pumpWidget(bar(tab));
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pump();
      expect(find.text('hidden'), findsOneWidget);

      await tester.pumpWidget(bar(tab, canHide: false));
      expect(find.text('shown'), findsOneWidget, reason: 'nothing scrolls the tab underneath to bring it back');

      await tester.pumpWidget(bar(tab));
      expect(find.text('shown'), findsOneWidget, reason: 'back on the tab it starts shown');
    });

    testWidgets('another tab starts shown', (tester) async {
      final first = ScrollController();
      final second = ScrollController();
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      await tester.pumpWidget(bar(first));
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pump();
      expect(find.text('hidden'), findsOneWidget);

      await tester.pumpWidget(bar(second));
      expect(find.text('shown'), findsOneWidget);
    });
  });

  group('the bottom bar follows whichever page is on top', () {
    late FocusNode barButton;

    Future<ScrollAwayController> pump(WidgetTester tester, Widget page) async {
      final controller = ScrollAwayController();
      addTearDown(controller.dispose);
      barButton = FocusNode();
      addTearDown(barButton.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                controller.handle(notification, minViewport: 300);
                return false;
              },
              child: page,
            ),
            bottomNavigationBar: ScrollAwayBar(
              controller: controller,
              child: SizedBox(
                height: 56,
                child: TextButton(focusNode: barButton, onPressed: () {}, child: const Text('bar')),
              ),
            ),
          ),
        ),
      );
      return controller;
    }

    Widget list({Key? key}) => ListView(key: key, children: [for (var i = 0; i < 80; i++) Text('row $i')]);

    testWidgets('down hides it, up and the top bring it back', (tester) async {
      final bar = await pump(tester, list());
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(bar.value, isFalse);
      expect(barButton.ancestors.every((node) => node.descendantsAreFocusable), isFalse,
          reason: 'folded away, no key lands on it');
      await tester.drag(find.byType(ListView), const Offset(0, 120));
      await tester.pumpAndSettle();
      expect(bar.value, isTrue);
      expect(barButton.ancestors.every((node) => node.descendantsAreFocusable), isTrue, reason: 'back in reach');
    });

    testWidgets('a page opened over the one it hid on brings it back', (tester) async {
      final bar = await pump(tester, list());
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(bar.value, isFalse);
      bar.show();
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(ScrollAwayBar)).height, greaterThan(50));
    });

    testWidgets('a list inside a page view of tabs counts; a row sideways or a small list does not', (tester) async {
      final bar = await pump(
        tester,
        Column(
          children: [
            SizedBox(
              height: 80,
              child: ListView(key: const Key('small'), children: [for (var i = 0; i < 40; i++) Text('small $i')]),
            ),
            SizedBox(
              height: 60,
              child: ListView(
                key: const Key('row'),
                scrollDirection: Axis.horizontal,
                children: [for (var i = 0; i < 40; i++) SizedBox(width: 80, child: Text('card $i'))],
              ),
            ),
            Expanded(
              child: PageView(children: [list(key: const Key('tab'))]),
            ),
          ],
        ),
      );
      await tester.drag(find.byKey(const Key('small')), const Offset(0, -200));
      await tester.drag(find.byKey(const Key('row')), const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(bar.value, isTrue);
      await tester.drag(find.byKey(const Key('tab')), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(bar.value, isFalse);
    });
  });
}
