// A film opened while the player page of the last one is still on its way out:
// that page counted as the one that closed the player, so the new one was
// under the navigation, with its film in the small player on top of it - and
// the film after that got a second player page, left behind as a black page.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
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

  // The first key of a remote or a keyboard turns the app to being used with
  // one, and moves the page in the tree. That is not leaving it.
  renderScreen('player_first_key', sizes: [ScreenSize.phone, ScreenSize.desktop], (r) async {
    await r.open('/');
    r.router.navigatorKey.currentState!.push(VideoPlayerRoute());
    await r.settle(rounds: 16);
    for (final key in [LogicalKeyboardKey.select, LogicalKeyboardKey.arrowRight]) {
      await r.tester.sendKeyEvent(key, platform: 'android');
      await r.settle(rounds: 8);
      expect(find.byType(VideoPlayer), findsOneWidget);
      expect(r.container.read(isVideoPlayerRouteOpenProvider), isTrue, reason: key.debugName);
      expect(r.container.read(mediaPlaybackProvider).state, VideoPlayerState.fullScreen);
    }
  });

  renderScreen('player_moved', sizes: [ScreenSize.phone], (r) async {
    await r.open('/');
    final page = GlobalKey();
    final moved = ValueNotifier(false);
    r.router.navigatorKey.currentState!.push(
      VideoPlayerRoute(
        builder: (_) => ValueListenableBuilder(
          valueListenable: moved,
          builder: (_, value, _) {
            final player = VideoPlayer(key: page);
            return value ? SizedBox.expand(child: player) : player;
          },
        ),
      ),
    );
    await r.settle(rounds: 16);
    moved.value = true;
    await r.settle(rounds: 8);
    expect(find.byType(VideoPlayer), findsOneWidget);
    expect(r.container.read(isVideoPlayerRouteOpenProvider), isTrue);
    expect(r.container.read(mediaPlaybackProvider).state, VideoPlayerState.fullScreen);
  });

  // Stopped from another device with the episodes open: only the panel went,
  // and an empty player stood there.
  renderScreen('player_stopped_under_a_panel', sizes: [ScreenSize.phone, ScreenSize.tv], (r) async {
    await r.open('/');
    final film = ItemBaseModel.fromBaseDto(r.cat.get('movie-0'), r.container.read(_ref));
    r.container.read(playBackModel.notifier).state = DirectPlaybackModel(
      item: film,
      media: const Media(url: 'film'),
      mediaStreams: film.streamModel ?? MediaStreamsModel(versionStreams: const []),
      queue: [film],
    );
    final navigator = r.router.navigatorKey.currentState!;
    navigator.push(VideoPlayerRoute());
    await r.settle(rounds: 16);
    navigator.push(PageRouteBuilder<void>(opaque: false, pageBuilder: (_, _, _) => const SizedBox.shrink()));
    await r.settle(rounds: 8);

    r.container
        .read(mediaPlaybackProvider.notifier)
        .update((state) => state.copyWith(state: VideoPlayerState.disposed, playing: false));
    r.container.read(playBackModel.notifier).state = null;
    await r.tester.pump(const Duration(milliseconds: 1300));
    await r.settle(rounds: 16);
    expect(find.byType(VideoPlayer), findsNothing);
    expect(r.container.read(isVideoPlayerRouteOpenProvider), isFalse);
  });
}

final _ref = Provider<Ref>((ref) => ref);
