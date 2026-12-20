import 'dart:ui' show AppLifecycleState;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/players/frame_rate_request.dart';
import 'package:chudder/wrappers/players/screen_rate_session.dart';

/// The player session and the app's lifecycle, down to what the screen is
/// asked: the session's open and close as the player page and the playback
/// state show them, through the [ScreenRateSession] owner.
void main() {
  const film = 23.976;
  late List<String> calls;
  late FrameRateRequest request;
  late ScreenRateSession session;
  late ProviderContainer container;

  setUp(() {
    calls = [];
    request = FrameRateRequest(
      name: 'display mode',
      apply: (fps) async => calls.add('match $fps'),
      clear: () async => calls.add('clear'),
    );
    session = ScreenRateSession(release: request.release, away: request.leftApp, back: request.backInApp);
    container = ProviderContainer();
    container.listen(playerSessionOpenProvider, (_, open) => session.sessionOpen(open));
  });

  tearDown(() => container.dispose());

  void routeOpen(bool open) => container.read(isVideoPlayerRouteOpenProvider.notifier).state = open;
  void playback(VideoPlayerState state) =>
      container.read(mediaPlaybackProvider.notifier).update((value) => value.copyWith(state: state));

  /// The player page up and playing a 24 fps film.
  Future<void> openFilm() async {
    routeOpen(true);
    playback(VideoPlayerState.fullScreen);
    await request.want(film);
    await pumpEventQueue();
  }

  test('an item switch inside the player lets nothing go', () async {
    await openFilm();
    // stopForItemSwitch leaves the playback state alone; a SyncPlay load or
    // the player set up again marks it disposed for a moment, the page open.
    playback(VideoPlayerState.disposed);
    await pumpEventQueue();
    playback(VideoPlayerState.fullScreen);
    await request.want(film);
    await pumpEventQueue();
    expect(calls, ['match $film']);
    expect(container.read(playerSessionOpenProvider), isTrue);
  });

  test('the player closed (Back on a TV: the page down, the playback stopped) lets go at once', () async {
    await openFilm();
    routeOpen(false);
    await pumpEventQueue();
    expect(calls, ['match $film'], reason: 'the page down, the playback not yet stopped');
    playback(VideoPlayerState.disposed);
    await pumpEventQueue();
    expect(calls, ['match $film', 'clear']);
  });

  test('stopped first, then the page down: let go when both are', () async {
    await openFilm();
    playback(VideoPlayerState.disposed);
    await pumpEventQueue();
    expect(calls, ['match $film']);
    routeOpen(false);
    await pumpEventQueue();
    expect(calls, ['match $film', 'clear']);
  });

  test('minimized, the film still plays: kept, until the mini player is stopped', () async {
    await openFilm();
    routeOpen(false);
    playback(VideoPlayerState.minimized);
    await pumpEventQueue();
    expect(calls, ['match $film']);
    expect(request.held, film);
    playback(VideoPlayerState.disposed);
    await pumpEventQueue();
    expect(calls, ['match $film', 'clear']);
  });

  test('home with the player open: let go at once, asked for again on return', () async {
    await openFilm();
    session.lifecycle(AppLifecycleState.inactive);
    await pumpEventQueue();
    expect(calls, ['match $film'], reason: 'an overlay over a playing film costs it nothing');
    session.lifecycle(AppLifecycleState.hidden);
    session.lifecycle(AppLifecycleState.paused);
    await pumpEventQueue();
    expect(calls, ['match $film', 'clear']);
    session.lifecycle(AppLifecycleState.hidden);
    session.lifecycle(AppLifecycleState.inactive);
    session.lifecycle(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(calls, ['match $film', 'clear', 'match $film']);
  });

  test('the player closed while the app was away: nothing comes back on return', () async {
    await openFilm();
    session.lifecycle(AppLifecycleState.hidden);
    routeOpen(false);
    playback(VideoPlayerState.disposed);
    await pumpEventQueue();
    session.lifecycle(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(calls, ['match $film', 'clear']);
    expect(request.held, isNull);
  });
}
