// The format test in Settings lets go of the player kept ready for the next
// film, to have the decoder to itself. The film after it did not play: it
// loaded for a minute and ended in an error, until the app was started again.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/base_player.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';
import 'package:chudder/wrappers/players/player_states.dart';

class _Player extends BasePlayer {
  final did = <String>[];

  @override
  Future<void> init(VideoPlayerSettingsModel settings) async => did.add('init');

  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async => did.add('load $url');

  @override
  Stream<PlayerState> get stateStream => const Stream.empty();

  @override
  Future<void> dispose() async => did.add('dispose');

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Wrapper extends MediaControlsWrapper {
  _Wrapper({required super.ref});

  final made = <_Player>[];

  /// Holds [setup] until it completes.
  Completer<void>? settingUp;

  /// Without the system's media controls, which a test has none of.
  @override
  Future<void> setup(BasePlayer newPlayer) async {
    await settingUp?.future;
    debugPlayer = newPlayer;
    await newPlayer.init(ref.read(videoPlayerSettingsProvider));
  }

  @override
  BasePlayer newLocalPlayer() {
    made.add(_Player());
    return made.last;
  }
}

class _Notifier extends VideoPlayerNotifier {
  _Notifier(super.ref) {
    state = _Wrapper(ref: ref);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<_Wrapper> wrapper() async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        videoPlayerProvider.overrideWith(_Notifier.new),
      ],
    );
    addTearDown(container.dispose);
    return container.read(videoPlayerProvider) as _Wrapper;
  }

  test('The film after the format test gets a player', () async {
    final player = await wrapper();
    player.debugPlayer = LibMPV();
    await player.releaseIdlePlayer();
    await player.bringPlayerBack();
    expect(player.made.single.did, ['init']);

    await player.bringPlayerBack();
    expect(player.made, hasLength(1), reason: 'the one that is there is kept');
  });

  test('A film that is here before the player is waits for it', () async {
    final player = await wrapper()
      ..initializedWrapper = true
      ..settingUp = Completer<void>();
    player.debugPlayer = LibMPV();
    await player.init();
    final ready = player.bringPlayerBack();
    await pumpEventQueue();
    expect(player.made, hasLength(1), reason: 'no second one beside it');
    player.settingUp!.complete();
    await ready;
    expect(player.made.single.did, ['init']);
  });

  test('A player that is there is left alone', () async {
    final player = await wrapper();
    final there = _Player();
    player.debugPlayer = there;
    await player.bringPlayerBack();
    expect(player.made, isEmpty);
    expect(there.did, isEmpty);
  });
}
