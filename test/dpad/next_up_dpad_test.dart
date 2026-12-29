// The next-up card by remote: its countdown button is a stop, and Enter on it
// starts and stops the countdown.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/screens/shared/flat_button.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/screens/video_player/components/video_player_next_wrapper.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/progress_floating_button.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

final _next = EpisodeModel(
  seriesName: 'Show',
  season: 1,
  episode: 2,
  episodeEnd: null,
  name: 'Episode 2',
  id: 'show-1-2',
  overview: const OverviewModel(summary: 'What happens in it.'),
  parentId: 'show',
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: const UserData(),
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
  canDownload: null,
  canDelete: null,
);

void main() {
  testWidgets('a button that says so plays the next one, and a remote lands on it', (tester) async {
    final timer = RestartableTimerController(const Duration(seconds: 10));
    addTearDown(timer.cancel);
    var played = 0;
    await pumpDpad(
      tester,
      overrides: playerFakes,
      child: Align(
        alignment: Alignment.topCenter,
        child: NextUpCard(
          title: 'Next-up',
          item: _next,
          timerController: timer,
          portrait: true,
          onTelevision: true,
          onPlayNow: () => played++,
        ),
      ),
    );
    await tester.pump();
    final play = find.ancestor(of: find.text('Play next video'), matching: find.byType(LookButton));
    expect(play, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 100));
    expect(played, 1, reason: 'Enter on the card as it arrives');
    await tester.tap(play);
    expect(played, 2);
    // The countdown's own button, stopped: a clock, not a play wedge.
    expect(
      find.descendant(of: find.byType(ProgressFloatingButton), matching: find.byIcon(IconsaxPlusLinear.timer_1)),
      findsOneWidget,
    );
  });

  testWidgets('the countdown button is reached and pressed by remote', (tester) async {
    final timer = RestartableTimerController(const Duration(seconds: 10));
    addTearDown(timer.cancel);
    await pumpDpad(
      tester,
      overrides: playerFakes,
      child: Align(
        alignment: Alignment.topCenter,
        child: NextUpCard(title: 'Next-up', item: _next, timerController: timer, portrait: true),
      ),
    );
    final countdown = find.descendant(of: find.byType(ProgressFloatingButton), matching: find.byType(LookButton));
    expect(countdown, findsOneWidget);

    final walk = await walkDpad(tester);
    final node = Focus.of(tester.element(find.descendant(of: countdown, matching: find.byType(FlatButton)).last));
    expect(walk.reached, contains(node));

    node.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 100));
    expect(timer.timerIsActive, isTrue, reason: 'Enter starts the countdown');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 100));
    expect(timer.timerIsActive, isFalse, reason: 'and stops it again');
  });
}
