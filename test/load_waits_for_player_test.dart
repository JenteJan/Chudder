// A file opened with the app closed ("Open with Chudder") was loaded while the
// player was still being set up: into no player at all. It never started, most
// surely on a slow television, where setting up takes seconds.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/syncplay/syncplay_models.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/src/video_player_helper.g.dart' show SyncPlayCommandType;
import 'package:chudder/wrappers/media_control_wrapper.dart';

import 'helpers/fake_subtitle_player.dart';
import 'helpers/fake_subtitle_servers.dart';
import 'widgets/syncplay/syncplay_fakes.dart';

class _Wrapper extends MediaControlsWrapper {
  _Wrapper({required super.ref});

  final setUp = Completer<void>();
  final did = <String>[];
  int commandsTold = 0;

  @override
  bool get isNativePlayerActive => true;

  @override
  Future<void> updateSyncPlayCommandState(bool processing, SyncPlayCommandType commandType) async => commandsTold++;

  @override
  Future<void> init() async {
    await setUp.future;
    did.add('set up');
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> play() async {}

  @override
  Future<void> dispose({bool releasePlayer = true}) async {}

  @override
  Future<void> loadVideo(PlaybackModel model, Duration startPosition, bool play, {bool goesOn = false}) async => did.add('load');
}

class _Notifier extends VideoPlayerNotifier {
  _Notifier(super.ref) {
    state = _Wrapper(ref: ref);
    unawaited(init().catchError((_) {}));
  }
}

class _Group extends FixedSyncPlay {
  _Group() : super(inGroup());

  void command(SyncPlayCommand command) => state = inGroup(command: command);
}

final _ref = Provider<Ref>((ref) => ref);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(ProviderContainer, _Wrapper, PlaybackModel)> start({List<Override> more = const []}) async {
    SharedPreferences.setMockInitialValues({});
    final film = FakeVideo.movie(itemId: 'film', title: 'Film', folder: '/films/Film', baseName: 'Film');
    final servers = FakeSubtitleServers([film]);
    final container = ProviderContainer(
      overrides: [
        ...servers.overrides(),
        sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
        videoPlayerProvider.overrideWith(_Notifier.new),
        ...more,
      ],
    );
    addTearDown(container.dispose);
    final wrapper = container.read(videoPlayerProvider) as _Wrapper;
    return (container, wrapper, playingFrom(container.read(_ref), servers, film, null));
  }

  test('a film asked for during the set-up starts once the player is there', () async {
    final (container, wrapper, model) = await start();
    final loading = container.read(videoPlayerProvider.notifier).loadPlaybackItem(model, Duration.zero);
    await pumpEventQueue();
    expect(wrapper.did, isEmpty);
    expect(container.read(mediaPlaybackProvider).preparing, isTrue, reason: 'the play button shows it loading');

    wrapper.setUp.complete();
    await loading;
    expect(wrapper.did, ['set up', 'load']);
    expect(container.read(mediaPlaybackProvider).preparing, isFalse);
  });

  test('a set-up that fails does not hold the film for ever', () async {
    final (container, wrapper, model) = await start();
    final loading = container.read(videoPlayerProvider.notifier).loadPlaybackItem(model, Duration.zero);
    await pumpEventQueue();
    wrapper.setUp.completeError(StateError('no player'));
    await loading;
    expect(wrapper.did, ['load']);
  });

  test("a group's command is told to Android's own player once, however often it was set up", () async {
    final group = _Group();
    final (container, wrapper, _) = await start(more: [syncPlayProvider.overrideWith(() => group)]);
    wrapper.setUp.complete();
    for (var i = 0; i < 3; i++) {
      await container.read(videoPlayerProvider.notifier).init();
    }
    group.command(SyncPlayCommand.pause);
    await pumpEventQueue();
    expect(wrapper.commandsTold, 1);
  });
}
