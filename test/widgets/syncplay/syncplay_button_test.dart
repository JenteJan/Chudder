// What the SyncPlay button and the hidden-controls word say in every state.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/syncplay/syncplay_models.dart';
import 'package:chudder/providers/player_controls_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/screens/video_player/components/syncplay_command_indicator.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/syncplay/syncplay_button.dart';
import 'package:chudder/widgets/syncplay/syncplay_spinner.dart';

import '../../dpad/dpad_walk.dart';
import 'syncplay_fakes.dart';

Future<void> _pumpButton(WidgetTester tester, SyncPlayState state, {bool playerOpen = true}) async {
  final overrides = await syncPlayOverrides(syncPlay: FixedSyncPlay(state), playerOpen: playerOpen);
  await pumpDpad(
    tester,
    overrides: overrides,
    child: const Align(
      alignment: Alignment.topRight,
      child: SyncPlayButton(),
    ),
  );
}

final _button = find.byType(SyncPlayButton);

Iterable<String> _texts(WidgetTester tester) => tester
    .widgetList<Text>(find.descendant(of: _button, matching: find.byType(Text)))
    .map((text) => text.data ?? text.textSpan?.toPlainText() ?? '');

Color? _dotColor(WidgetTester tester) {
  final dots = find.descendant(of: _button, matching: find.byType(SyncPlayDot));
  if (dots.evaluate().isEmpty) return null;
  return tester.widget<SyncPlayDot>(dots).color;
}

/// Raw strings that used to reach the screen.
void _expectNoLeaks() {
  expect(find.textContaining('SpeedToSync'), findsNothing);
  expect(find.textContaining('SkipToSync'), findsNothing);
  expect(find.textContaining('Movie night'), findsNothing, reason: 'the group name is for the sheet only');
}

void main() {
  testWidgets('outside a group: the plain icon, no dot, no word', (tester) async {
    await _pumpButton(tester, SyncPlayState(isConnected: true));
    expect(_texts(tester), isEmpty);
    expect(_dotColor(tester), isNull);
    expect(find.byType(SyncPlaySpinner), findsNothing);
  });

  testWidgets('playing in sync: a green dot and nothing to say', (tester) async {
    await _pumpButton(tester, inGroup());
    expect(_texts(tester), isEmpty);
    expect(_dotColor(tester), Colors.greenAccent.shade200);
    expect(find.byType(SyncPlaySpinner), findsNothing);
    _expectNoLeaks();
  });

  testWidgets('paused: an amber dot and "Paused"', (tester) async {
    await _pumpButton(tester, inGroup(groupState: SyncPlayGroupState.paused));
    expect(_texts(tester), ['Paused']);
    expect(_dotColor(tester), Colors.orange.shade200);
    _expectNoLeaks();
  });

  testWidgets('waiting: a blue dot and "Waiting"', (tester) async {
    await _pumpButton(tester, inGroup(groupState: SyncPlayGroupState.waiting));
    expect(_texts(tester), ['Waiting']);
    expect(_dotColor(tester), Colors.blue.shade200);
    _expectNoLeaks();
  });

  final onTheirWay = <String, SyncPlayState>{
    'Pausing': inGroup(command: SyncPlayCommand.pause),
    'Waiting': inGroup(command: SyncPlayCommand.unpause),
    'Seeking': inGroup(command: SyncPlayCommand.seek),
    'Stopping': inGroup(command: SyncPlayCommand.stop),
    'Catching up': inGroup(strategy: SyncCorrectionStrategy.speedToSync),
    'Jumping': inGroup(strategy: SyncCorrectionStrategy.skipToSync),
    'Switching': inGroup(switching: true, command: SyncPlayCommand.seek),
  };
  onTheirWay.forEach((word, state) {
    testWidgets('on its way: the thin spinner and "$word"', (tester) async {
      await _pumpButton(tester, state);
      expect(_texts(tester), [word]);
      expect(find.descendant(of: _button, matching: find.byType(SyncPlaySpinner)), findsOneWidget);
      // The spinner takes the icon's place, dot and all.
      expect(_dotColor(tester), isNull);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      _expectNoLeaks();
    });
  });

  testWidgets('a single remote stop, which keeps its focus as the word comes and goes', (tester) async {
    await _pumpButton(tester, inGroup(groupState: SyncPlayGroupState.paused));
    final stops = find.descendant(of: _button, matching: find.byType(FocusButton));
    expect(stops, findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: _button);

    final node = focusNodeIn(stops);
    node.requestFocus();
    await tester.pump();
    expect(node.hasPrimaryFocus, isTrue);
    // The group plays on: the word goes, and the remote stays where it was.
    ProviderScope.containerOf(tester.element(_button)).read(syncPlayProvider.notifier).state = inGroup();
    await tester.pump();
    expect(_texts(tester), isEmpty);
    expect(node.hasPrimaryFocus, isTrue);
  });

  testWidgets('in the app chrome: the look icon button, never a word', (tester) async {
    await _pumpButton(tester, inGroup(groupState: SyncPlayGroupState.paused), playerOpen: false);
    expect(_texts(tester), isEmpty);
    expect(find.descendant(of: _button, matching: find.byType(LookButton)), findsOneWidget);
    expect(tester.getSize(find.descendant(of: _button, matching: find.byType(LookButton))), const Size.square(40));
    expect(_dotColor(tester), isNotNull);
  });

  group('with the controls hidden', () {
    Future<void> pumpIndicator(WidgetTester tester, SyncPlayState state, {bool controlsUp = false}) async {
      final overrides = await syncPlayOverrides(syncPlay: FixedSyncPlay(state));
      await pumpDpad(
        tester,
        overrides: [...overrides, playerControlsVisibleProvider.overrideWith((ref) => controlsUp)],
        child: const Stack(children: [SyncPlayCommandIndicator()]),
      );
    }

    testWidgets('the word floats up top once it has lasted a moment, with no box', (tester) async {
      await pumpIndicator(tester, inGroup(strategy: SyncCorrectionStrategy.speedToSync));
      // pumpDpad has already spent about half a second.
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Catching up'), findsNothing, reason: 'a blip that has not lasted is not shown');
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(find.text('Catching up'), findsOneWidget);
      expect(tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity, 1);
      expect(find.byType(SyncPlaySpinner), findsOneWidget);
      final text = tester.widget<Text>(find.text('Catching up'));
      expect(text.style?.color, Colors.white);
      expect(text.style?.shadows, isNotEmpty);
      expect(
        find.ancestor(of: find.text('Catching up'), matching: find.byType(DecoratedBox)),
        findsNothing,
        reason: 'no background behind the word',
      );
      _expectNoLeaks();

      // Caught up: it fades away and leaves the tree, spinner and all.
      ProviderScope.containerOf(
        tester.element(find.byType(SyncPlayCommandIndicator)),
      ).read(syncPlayProvider.notifier).state = inGroup();
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(find.text('Catching up'), findsNothing);
      expect(find.byType(SyncPlaySpinner), findsNothing);
    });

    testWidgets('nothing while the group just plays along', (tester) async {
      await pumpIndicator(tester, inGroup());
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(Text), findsNothing);
    });

    testWidgets('nothing while the controls are up: the button says it', (tester) async {
      await pumpIndicator(tester, inGroup(command: SyncPlayCommand.pause), controlsUp: true);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Pausing'), findsNothing);
    });
  });
}
