// The sleep timer by remote: a row in the player's menu that opens its
// choices, every choice a stop, and "Are you still watching?" starting on
// "Keep watching" with both answers in reach.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sleep_timer_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/video_player/components/sleep_timer_ui.dart';
import 'package:chudder/screens/video_player/components/video_player_options_sheet.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

final _film = MovieModel(
  originalTitle: 'Film',
  premiereDate: DateTime(2019),
  sortName: 'Film',
  status: '',
  name: 'Film',
  id: 'film',
  overview: const OverviewModel(),
  userData: const UserData(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
  canDownload: false,
  canDelete: null,
);

Finder get _sleepRow => find.widgetWithText(LookActionRow, 'Sleep timer');

void main() {
  testWidgets('the player menu\'s sleep timer row opens its choices, each a stop, and a choice sets it', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await openDpad(
      tester,
      (context) => showDialog(
        context: context,
        builder: (_) => Dialog(
          child: SizedBox(
            width: 452,
            child: VideoOptions(controller: ScrollController(), minimizePlayer: () {}, hostContext: context),
          ),
        ),
      ),
      overrides: [
        ...playerFakes,
        sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
        playBackModel.overrideWith(
          (ref) => DirectPlaybackModel(
            item: _film,
            media: const Media(url: 'film'),
            mediaStreams: _film.mediaStreams,
          ),
        ),
      ],
    );
    expect(_sleepRow, findsOneWidget);
    expect(find.descendant(of: _sleepRow, matching: find.text('Off')), findsOneWidget);
    final menu = await walkDpad(tester);
    menu.expectAllReachable(within: find.byType(VideoOptions));

    focusNodeIn(find.descendant(of: _sleepRow, matching: find.byType(Focus)).first).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(SleepTimerChoices), findsOneWidget);
    final choices = await walkDpad(tester);
    choices.expectStartsInside(find.byType(SleepTimerChoices));
    choices.expectAllReachable(within: find.byType(SleepTimerChoices));

    final container = ProviderScope.containerOf(tester.element(find.byType(SleepTimerChoices)));
    focusNodeIn(find.widgetWithText(LookChoiceRow, '30 min')).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(sleepTimerProvider)?.left?.inMinutes, 29, reason: 'counting down from 30 minutes');
    expect(find.byType(SleepTimerChoices), findsNothing, reason: 'closed once chosen');
    container.read(sleepTimerProvider.notifier).cancel();
    // The notice's own time.
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('"Are you still watching?" starts on Keep watching, and both answers are in reach', (tester) async {
    bool? answer;
    await openDpad(tester, (context) async => answer = await showStillWatchingDialog(context));
    expect(find.byType(StillWatchingDialog), findsOneWidget);
    expect(find.text('Playback stops in 60 s unless you answer.'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(StillWatchingDialog));
    walk.expectAllReachable(within: find.byType(StillWatchingDialog));

    focusNodeIn(find.widgetWithText(LookDialogAction, 'Keep watching')).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(answer, isTrue);
  });

  testWidgets('"Are you still watching?" left unanswered is a no', (tester) async {
    bool? answer;
    await openDpad(tester, (context) async => answer = await showStillWatchingDialog(context));
    await tester.pump(const Duration(seconds: 30));
    expect(find.text('Playback stops in 30 s unless you answer.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.byType(StillWatchingDialog), findsNothing);
    expect(answer, isFalse);
  });
}
