// A double tap (or an arrow key) skips at once, as the skip buttons do: it
// used to wait half a second for a next tap before the film moved. Where the
// player cannot pace a run of seeks, the taps still go as one.
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/providers/seek_undo_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/screens/video_player/components/video_player_seek_indicator.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';

import 'dpad/dpad_walk.dart';
import 'helpers/fake_subtitle_player.dart';

class _Wrapper extends FakePlayerWrapper {
  _Wrapper({required super.ref, required this.pacesScrubs});

  @override
  final bool pacesScrubs;

  Duration? heading;

  @override
  Duration? get scrubTarget => heading;
}

class _Player extends VideoPlayerNotifier {
  _Player(super.ref, bool paces) {
    state = _Wrapper(ref: ref, pacesScrubs: paces);
  }
}

void main() {
  const at = Duration(minutes: 10);
  final step = UserSettings().skipForwardDuration;

  Future<(SeekIndicatorController, List<(String, Duration)>)> show(WidgetTester tester, {required bool paces}) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final seeks = <(String, Duration)>[];
    final controller = SeekIndicatorController();
    late _Wrapper player;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          userProvider.overrideWithValue(null),
          videoPlayerProvider.overrideWith((ref) => _Player(ref, paces)),
          seekUndoProvider.overrideWithValue(
            SeekUndo(
              position: () => at,
              seekTo: (target) => seeks.add(('exact', target)),
              scrubTo: (target) {
                seeks.add(('paced', target));
                player.heading = target;
              },
              itemId: () => 'film',
            ),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: AdaptiveLayout(
            data: dpadLayout(const Size(800, 600), television: false).copyWith(inputDevice: InputDevice.touch),
            child: Scaffold(body: VideoPlayerSeekIndicator(controller: controller)),
          ),
        ),
      ),
    );
    final container = ProviderScope.containerOf(tester.element(find.byType(VideoPlayerSeekIndicator)));
    player = container.read(videoPlayerProvider) as _Wrapper;
    container
        .read(mediaPlaybackProvider.notifier)
        .update((state) => state.copyWith(position: at, duration: const Duration(hours: 2)));
    return (controller, seeks);
  }

  testWidgets('each tap goes at once, counted from where the run is heading', (tester) async {
    final (controller, seeks) = await show(tester, paces: true);
    controller.seekForward();
    expect(seeks, [('paced', at + step)]);
    await tester.pump(const Duration(milliseconds: 200));
    controller.seekForward();
    expect(seeks.last, ('paced', at + step * 2));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('${(step * 2).inSeconds}'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(seeks, hasLength(2), reason: 'nothing is sent again when the indicator goes');
  });

  testWidgets('on a cast device or in a group the taps go as one', (tester) async {
    final (controller, seeks) = await show(tester, paces: false);
    controller.seekForward();
    await tester.pump(const Duration(milliseconds: 200));
    controller.seekForward();
    expect(seeks, isEmpty);
    await tester.pump(const Duration(seconds: 2));
    expect(seeks, [('exact', at + step * 2)]);
  });
}
