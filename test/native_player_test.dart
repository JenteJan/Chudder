// Android's own player as the app sees it: what it is told of a track picked
// elsewhere, and what its word does to the film and to a group.
import 'dart:async';

import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/models/syncplay/syncplay_models.dart';
import 'package:chudder/profiles/default_profile.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/src/video_player_helper.g.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/native_player.dart';
import 'package:chudder/wrappers/players/player_states.dart';

import 'helpers/fake_subtitle_player.dart';
import 'helpers/fake_subtitle_servers.dart';
import 'widgets/syncplay/syncplay_fakes.dart';

const _channel = 'dev.flutter.pigeon.uk_jentejan_chudder.video.VideoPlayerApi.';

class _Wrapper extends MediaControlsWrapper {
  _Wrapper({required super.ref});

  final states = StreamController<PlayerState>.broadcast();

  @override
  Stream<PlayerState> get stateStream => states.stream;

  @override
  Future<void> init() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose({bool releasePlayer = true}) async {}
}

/// Remembers what the player's own screen had it ask for.
class _Notifier extends VideoPlayerNotifier {
  _Notifier(super.ref) {
    state = wrapper = _Wrapper(ref: ref);
  }

  late _Wrapper wrapper;
  final asked = <String>[];

  @override
  Future<void> userPlay() async => asked.add('play');

  @override
  Future<void> userPause() async => asked.add('pause');

  @override
  Future<void> userSeek(Duration position, {bool scrub = false}) async => asked.add('seek ${position.inMinutes}');
}

final _ref = Provider<Ref>((ref) => ref);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final film = FakeVideo.movie(itemId: 'film', title: 'Film', folder: '/films/Film', baseName: 'Film');
  final servers = FakeSubtitleServers([film]);

  late ProviderContainer container;
  late List<(String, List<Object?>)> told;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    told = [];
    for (final call in ['open', 'pause', 'setAudioTrack', 'setSubtitleTrack', 'sendPlayableModel']) {
      messenger.setMockDecodedMessageHandler<Object?>(
        BasicMessageChannel<Object?>('$_channel$call', VideoPlayerApi.pigeonChannelCodec),
        (message) async {
          told.add((call, message as List<Object?>? ?? const []));
          return <Object?>[true];
        },
      );
    }
  });

  Future<PlaybackModel> app({bool inAGroup = false}) async {
    container = ProviderContainer(
      overrides: [
        ...servers.overrides(),
        sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
        videoPlayerProvider.overrideWith(_Notifier.new),
        syncPlayProvider.overrideWith(() => FixedSyncPlay(inAGroup ? inGroup() : SyncPlayState())),
      ],
    );
    addTearDown(container.dispose);
    return playingFrom(container.read(_ref), servers, film, null);
  }

  test('a track picked from elsewhere reaches the player; the pick after a load is its own', () async {
    final model = await app();
    final player = NativePlayer();
    await player.setAudioTrack(null, model);
    await player.setSubtitleTrack(null, model);
    expect(told, isEmpty);

    final audio = AudioStreamModel.no(index: 2);
    expect(await player.setAudioTrack(audio, model), 2);
    expect(await player.setSubtitleTrack(SubStreamModel.no(), model), -1);
    expect([for (final (call, given) in told) (call, given.single)], [('setAudioTrack', 2), ('setSubtitleTrack', -1)]);
  });

  test('the app does not turn its subtitle off to draw it itself', () async {
    final model = await app();
    container.read(playBackModel.notifier).state = model;
    final wrapper = container.read(videoPlayerProvider)..debugPlayer = NativePlayer();
    await wrapper.setNativeSubtitlesHidden(true);
    expect(told, isEmpty);
  });

  test('a subtitle of a conversion goes with its file, or without one', () async {
    final model = await app();
    SubStreamModel sub(int index, String url) => SubStreamModel.no().copyWith(index: index, url: () => url);
    final conversion = TranscodePlaybackModel(
      item: model.item,
      media: const Media(url: 'film.m3u8'),
      playbackInfo: null,
      mediaStreams: MediaStreamsModel(
        versionStreams: [
          VersionStreamModel(
            name: '',
            index: 0,
            id: 'film',
            defaultAudioStreamIndex: null,
            defaultSubStreamIndex: null,
            videoStreams: const [],
            audioStreams: const [],
            subStreams: [
              sub(3, 'https://media.example/jellyfin/Videos/a/b/Subtitles/3/0/Stream.srt?key=1'),
              sub(4, 'https://media.example/jellyfin'),
            ],
          ),
        ],
      ),
    );
    await NativePlayer().sendPlaybackDataToNative(null, conversion, Duration.zero);
    final data = told.single.$2.single! as PlayableData;
    expect([for (final sub in data.subtitleTracks) sub.url], ['', contains('Stream.srt'), null]);
  });

  group('waiting for film', () {
    PlaybackState says({bool playing = false, bool buffering = false, required bool toPlay}) => PlaybackState(
      position: 60000,
      buffered: 60000,
      duration: 7200000,
      playing: playing,
      buffering: buffering,
      completed: false,
      failed: false,
      playWhenReady: toPlay,
    );

    test('it is still playing, so a pause from elsewhere is one', () async {
      final player = NativePlayer();
      await player.loadVideo('film', true);
      player.onPlaybackStateChanged(says(playing: true, toPlay: true));
      player.onPlaybackStateChanged(says(buffering: true, toPlay: true));
      expect((player.lastState.playing, player.lastState.buffering), (true, true));
      player.onPlaybackStateChanged(says(buffering: true, toPlay: false));
      expect(player.lastState.playing, isFalse);
    });

    test('opening is not playing yet', () async {
      final player = NativePlayer();
      await player.loadVideo('film', true);
      player.onPlaybackStateChanged(says(buffering: true, toPlay: true));
      expect(player.lastState.playing, isFalse);
    });
  });

  group('a skip on its own screen', () {
    Future<List<String>> skip({required bool inAGroup, bool playing = true, bool readAsPaused = false}) async {
      await app(inAGroup: inAGroup);
      final notifier = container.read(videoPlayerProvider.notifier) as _Notifier;
      await notifier.init();
      container.read(mediaPlaybackProvider.notifier).update(
        (state) => state.copyWith(playing: playing, position: const Duration(minutes: 10)),
      );
      notifier.wrapper.states.add(
        PlayerState(
          playing: playing && !readAsPaused,
          buffering: true,
          position: const Duration(minutes: 20),
          changeSource: PlaybackChangeSource.user,
        ),
      );
      await pumpEventQueue();
      return notifier.asked;
    }

    test('takes the group along and does not pause it', () async {
      expect(await skip(inAGroup: true, readAsPaused: true), ['seek 20']);
      expect(await skip(inAGroup: true), ['seek 20']);
    });

    test('alone it is there already, and is not sent there again', () async {
      expect(await skip(inAGroup: false), isEmpty);
      expect(await skip(inAGroup: false, playing: false), ['seek 20']);
    });
  });

  test('the server is asked for what the player chosen takes', () async {
    leanBackMode = true;
    addTearDown(() => leanBackMode = false);
    await app();
    String? segments() => container.read(videoProfileProvider).transcodingProfiles!.single.container;
    expect(segments(), 'mp4');
    final settings = container.read(videoPlayerSettingsProvider.notifier);
    settings.state = settings.state.copyWith(playerOptions: PlayerOptions.nativePlayer);
    expect(segments(), 'ts');
  });
}
