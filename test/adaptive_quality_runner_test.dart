// The app's side of adaptive quality, on a virtual clock: which streams it
// samples at all, and that a step goes through the quality picker's own path.
// The judge itself is proven in adaptive_quality_test.dart.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/providers/adaptive_quality_provider.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/adaptive_quality.dart';
import 'package:chudder/util/bitrate_helper.dart';

const _mbps = 1000000;

EpisodeModel _episode() => EpisodeModel(
  seriesName: 'Show',
  season: 1,
  episode: 2,
  episodeEnd: null,
  name: 'Episode 2',
  id: 'show-1-2',
  overview: const OverviewModel(),
  parentId: 'show',
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: const UserData(),
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
  canDownload: null,
  canDelete: null,
);

Map<Bitrate, bool> _options() => getVideoQualityOptions(
  VideoQualitySettings(maxBitRate: Bitrate.original, videoBitRate: 20 * _mbps, videoCodec: 'h264'),
);

PlaybackModel _direct() => DirectPlaybackModel(
  item: _episode(),
  media: const Media(url: 'episode'),
  bitRateOptions: _options(),
);

PlaybackModel _transcode() => TranscodePlaybackModel(
  item: _episode(),
  media: const Media(url: 'episode'),
  playbackInfo: null,
  bitRateOptions: _options(),
);

class _Connectivity extends ConnectivityStatus {
  _Connectivity(this.value);
  final ConnectionState value;

  @override
  ConnectionState build() => value;
}

/// The quality picker's path, as far as the model goes: the reload itself is
/// the player's.
class _Helper extends PlaybackModelHelper {
  _Helper(Ref ref) : super(ref: ref);

  final switches = <Bitrate>[];

  @override
  Future<PlaybackModel?> switchQuality(Bitrate quality) async {
    switches.add(quality);
    final model = ref.read(playBackModel);
    final next = await model?.setQualityOption(model.bitRateOptions.map((key, _) => MapEntry(key, key == quality)));
    ref.read(playBackModel.notifier).state = next;
    return next;
  }
}

/// mpv on a line that cannot keep up: six seconds of every twenty spent
/// waiting for the network, after the first half minute.
NetworkSampler _slowLine(DateTime start) => (at) async {
  final seconds = at.difference(start).inSeconds;
  final stalled = seconds > 30 && seconds % 20 < 6;
  return NetworkSample(
    at: at,
    stalled: stalled,
    paused: false,
    seeking: false,
    cacheSpeed: 4 * _mbps ~/ 8,
    cachedAhead: stalled ? Duration.zero : const Duration(seconds: 5),
  );
};

late SharedPreferences _preferences;

/// Plays [model] for [length] on the slow line; the switches made.
List<Bitrate> _play(
  PlaybackModel model, {
  ConnectionState connection = ConnectionState.mobile,
  String server = 'http://203.0.113.10:8096',
  bool inGroup = false,
  bool enabled = true,
  Duration length = const Duration(minutes: 3),
}) {
  late List<Bitrate> switches;
  fakeAsync((async) {
    final start = clock.now();
    late _Helper helper;
    final container = ProviderContainer(
      overrides: <Override>[
        sharedPreferencesProvider.overrideWithValue(_preferences),
        connectivityStatusProvider.overrideWith(() => _Connectivity(connection)),
        serverUrlProvider.overrideWith((ref) => server),
        isSyncPlayActiveProvider.overrideWithValue(inGroup),
        networkSamplerProvider.overrideWithValue(_slowLine(start)),
        playbackModelHelper.overrideWith((ref) => helper = _Helper(ref)),
      ],
    );
    container.read(playbackModelHelper);
    if (!enabled) container.read(videoPlayerSettingsProvider.notifier).setAdaptiveQuality(false);
    container.read(adaptiveQualityProvider);
    container.read(playBackModel.notifier).state = model;
    async.elapse(length);
    switches = List.of(helper.switches);
    container.read(playBackModel.notifier).state = null;
    container.dispose();
    async.flushTimers();
  });
  return switches;
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    _preferences = await SharedPreferences.getInstance();
  });

  test('a direct play from a server on the home network is never switched', () {
    expect(_play(_direct(), connection: ConnectionState.wifi, server: 'http://192.168.1.10:8096'), isEmpty);
  });

  test('a direct play over the internet steps down to a transcode', () {
    final switches = _play(_direct());
    expect(switches, isNotEmpty);
    // 70% of the 4 Mbit/s that came in while it stalled.
    expect(switches.first, Bitrate.b1_5Mbps);
  });

  test('on home wifi with a server out on the internet it is remote', () {
    expect(_play(_direct(), connection: ConnectionState.wifi), isNotEmpty);
  });

  test('a transcode steps down wherever the server is', () {
    expect(_play(_transcode(), connection: ConnectionState.wifi, server: 'http://192.168.1.10:8096'), isNotEmpty);
  });

  test('in a SyncPlay group nothing is switched', () {
    expect(_play(_transcode(), inGroup: true), isEmpty);
  });

  test('with the setting off nothing is switched', () {
    expect(_play(_transcode(), enabled: false), isEmpty);
  });

  test('the viewer\'s own pick through the picker is not undone', () {
    fakeAsync((async) {
      final start = clock.now();
      late _Helper helper;
      final container = ProviderContainer(
        overrides: <Override>[
          sharedPreferencesProvider.overrideWithValue(_preferences),
          connectivityStatusProvider.overrideWith(() => _Connectivity(ConnectionState.mobile)),
          serverUrlProvider.overrideWith((ref) => 'http://203.0.113.10:8096'),
          isSyncPlayActiveProvider.overrideWithValue(false),
          networkSamplerProvider.overrideWithValue(_slowLine(start)),
          playbackModelHelper.overrideWith((ref) => helper = _Helper(ref)),
        ],
      );
      container.read(playbackModelHelper);
      container.read(adaptiveQualityProvider);
      container.read(playBackModel.notifier).state = _transcode();
      async.elapse(const Duration(minutes: 2));
      expect(helper.switches, isNotEmpty);
      final stepped = helper.switches.length;

      // The viewer goes back to the original by hand: no more steps up or
      // down are needed to see that it is the new ceiling.
      final model = container.read(playBackModel)!;
      container.read(playBackModel.notifier).state = (model as TranscodePlaybackModel).copyWith(
        bitRateOptions: _options(),
      );
      async.elapse(const Duration(seconds: 2));
      expect(selectedQuality(container.read(playBackModel)!), Bitrate.original);
      expect(helper.switches.length, stepped);
      container.read(playBackModel.notifier).state = null;
      container.dispose();
      async.flushTimers();
    });
  });
}
