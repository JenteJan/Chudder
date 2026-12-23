// A cast that ends puts the film back on this device where the television
// was. The player here reads 0:00 until the film is in, and a subtitle picked
// in that moment started the film over.
import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/player_states.dart';

import 'helpers/fake_subtitle_player.dart';
import 'helpers/fake_subtitle_servers.dart';
import 'syncplay_sim/sim_world.dart' show SimPlayer;

/// A player that takes its time: it reads 0:00 until told it is [arrived].
class _Slow extends SimPlayer {
  _Slow() : super(Random(1));

  final _said = StreamController<PlayerState>.broadcast(sync: true);
  Duration _start = Duration.zero;

  @override
  Stream<PlayerState> get stateStream => _said.stream;

  void says({required Duration position, required bool playing}) {
    lastState = lastState.update(position: position, playing: playing);
    _said.add(lastState);
  }

  void arrived() => says(position: _start, playing: true);

  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async {
    _start = startPosition;
    lastState = lastState.update(position: Duration.zero, playing: play);
  }
}

class _Wrapper extends MediaControlsWrapper {
  _Wrapper({required super.ref, required this.slow});
  final _Slow slow;

  @override
  Future<void> init() => setup(slow);

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose({bool releasePlayer = true}) async {}
}

class _Notifier extends VideoPlayerNotifier {
  _Notifier(super.ref, _Slow slow) {
    state = _Wrapper(ref: ref, slow: slow);
  }
}

final _ref = Provider<Ref>((ref) => ref);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
      );
  MediaControlsWrapper.useSystemMediaSession = false;

  const place = Duration(minutes: 36);
  late _Slow player;
  late ProviderContainer container;
  late MediaControlsWrapper wrapper;

  MediaPlaybackModel now() => container.read(mediaPlaybackProvider);

  /// The film back from the television, which stood paused at [place].
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final film = FakeVideo.movie(itemId: 'film', title: 'Film', folder: '/films/Film', baseName: 'Film');
    final servers = FakeSubtitleServers([film]);
    player = _Slow();
    container = ProviderContainer(
      overrides: [
        ...servers.overrides(),
        sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
        videoPlayerProvider.overrideWith((ref) => _Notifier(ref, player)),
      ],
    );
    addTearDown(container.dispose);
    final notifier = container.read(videoPlayerProvider.notifier);
    await notifier.init();
    wrapper = container.read(videoPlayerProvider);
    final model = playingFrom(container.read(_ref), servers, film, null);
    container.read(playBackModel.notifier).update((_) => model);
    container.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(
          state: VideoPlayerState.fullScreen,
          position: place,
          lastPosition: place,
          playing: false,
        ));
    await wrapper.loadVideo(model, place, false);
  });

  test('a stream asked for before the film is in starts at the place, not at 0:00', () async {
    // The player says it plays, then where it is: nowhere yet.
    player.says(position: Duration.zero, playing: true);
    await pumpEventQueue();
    expect(wrapper.reloadPosition(now().position), place);
    expect(wrapper.reloadPosition(Duration.zero), place);
  });

  test('and the place is what is shown meanwhile', () async {
    player.says(position: Duration.zero, playing: true);
    await pumpEventQueue();
    expect(now().position, place);
  });

  test('once the film is there, a jump back is the film\'s', () async {
    player.says(position: Duration.zero, playing: true);
    player.arrived();
    player.says(position: place + const Duration(seconds: 1), playing: true);
    await pumpEventQueue();
    player.says(position: const Duration(minutes: 3), playing: true);
    await pumpEventQueue();
    expect(now().position, const Duration(minutes: 3));
    expect(wrapper.reloadPosition(now().position), const Duration(minutes: 3));
  });
}
