// A film opened while the player page of the last one is still on its way out:
// that page counted as the one that closed the player, so the new one was
// under the navigation, with its film in the small player on top of it - and
// the film after that got a second player page, left behind as a black page.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/video_player.dart';
import 'package:chudder/screens/video_player/video_player_route.dart';

import 'harness/screen_app.dart';

void main() {
  renderScreen('player_reopened', sizes: [ScreenSize.phone, ScreenSize.tv], (r) async {
    await r.open('/');
    final navigator = r.router.navigatorKey.currentState!;
    bool open() => r.container.read(isVideoPlayerRouteOpenProvider);

    navigator.push(VideoPlayerRoute());
    await r.settle(rounds: 16);
    expect(open(), isTrue);

    navigator.pop();
    await r.tester.pump(const Duration(milliseconds: 100));
    expect(open(), isFalse);
    navigator.push(VideoPlayerRoute());
    await r.settle(rounds: 16);

    expect(find.byType(VideoPlayer), findsOneWidget);
    expect(open(), isTrue);
    expect(r.container.read(mediaPlaybackProvider).state, VideoPlayerState.fullScreen);

    navigator.pop();
    await r.settle(rounds: 16);
    expect(find.byType(VideoPlayer), findsNothing);
    expect(open(), isFalse);
    expect(r.container.read(mediaPlaybackProvider).state, VideoPlayerState.minimized);
  });
}
