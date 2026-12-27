// Tracks picked on the television itself are the ones shown here, and the
// subtitle list is read again while casting as it is without: the track that
// is on keeps its own file, whatever its number becomes.

import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import 'helpers/fake_subtitle_player.dart';
import 'helpers/fake_subtitle_servers.dart';
import 'syncplay_sim/sim_world.dart';

class _CastingWrapper extends FakePlayerWrapper {
  _CastingWrapper({required super.ref});

  final relisted = <(int?, int?)>[];

  @override
  bool get isCasting => true;

  @override
  void subtitlesRelisted({int? from, int? to}) => relisted.add((from, to));
}

class _CastingPlayer extends VideoPlayerNotifier {
  _CastingPlayer(super.ref) {
    state = _CastingWrapper(ref: ref);
  }
}

AudioStreamModel _audio(int index) => AudioStreamModel(
  displayTitle: '$index',
  name: '',
  codec: 'aac',
  isDefault: false,
  isExternal: false,
  index: index,
  language: 'eng',
  channelLayout: 'stereo',
  sampleRate: null,
  channels: null,
  bitRate: null,
  bitDepth: null,
  profile: null,
  spatialFormat: null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('what a device says it plays', () {
    late ReportedTracks tracks;
    late List<int?> shown;
    var takes = true;

    void says(int subtitle) =>
        tracks.reported((itemId: 'film', mediaSourceId: null, audio: 1, subtitle: subtitle));

    setUp(() {
      takes = true;
      shown = [];
      tracks = ReportedTracks()
        ..onReported = (tracks) {
          if (takes) shown.add(tracks.subtitle);
          return takes;
        };
    });

    test('is handed on once, and again when it changes there', () {
      says(3);
      says(3);
      says(-1);
      expect(shown, [3, -1]);
    });

    test('is handed on later when it could not be shown yet', () {
      takes = false;
      says(3);
      takes = true;
      says(3);
      expect(shown, [3]);
    });

    test('from before a pick made here does not undo that pick, however late', () {
      fakeAsync((async) {
        says(3);
        tracks.sent();
        async.elapse(const Duration(seconds: 1));
        says(3);
        async.elapse(const Duration(minutes: 1));
        says(3);
        expect(shown, [3], reason: 'a paused player says the old one for long');
        says(5);
        says(3);
        expect(shown, [3, 5, 3], reason: 'picked back there after that');
      });
    });

    test('just after a pick made here is not taken, though it was not heard before', () {
      fakeAsync((async) {
        tracks.sent();
        async.elapse(const Duration(seconds: 2));
        says(3);
        expect(shown, isEmpty);
        async.elapse(ReportedTracks.hold);
        says(5);
        expect(shown, [5]);
      });
    });
  });

  test('a track picked on the television is ticked here', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    MediaControlsWrapper.useSystemMediaSession = false;
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    FakeAsync(initialTime: DateTime.utc(2026, 12, 27)).run((async) {
      final world = SimWorld(Random(1), prefs);
      final phone = SimMember(world, 'phone', Link.lan, prefs);
      final cast = phone.container.read(castProvider.notifier);
      final item = phone.firstEpisodes.first;
      phone.container.read(playBackModel.notifier).state = DirectPlaybackModel(
        item: item,
        media: const Media(url: 'film'),
        mediaStreams: MediaStreamsModel(
          defaultAudioStreamIndex: 1,
          defaultSubStreamIndex: 3,
          versionStreams: [
            VersionStreamModel(
              name: '',
              index: 0,
              id: 'source',
              defaultAudioStreamIndex: 1,
              defaultSubStreamIndex: 3,
              videoStreams: const [],
              audioStreams: [_audio(1), _audio(2)],
              subStreams: [SubStreamModel.no().copyWith(index: 3), SubStreamModel.no().copyWith(index: 4)],
            ),
          ],
        ),
      );
      (int?, int?) ticked() {
        final streams = phone.container.read(playBackModel)!.mediaStreams!;
        return (streams.defaultAudioStreamIndex, streams.defaultSubStreamIndex);
      }

      bool says(int? audio, int? subtitle, {String? itemId, String? source}) =>
          cast.showReportedTracks((itemId: itemId ?? item.id, mediaSourceId: source, audio: audio, subtitle: subtitle));

      expect(says(2, 4, source: 'source'), isTrue);
      expect(ticked(), (2, 4));
      expect(says(1, null), isTrue);
      expect(ticked(), (1, 4), reason: 'not said is not off');
      expect(says(null, -1), isTrue);
      expect(ticked(), (1, -1));
      says(9, 9);
      expect(ticked(), (1, -1), reason: 'no such tracks here');
      expect(says(2, 4, itemId: 'other'), isFalse);
      expect(says(2, 4, source: 'another version'), isFalse);
      expect(ticked(), (1, -1));
      world.server.close();
    });
    debugDefaultTargetPlatformOverride = null;
  });

  test('a file more, and one less: the track that is on stays the same file, on the television too', () async {
    final film = FakeVideo.movie(itemId: 'film', title: 'Film', folder: '/films/Film', baseName: 'Film');
    final servers = FakeSubtitleServers([film]);
    servers.addSubtitle(film, 'en.srt', 'one');
    final on = servers.addSubtitle(film, 'nl.srt', 'two');
    final container = ProviderContainer(
      overrides: await playerOverrides(servers, film, on, player: _CastingPlayer.new),
    );
    addTearDown(container.dispose);
    final helper = container.read(playbackModelHelper);
    PlaybackModel playing() => container.read(playBackModel)!;
    String? path() => playing().mediaStreams?.currentSubStream?.path;
    int index() => playing().mediaStreams!.defaultSubStreamIndex!;
    final before = index();

    // Dropped next to the film by another tool, and listed before it.
    final other = servers.addSubtitle(film, 'de.srt', 'three', listed: false);
    film.jellyfinLists.insert(0, other);
    expect(await helper.refreshSubtitleStreams(playing()), hasLength(1));
    expect(index(), before + 1);
    expect(path(), on);

    film.jellyfinLists.remove(other);
    expect(await helper.awaitSubtitleDeletion(playing(), 1, deletedPath: other, retryDelay: Duration.zero), isTrue);
    expect(index(), before);
    expect(path(), on);
    expect((container.read(videoPlayerProvider) as _CastingWrapper).relisted, [
      (before, before + 1),
      (before + 1, before),
    ]);
  });
}
