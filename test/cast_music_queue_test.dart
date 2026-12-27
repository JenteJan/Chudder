// Music and a device cast to: it plays there, song after song, each its own,
// and comes back to this device with the rest of its queue.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:chopper/chopper.dart' show Response;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/playback_queue_state.dart';
import 'package:chudder/models/settings/subtitle_settings_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/models/syncing/sync_settings_model.dart';
import 'package:chudder/models/video_stream_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/base_player.dart';
import 'package:chudder/wrappers/players/jellyfin_session_player.dart';
import 'package:chudder/wrappers/players/jellyfin_session_target.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';
import 'package:chudder/wrappers/players/player_states.dart';

AudioModel _song(String id) => AudioModel.fromBaseDto(BaseItemDto(id: id, name: id, type: BaseItemKind.audio), null);

final _songs = ['a', 'b', 'c'].map(_song).toList();

class _Model extends DirectPlaybackModel {
  _Model(ItemBaseModel item, PlaybackQueueState queue)
    : super(
        item: item,
        media: Media(url: item.id),
        mediaStreams: MediaStreamsModel(versionStreams: const []),
        playbackQueue: queue,
      );

  @override
  _Model updatePlaybackQueue(PlaybackQueueState newQueue) => _Model(item, newQueue);

  @override
  Future<PlaybackModel?> playbackStarted(Duration position, Ref ref) async => null;
  @override
  Future<PlaybackModel?> updatePlaybackPosition(Duration position, bool isPlaying, Ref ref) async => null;
  @override
  Future<PlaybackModel?> playbackStopped(Duration position, Duration? totalDuration, Ref ref) async => null;
}

class _Helper extends PlaybackModelHelper {
  _Helper({required super.ref});

  @override
  Future<PlaybackModel?> createPlaybackModel(
    BuildContext? context,
    ItemBaseModel? item, {
    PlaybackModel? oldModel,
    List<ItemBaseModel>? libraryQueue,
    PlaybackQueueSource? queueSource,
    bool showPlaybackOptions = false,
    PlaybackType? forcedPlaybackType,
    Duration? startPosition,
    bool itemIsFresh = false,
    bool preferDownloaded = false,
    bool startAheadOfFullItem = false,
    bool openLiveStream = true,
  }) async => _Model(item!, const PlaybackQueueState());
}

class _NoService implements JellyService {
  @override
  dynamic noSuchMethod(Invocation invocation) => switch (invocation.memberName) {
    #audioItemIdLyricsGet => Future.value(Response<LyricDto?>(http.Response('', 404), null)),
    _ => super.noSuchMethod(invocation),
  };
}

class _NoApi extends JellyApi {
  @override
  JellyService build() => _NoService();
}

class _NoDownloads extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _NoDownloads() : super(SyncSettingsModel());

  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

String _songOf(String url) => Uri.parse(url).pathSegments.reversed.elementAtOrNull(1) ?? url;

/// mpv's list of songs, and nothing that sounds.
class _Mpv extends LibMPV {
  final playlist = <String>[];
  final _states = StreamController<PlayerState>.broadcast();

  @override
  bool get hasLivePlayer => true;

  void _say({bool? playing}) => _states.add(lastState = lastState.update(playing: playing));

  @override
  Stream<PlayerState> get stateStream => _states.stream;
  @override
  Future<void> init(VideoPlayerSettingsModel settings) async {}
  @override
  Future<void> dispose() async {}
  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async {
    playlist
      ..clear()
      ..add(_songOf(url));
    lastState = lastState.update(position: startPosition, completed: false);
    _say(playing: play);
  }

  @override
  Future<void> play() async => _say(playing: true);
  @override
  Future<void> pause() async => _say(playing: false);
  @override
  Future<void> stop() async => _say(playing: false);
  @override
  Future<void> seek(Duration position) async => lastState = lastState.update(position: position);
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> addToPlaylist(String url) async => playlist.add(_songOf(url));
  @override
  Future<void> removeFromPlaylist(int index) async => playlist.removeAt(index);
  @override
  Future<void> applyReplayGainForItem(ItemBaseModel? item) async {}
  @override
  Future<int> setAudioTrack(AudioStreamModel? model, PlaybackModel playbackModel) async => -1;
  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async => -1;
  @override
  void applySubtitleSettings(SubtitleSettingsModel settings) {}
}

/// Plays the films, and no list of songs: Android's own player.
class _FilmPlayer extends BasePlayer {
  bool playing = false;

  @override
  Stream<PlayerState> get stateStream => const Stream.empty();
  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async => playing = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Link implements JellyfinSessionLink {
  final plays = <(String, Duration)>[];
  final commands = <String>[];
  final _updates = StreamController<SessionInfoDto?>.broadcast();

  /// The app there says it is [seconds] into [song], of a hundred.
  void at(String? song, int seconds) => _updates.add(
    SessionInfoDto(
      id: 's',
      deviceId: 'pc',
      nowPlayingItem: song == null ? null : BaseItemDto(id: song, runTimeTicks: 100 * 10000000),
      playState: PlayerStateInfo(positionTicks: seconds * 10000000, isPaused: false),
    ),
  );

  @override
  Stream<SessionInfoDto?> get updates => _updates.stream;
  @override
  Future<void> play({
    required List<String> itemIds,
    int startIndex = 0,
    Duration startPosition = Duration.zero,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) async => plays.add((itemIds.join(','), startPosition));
  @override
  Future<void> playstate(PlaystateCommand command, {Duration? seekTo}) async => commands.add(command.value!);
  @override
  Future<void> command(GeneralCommandType command, [Map<String, String> arguments = const {}]) async {}
  @override
  Future<void> close() async {}
}

class _Wrapper extends MediaControlsWrapper {
  _Wrapper({required super.ref, required this.films});
  final BasePlayer films;
  final music = <_Mpv>[];

  @override
  Future<void> init() => setup(films);
  @override
  BasePlayer newLocalPlayer() => films;
  @override
  LibMPV newMusicPlayer() {
    music.add(_Mpv());
    return music.last;
  }
}

class _Notifier extends VideoPlayerNotifier {
  _Notifier(super.ref, BasePlayer films) {
    state = _Wrapper(ref: ref, films: films);
  }
  @override
  Future<void> init() => state.init();
}

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 30));

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  binding.defaultBinaryMessenger.setMockMessageHandler(
    'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
    (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
  );
  MediaControlsWrapper.useSystemMediaSession = false;

  late ProviderContainer container;
  late _Wrapper wrapper;
  late _Link link;

  Future<void> start({BasePlayer? films}) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    SharedPreferences.setMockInitialValues({});
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
        serverUrlProvider.overrideWith((ref) => 'http://server'),
        jellyApiProvider.overrideWith(_NoApi.new),
        syncProvider.overrideWith((ref) => _NoDownloads()),
        videoPlayerProvider.overrideWith((ref) => _Notifier(ref, films ?? _Mpv())),
        playbackModelHelper.overrideWith((ref) => _Helper(ref: ref)),
      ],
    );
    addTearDown(() {
      container.dispose();
      debugDefaultTargetPlatformOverride = null;
    });
    wrapper = container.read(videoPlayerProvider) as _Wrapper;
    await wrapper.init();
  }

  Future<void> cast() async {
    link = _Link();
    await wrapper.startCasting(
      JellyfinSessionPlayer(
        link,
        const JellyfinSessionTarget(
          sessionId: 's',
          deviceId: 'pc',
          deviceName: 'PC',
          client: 'Chudder',
          playableMediaTypes: {'Video', 'Audio'},
        ),
        onSessionEnded: () {},
      ),
    );
    await _settle();
  }

  Future<void> playAlbum({Duration at = Duration.zero}) async {
    await container
        .read(videoPlayerProvider.notifier)
        .loadAudioPlaybackItem(_Model(_songs.first, const PlaybackQueueState()), _songs, 0, at);
    await _settle();
  }

  String? playing() => container.read(playBackModel)?.item.id;

  test('an album started while casting plays there, and stopping it leaves the cast connected', () async {
    await start();
    await cast();
    await playAlbum();
    expect(link.plays, [('a', Duration.zero)]);
    expect(wrapper.isCasting, isTrue);
    expect(wrapper.music, isEmpty, reason: 'nothing sounds here');

    await wrapper.stop();
    expect(wrapper.isCasting, isTrue);
    await wrapper.stopCasting();
    expect(wrapper.isCasting, isFalse);
  });

  test('the next song, picked or at the end of one, is sent as that song', () async {
    await start();
    await playAlbum();
    expect(wrapper.music.single.playlist, ['a', 'b', 'c'], reason: 'mpv has them all lined up');
    await cast();
    expect(link.plays.map((play) => play.$1), ['a']);
    link.at('a', 10);
    await _settle();

    await wrapper.skipToNext();
    await _settle();
    expect(playing(), 'b');
    expect(link.plays.map((play) => play.$1), ['a', 'b']);

    link.at('b', 99);
    await _settle();
    link.at(null, 0);
    await _settle();
    expect(playing(), 'c');
    expect(link.plays.map((play) => play.$1), ['a', 'b', 'c']);
  });

  test('back on this device the rest of the queue is lined up again', () async {
    await start();
    await playAlbum();
    await cast();
    await wrapper.skipToNext();
    await _settle();
    await wrapper.stopCasting();
    await _settle();
    expect(playing(), 'b');
    expect(wrapper.music.single.playlist, ['b', 'c']);
  });

  test('music begun there comes back to a player that has a queue, the film player kept for films', () async {
    final films = _FilmPlayer();
    await start(films: films);
    await cast();
    await playAlbum();
    await wrapper.stopCasting();
    await _settle();
    expect(wrapper.music.single.playlist, ['a', 'b', 'c']);
    expect(films.playing, isFalse);
  });

  test('songs queued with nothing playing start there', () async {
    await start();
    await cast();
    await wrapper.addToTemporaryQueue(_songs);
    await _settle();
    expect(playing(), 'a');
    expect(link.plays.map((play) => play.$1), ['a']);
    await wrapper.skipToNext();
    await _settle();
    expect(link.plays.map((play) => play.$1), ['a', 'b']);
  });

  test('a film after music there ends as a film', () async {
    await start();
    await cast();
    await playAlbum();
    final film = _Model(
      ItemBaseModel.fromBaseDto(const BaseItemDto(id: 'film', name: 'film', type: BaseItemKind.movie), null),
      const PlaybackQueueState(),
    );
    container.read(playBackModel.notifier).state = film;
    await wrapper.loadVideo(film, Duration.zero, true);
    link.at('film', 99);
    await _settle();
    link.at(null, 0);
    await _settle();
    expect(playing(), isNull, reason: 'nothing follows it: stopped');
    expect(link.plays.map((play) => play.$1), ['a', 'film']);
  });

  test('a song that comes from another device goes on where it was', () async {
    await start();
    await playAlbum(at: const Duration(minutes: 2));
    expect(wrapper.music.single.lastState.position, const Duration(minutes: 2));
  });
}
