// Track switches on a stream from the server. On a transcode each one is a
// load: the picks of a quick run of presses must end where the last press
// left them, with one load, and a switch must not depend on the picker that
// asked for it still being open.

import 'dart:async';

import 'package:chopper/chopper.dart' as chopper;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/fake/fake_jellyfin_open_api.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/track_selection.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/mpv_start_tracks.dart';

import 'helpers/fake_subtitle_player.dart';
import 'helpers/fake_subtitle_servers.dart';

const _start = '/videos/film/master.m3u8?tag=start';

/// The film with two audio tracks (1 English, 2 Dutch) and two subtitles
/// inside it (3 English, 4 Dutch).
MediaSourceInfo _source({String? transcodingUrl, bool asFiles = false}) => MediaSourceInfo(
      id: 'source-film',
      path: '/films/Film/Film.mkv',
      name: 'Film',
      supportsTranscoding: transcodingUrl != null,
      transcodingUrl: transcodingUrl,
      mediaStreams: [
        const MediaStream(type: MediaStreamType.video, index: 0, codec: 'h264', isExternal: false),
        const MediaStream(
            type: MediaStreamType.audio, index: 1, codec: 'ac3', language: 'eng', displayTitle: 'English', isExternal: false),
        const MediaStream(
            type: MediaStreamType.audio, index: 2, codec: 'aac', language: 'nld', displayTitle: 'Dutch', isExternal: false),
        MediaStream(
            type: MediaStreamType.subtitle,
            index: 3,
            codec: 'subrip',
            language: 'eng',
            displayTitle: 'English',
            deliveryUrl: asFiles ? '/subs/3.srt' : null,
            isExternal: false),
        MediaStream(
            type: MediaStreamType.subtitle,
            index: 4,
            codec: 'subrip',
            language: 'nld',
            displayTitle: 'Dutch',
            deliveryUrl: asFiles ? '/subs/4.srt' : null,
            isExternal: false),
      ],
    );

/// The film playing as a transcode from [url], English sound with English
/// subtitles on.
TranscodePlaybackModel _transcode(Ref ref, {String url = _start, int audio = 1, int subtitle = 3, bool asFiles = false}) {
  final streams = MediaStreamsModel.fromMediaStreamsList([_source(asFiles: asFiles)], ref, mediaSourceId: 'source-film')
      .copyWith(defaultAudioStreamIndex: audio, defaultSubStreamIndex: subtitle);
  return TranscodePlaybackModel(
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
    media: Media(url: url),
    playbackInfo: null,
    mediaStreams: streams,
  );
}

/// Answers every PlaybackInfo with a transcode that names the tracks it was
/// asked for; held until the test lets it go when [hold] is set.
class _Jellyfin extends FakeJellyfinOpenApi {
  final List<PlaybackInfoDto> asked = [];
  final List<Completer<void>> waiting = [];
  bool hold = false;

  /// Text subtitles go beside the stream, which is the same with or without.
  bool asFiles = false;

  @override
  Future<chopper.Response<PlaybackInfoResponse>> itemsItemIdPlaybackInfoPost({
    required String? itemId,
    String? userId,
    int? maxStreamingBitrate,
    int? startTimeTicks,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    int? maxAudioChannels,
    String? mediaSourceId,
    String? liveStreamId,
    bool? autoOpenLiveStream,
    bool? enableDirectPlay,
    bool? enableDirectStream,
    bool? enableTranscoding,
    bool? allowVideoStreamCopy,
    bool? allowAudioStreamCopy,
    required PlaybackInfoDto? body,
  }) async {
    final n = asked.length;
    asked.add(body!);
    if (hold) {
      final gate = Completer<void>();
      waiting.add(gate);
      await gate.future;
    }
    final url = '/videos/film/master.m3u8?tag=$n&audio=${body.audioStreamIndex}'
        '${asFiles ? '' : '&sub=${body.subtitleStreamIndex}'}';
    return chopper.Response(
      http.Response('', 200),
      PlaybackInfoResponse(mediaSources: [_source(transcodingUrl: url, asFiles: asFiles)], playSessionId: 'session-$n'),
    );
  }
}

/// mpv as it was on a transcode: a pick of a track (not "off") sat waiting
/// for the track to turn up while [hold] is set.
class _Picks extends FakePlayerWrapper {
  _Picks({required super.ref});
  final List<String> made = [];
  Completer<void>? hold;
  bool casting = false;

  @override
  PlayerOptions? backend;

  @override
  bool get isCasting => casting;

  Future<void> _wait(int index) async {
    final gate = hold;
    if (index != -1 && gate != null) await gate.future;
  }

  /// A switch's load plays on; nothing here to play.
  @override
  Future<void> play() async {}

  @override
  Future<int> setAudioTrack(AudioStreamModel? model, PlaybackModel playbackModel) async {
    made.add('audio ${model?.index}');
    await _wait(model?.index ?? -1);
    return model?.index ?? -1;
  }

  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async {
    made.add('subtitle ${model?.index}');
    await _wait(model?.index ?? -1);
    return model?.index ?? -1;
  }
}

/// Records what it was told to load and plays it at once.
class _Player extends VideoPlayerNotifier {
  _Player(super.ref) {
    state = _Picks(ref: ref);
  }

  final List<String> loads = [];

  _Picks get picks => state as _Picks;

  @override
  Future<bool> loadPlaybackItem(
    PlaybackModel model,
    Duration startPosition, {
    bool waitForSyncPlayCommand = true,
    bool openFullScreen = false,
    void Function()? onOpened,
    bool goesOn = false,
    bool previousFinished = false,
    bool recovering = false,
  }) async {
    recovery.beginLoad(model.item.id, recovering: recovering);
    loads.add(model.media?.url ?? '');
    ref.read(playBackModel.notifier).update((_) => model);
    return true;
  }
}

final _ref = Provider<Ref>((ref) => ref);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Jellyfin jellyfin;
  late ProviderContainer container;
  late _Player player;

  setUp(() async {
    TrackSwitcher.settle = const Duration(milliseconds: 20);
    SharedPreferences.setMockInitialValues({});
    jellyfin = _Jellyfin();
    container = ProviderContainer(
      overrides: [
        userProvider.overrideWith(() => FakeSignedIn(admin: true)),
        jellyApiProvider.overrideWith(() => FakeJellyApi(jellyfin)),
        serverUrlProvider.overrideWith((ref) => fakeJellyfinUrl),
        sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
        isSyncPlayActiveProvider.overrideWithValue(false),
        videoPlayerProvider.overrideWith(_Player.new),
        playBackModel.overrideWith((ref) => _transcode(ref)),
      ],
    );
    player = container.read(videoPlayerProvider.notifier) as _Player;
    // Playing, as a switch's load leaves it.
    container.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(playing: true));
  });

  tearDown(() {
    final gate = player.picks.hold;
    if (gate != null && !gate.isCompleted) gate.complete();
    for (final gate in jellyfin.waiting) {
      if (!gate.isCompleted) gate.complete();
    }
    container.dispose();
  });

  PlaybackModel playing() => container.read(playBackModel)!;

  /// Lets real time pass until [done] holds, answering any held question.
  Future<void> until(bool Function() done, {bool answer = false}) async {
    for (var i = 0; i < 200 && !done(); i++) {
      if (answer) {
        for (final gate in jellyfin.waiting) {
          if (!gate.isCompleted) gate.complete();
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  /// Lets everything still running finish: held picks go, every question is
  /// answered, and the switch has nothing left asked for.
  Future<void> settleAll() async {
    final gate = player.picks.hold;
    if (gate != null && !gate.isCompleted) gate.complete();
    for (var i = 0; i < 3; i++) {
      await until(() => false, answer: true);
    }
  }

  AudioStreamModel audio(int index) => playing().audioStreams!.firstWhere((s) => s.index == index);
  SubStreamModel subtitle(int index) => playing().subStreams!.firstWhere((s) => s.index == index);

  test('three quick presses of the subtitle key on a transcode end off, with one load', () async {
    player.picks.hold = Completer<void>();
    jellyfin.hold = true;
    final read = container.read;

    // Off: the stream is asked for once the presses stop for a moment.
    var lastOn = toggleSubtitles(read)!.lastOn;
    await until(() => jellyfin.asked.isNotEmpty);
    expect(jellyfin.asked, hasLength(1));

    // On and off again while that question is out.
    lastOn = toggleSubtitles(read, lastOn: lastOn)!.lastOn;
    lastOn = toggleSubtitles(read, lastOn: lastOn)!.lastOn;
    expect(pickedSubtitleIndex(playing(), read(trackSwitchProvider)), -1, reason: 'the key sees the last press');

    await settleAll();

    expect(playing().mediaStreams?.defaultSubStreamIndex, -1);
    expect(player.loads, hasLength(1), reason: 'one load for the run of presses');
    expect(player.loads.single, contains('sub=-1'));
    expect(jellyfin.asked.map((body) => body.subtitleStreamIndex), [-1]);
    expect(read(trackSwitchProvider).subtitle, isNull, reason: 'nothing left asked for');
  });

  test('presses that come back to what plays load nothing more', () async {
    jellyfin.hold = true;
    final read = container.read;
    var lastOn = toggleSubtitles(read)!.lastOn; // off
    lastOn = toggleSubtitles(read, lastOn: lastOn)!.lastOn; // on again, before the server is asked
    await settleAll();

    expect(playing().mediaStreams?.defaultSubStreamIndex, 3);
    expect(player.loads, isEmpty);
    expect(jellyfin.asked, isEmpty);
  });

  test('an audio pick on a transcode is ticked at once and loads the stream with it', () async {
    player.picks.hold = Completer<void>();
    final read = container.read;
    final done = selectAudioTrack(read, audio(2));

    // What the picker ticks while the player is still at it.
    expect(pickedAudioIndex(playing(), read(trackSwitchProvider)), 2);

    player.picks.hold!.complete();
    await done;

    expect(jellyfin.asked.single.audioStreamIndex, 2);
    expect(player.loads.single, contains('audio=2'));
    expect(playing().mediaStreams?.defaultAudioStreamIndex, 2);
    expect(pickedAudioIndex(playing(), read(trackSwitchProvider)), 2);
  });

  test('a text subtitle beside a conversion goes on and off without a load', () async {
    jellyfin.asFiles = true;
    player.picks.backend = PlayerOptions.libMPV;
    const url = '/videos/film/master.m3u8?tag=start&audio=1';
    container.read(playBackModel.notifier).state = _transcode(container.read(_ref), url: url, asFiles: true);
    await selectSubtitleTrack(container.read, SubStreamModel.no());
    await selectSubtitleTrack(container.read, subtitle(4));
    expect(jellyfin.asked.map((body) => body.subtitleStreamIndex), [-1, 4]);
    expect(player.loads, isEmpty);
    expect(playing().media?.url, url, reason: 'the session the server knows the stream by');
    expect(playing().mediaStreams?.defaultSubStreamIndex, 4);

    // Another sound is another stream.
    await selectAudioTrack(container.read, audio(2));
    expect(player.loads, hasLength(1));
    expect(playing().mediaStreams?.defaultSubStreamIndex, 4);
  });

  test('while casting the device hears of an audio pick, also where this one would convert', () async {
    player.picks.casting = true;
    await selectAudioTrack(container.read, audio(2));
    expect(player.picks.made, ['audio 2']);
    expect(playing().mediaStreams?.defaultAudioStreamIndex, 2);
    expect(player.loads, isEmpty, reason: 'the device makes its own stream');
  });

  test('a pick made while another stream loads goes to that stream', () async {
    TrackSwitcher.settle = const Duration(milliseconds: 200);
    final done = selectSubtitleTrack(container.read, subtitle(4));
    // Ticked on what plays at once: a transcode's pick does not wait on the player.
    await until(() => playing().mediaStreams?.defaultSubStreamIndex == 4);
    // A quality switch, from the model it read before the pick, loads another
    // stream without it while the switch waits to ask the server.
    await player.loadPlaybackItem(_transcode(container.read(_ref), url: '/videos/film/master.m3u8?tag=quality'), Duration.zero);
    await done;

    expect(playing().mediaStreams?.defaultSubStreamIndex, 4, reason: 'made again on the new stream');
    expect(player.loads.last, contains('sub=4'));
    expect(jellyfin.asked.single.subtitleStreamIndex, 4);
  });

  test('a model written over the pick on the same stream gets the pick again', () async {
    TrackSwitcher.settle = const Duration(milliseconds: 200);
    final done = selectAudioTrack(container.read, audio(2));
    await until(() => playing().mediaStreams?.defaultAudioStreamIndex == 2);
    // Something that read the model before the pick writes it back.
    container.read(playBackModel.notifier).update((_) => _transcode(container.read(_ref)));
    await done;

    expect(playing().mediaStreams?.defaultAudioStreamIndex, 2);
    expect(jellyfin.asked.single.audioStreamIndex, 2);
  });

  test('on direct play, a pick the player finishes after another load is not written back over it', () async {
    final ref = container.read(_ref);
    final first = _transcode(ref);
    container.read(playBackModel.notifier).update(
        (_) => DirectPlaybackModel(item: first.item, media: const Media(url: 'film-a'), mediaStreams: first.mediaStreams));
    player.picks.hold = Completer<void>();
    final urls = <String?>[];
    container.listen(playBackModel, (_, next) => urls.add(next?.media?.url), fireImmediately: false);

    final done = selectSubtitleTrack(container.read, subtitle(4));
    await until(() => player.picks.made.isNotEmpty);
    await player.loadPlaybackItem(
        DirectPlaybackModel(item: first.item, media: const Media(url: 'film-b'), mediaStreams: first.mediaStreams),
        Duration.zero);
    player.picks.hold!.complete();
    await settleAll();
    await done;

    expect(urls, isNot(contains('film-a')), reason: 'the model the pick began from is not written back');
    expect(playing().mediaStreams?.defaultSubStreamIndex, 4);
    expect(player.picks.made, ['subtitle 4', 'subtitle 4'], reason: 'made again on the new stream');
  });

  test('a subtitle picked again is asked for again, even when it is on', () async {
    await selectSubtitleTrack(container.read, subtitle(3), again: true);
    expect(jellyfin.asked.single.subtitleStreamIndex, 3);
  });

  testWidgets('a pick survives the picker closing while it runs', (tester) async {
    TrackSwitcher.settle = Duration.zero;
    player.picks.hold = Completer<void>();
    final dutch = audio(2);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => selectAudioTrack(ref.read, dutch),
              child: const Text('Dutch'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Dutch'));
    // The picker goes while the player is still at the pick.
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const SizedBox()));

    player.picks.hold!.complete();
    for (var i = 0; i < 10 && player.loads.isEmpty; i++) {
      await tester.pump(const Duration(seconds: 1));
    }

    expect(tester.takeException(), isNull);
    expect(jellyfin.asked.single.audioStreamIndex, 2);
    expect(playing().mediaStreams?.defaultAudioStreamIndex, 2);
  });

  group('a stream that lists the server tracks', () {
    test('a transcode does not: its picks do not wait for a track list', () {
      final ref = container.read(_ref);
      final transcode = _transcode(ref);
      expect(listsServerTracks(transcode), isFalse);
      expect(
        listsServerTracks(
          DirectPlaybackModel(item: transcode.item, media: const Media(url: 'film'), mediaStreams: transcode.mediaStreams),
        ),
        isTrue,
      );
    });
  });

  group('where a switch asks for the stream from', () {
    const loaded = Duration(seconds: 32);

    test('just after a load, a position short of it is the load\'s', () {
      expect(
        reloadPositionFrom(reported: const Duration(milliseconds: 600), loadedAt: loaded, sinceLoad: const Duration(seconds: 1)),
        loaded,
      );
    });

    test('once the stream plays on, its own position', () {
      expect(
        reloadPositionFrom(reported: const Duration(seconds: 33), loadedAt: loaded, sinceLoad: const Duration(seconds: 1)),
        const Duration(seconds: 33),
      );
      expect(
        reloadPositionFrom(reported: const Duration(seconds: 3), loadedAt: loaded, sinceLoad: const Duration(seconds: 40)),
        const Duration(seconds: 3),
      );
    });

    test('after a seek, or with no load, the position as it is', () {
      expect(reloadPositionFrom(reported: const Duration(seconds: 3)), const Duration(seconds: 3));
    });
  });
}
