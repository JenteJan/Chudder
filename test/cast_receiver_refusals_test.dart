// What the server makes of a film for Jellyfin's receiver can be refused by
// the television, and the cast then goes on with the receiver from Google.
// That took some ten seconds of a dark screen for every such film; a film of
// the same kind now begins with the one that plays it.
import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/cast/desktop/cast_mdns_discovery.dart';
import 'package:chudder/wrappers/players/cast/receiver_refusals.dart';
import 'package:chudder/wrappers/players/player_states.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

RemoteDevice _named(String id) =>
    RemoteDevice.desktopChromecast(CastDeviceInfo(id: id, name: id, host: '10.0.0.1', port: 8009));
final _tv = _named('tv');

class _Wrapper extends MediaControlsWrapper {
  _Wrapper({required super.ref});
  PlayerState now = PlayerState();

  @override
  PlayerState? get lastState => now;
}

class _Player extends VideoPlayerNotifier {
  _Player(super.ref) {
    state = _Wrapper(ref: ref);
  }
}

class _Cast extends CastNotifier {
  _Cast(super.ref) {
    state = const CastState(status: CastConnectionStatus.connected, connectedDeviceId: 'cast:tv', connectedDeviceName: 'TV');
  }
  final connects = <bool>[];

  @override
  Future<void> connect(RemoteDevice device, {bool originals = false}) async => connects.add(originals);

  void gone() => state = const CastState();
}

MediaStreamsModel _streams(String video, String audio) => MediaStreamsModel(
  versionStreamIndex: 0,
  defaultAudioStreamIndex: 1,
  defaultSubStreamIndex: null,
  versionStreams: [
    VersionStreamModel(
      name: '',
      index: 0,
      defaultAudioStreamIndex: 1,
      defaultSubStreamIndex: null,
      videoStreams: [
        VideoStreamModel(
          name: '',
          codec: video,
          isDefault: true,
          isExternal: false,
          index: 0,
          videoDoViTitle: null,
          videoRangeType: null,
          bitRate: null,
          width: 1920,
          height: 1080,
          frameRate: 24,
        ),
      ],
      audioStreams: [
        AudioStreamModel(
          displayTitle: '',
          name: '',
          codec: audio,
          isDefault: true,
          isExternal: false,
          index: 1,
          language: 'eng',
          channelLayout: '5.1',
          sampleRate: null,
          channels: 6,
          bitRate: null,
          bitDepth: null,
          profile: null,
          spatialFormat: null,
        ),
      ],
      subStreams: const [],
    ),
  ],
);

PlaybackModel _film(MediaStreamsModel streams) => DirectPlaybackModel(
  item: MovieModel(
    originalTitle: 'Film',
    premiereDate: DateTime(2008),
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
    mediaStreams: streams,
    canDownload: null,
    canDelete: null,
  ),
  media: const Media(url: 'film'),
  mediaStreams: streams,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late _Cast cast;
  late _Wrapper player;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        videoPlayerProvider.overrideWith(_Player.new),
        castProvider.overrideWith((ref) => cast = _Cast(ref)),
      ],
    );
    addTearDown(container.dispose);
    container.read(castProvider);
    player = container.read(videoPlayerProvider) as _Wrapper;
  });

  void open(String video, String audio) => container
      .read(playBackModel.notifier)
      .update((_) => _film(_streams(video, audio)));

  final playing = PlayerState(playing: true, buffering: false);

  test('a film that did play the other way begins there the next time', () {
    fakeAsync((async) {
      open('hevc', 'dts');
      expect(cast.refusedBefore(_tv), isFalse);
      cast.playAnotherWay(_tv);
      async.elapse(const Duration(seconds: 8));
      expect(cast.connects, [true]);
      expect(cast.refusedBefore(_tv), isFalse, reason: 'it does not play yet');
      player.now = playing;
      async.elapse(const Duration(seconds: 6));
      expect(cast.refusedBefore(_tv), isTrue);
      expect(cast.refusedBefore(_named('b')), isFalse);

      open('h264', 'aac');
      expect(cast.refusedBefore(_tv), isFalse, reason: 'another kind');
      open('hevc', 'dts');
      expect(cast.refusedBefore(_tv), isTrue);
    });
  });

  test('one that did not play the other way either was not the film', () {
    fakeAsync((async) {
      open('hevc', 'dts');
      cast.playAnotherWay(_tv);
      player.now = PlayerState(playing: true, buffering: true);
      async.elapse(const Duration(minutes: 3));
      expect(cast.refusedBefore(_tv), isFalse);

      cast.playAnotherWay(_tv);
      async.elapse(const Duration(seconds: 3));
      cast.gone();
      player.now = playing;
      async.elapse(const Duration(minutes: 3));
      expect(container.read(clientSettingsProvider).castNoWay, isEmpty);
    });
  });

  test('it is found out again after two weeks, or once what is kept is reset', () {
    final then = DateTime(2026, 12, 25);
    final kept = withClock(
      Clock.fixed(then),
      () => {'tv server': then.add(const Duration(days: 1))}.refusing('tv', 'app', 'hevc'),
    );
    withClock(Clock.fixed(then.add(const Duration(days: 13))), () => expect(kept.refuses('tv', 'app', 'hevc'), isTrue));
    withClock(Clock.fixed(then.add(const Duration(days: 15))), () => expect(kept.refuses('tv', 'app', 'hevc'), isFalse));
    expect(kept.withoutRefusalsOf('tv').keys, ['tv server']);
    expect(kept.withoutRefusalsOf('other').length, 2);
    expect(kept.refuses('tv', 'other app', 'hevc'), isFalse);
    expect(kept.refuses('tv', 'app', null), isFalse);
  });
}
