// A film with more than one version: the version picked on the details page
// is found by its id in the server's answer, and the reports name it.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/providers/shared_provider.dart';

MediaSourceInfo _source(String id, {int? audio, int? sub}) => MediaSourceInfo(
  id: id,
  name: id,
  defaultAudioStreamIndex: audio,
  defaultSubtitleStreamIndex: sub,
  mediaStreams: [
    const MediaStream(type: MediaStreamType.video, index: 0, codec: 'h264', width: 1920, height: 1080),
    const MediaStream(type: MediaStreamType.audio, index: 1, codec: 'aac', language: 'eng'),
    const MediaStream(type: MediaStreamType.audio, index: 2, codec: 'ac3', language: 'dut'),
  ],
);

MovieModel _movie() => MovieModel(
  originalTitle: 'Film',
  premiereDate: DateTime(2000),
  sortName: 'Film',
  status: '',
  name: 'Film',
  id: 'item',
  overview: const OverviewModel(),
  userData: const UserData(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
  canDownload: null,
  canDelete: null,
);

void main() {
  group('sourceFor', () {
    final sources = [_source('a'), _source('b'), _source('c')];

    test('finds the version by its id, wherever it is in the list', () {
      expect(sources.sourceFor('b')?.id, 'b');
      expect(sources.sourceFor('c')?.id, 'c');
    });

    test('the answer for one version holds that version alone', () {
      // The details page picked the third version; the server was asked for
      // it and answered with a list of one. Picking by position read past
      // the end of that list.
      expect([_source('c')].sourceFor('c')?.id, 'c');
    });

    test('no id, or one the answer does not hold, is the first version', () {
      expect(sources.sourceFor(null)?.id, 'a');
      expect(sources.sourceFor('')?.id, 'a');
      expect(sources.sourceFor('gone')?.id, 'a');
    });

    test('nothing to pick from is nothing', () {
      expect(const <MediaSourceInfo>[].sourceFor('a'), isNull);
      expect((null as List<MediaSourceInfo>?).sourceFor('a'), isNull);
    });
  });

  group('fromMediaStreamsList', () {
    late ProviderContainer container;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      container = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWithValue(preferences)]);
      addTearDown(container.dispose);
    });

    MediaStreamsModel build(List<MediaSourceInfo> sources, String? id) =>
        container.read(Provider((ref) => MediaStreamsModel.fromMediaStreamsList(sources, ref, mediaSourceId: id)));

    test('the chosen version is the current one, with its own default tracks', () {
      final streams = build([_source('a', audio: 1, sub: -1), _source('b', audio: 2, sub: 3)], 'b');
      expect(streams.currentVersionStream?.id, 'b');
      expect(streams.versionStreams.length, 2);
      expect(streams.defaultAudioStreamIndex, 2);
      expect(streams.defaultSubStreamIndex, 3);
    });

    test('without an id it is the first version, as before', () {
      final streams = build([_source('a', audio: 1), _source('b', audio: 2)], null);
      expect(streams.versionStreamIndex, isNull);
      expect(streams.currentVersionStream?.id, 'a');
      expect(streams.defaultAudioStreamIndex, 1);
    });
  });

  group('reports', () {
    MediaStreamsModel streams({required int audio, required int sub}) => MediaStreamsModel(
      versionStreamIndex: 1,
      defaultAudioStreamIndex: audio,
      defaultSubStreamIndex: sub,
      versionStreams: [
        VersionStreamModel(
          name: 'a',
          index: 0,
          id: 'a',
          defaultAudioStreamIndex: 1,
          defaultSubStreamIndex: -1,
          videoStreams: const [],
          audioStreams: const [],
          subStreams: const [],
        ),
        VersionStreamModel(
          name: 'b',
          index: 1,
          id: 'b',
          defaultAudioStreamIndex: 2,
          defaultSubStreamIndex: -1,
          videoStreams: const [],
          audioStreams: const [],
          subStreams: const [],
        ),
      ],
    );

    final models = <String, PlaybackModel Function(MediaStreamsModel?)>{
      'direct': (s) => DirectPlaybackModel(
        item: _movie(),
        media: const Media(url: 'x'),
        mediaStreams: s,
        playbackInfo: const PlaybackInfoResponse(playSessionId: 'session'),
      ),
      'transcode': (s) => TranscodePlaybackModel(
        item: _movie(),
        media: const Media(url: 'x'),
        mediaStreams: s,
        playbackInfo: const PlaybackInfoResponse(playSessionId: 'session'),
      ),
    };

    for (final entry in models.entries) {
      test('${entry.key}: every report names the version played and the tracks playing now', () {
        final model = entry.value(streams(audio: 2, sub: 4));
        final start = model.startReport(const Duration(minutes: 1), PlayMethod.directplay);
        final progress = model.progressReport(const Duration(minutes: 2), true, PlayMethod.directplay);
        final stop = model.stopReport(const Duration(minutes: 3), const Duration(hours: 2));

        expect(start.mediaSourceId, 'b');
        expect(progress.mediaSourceId, 'b');
        expect(stop.mediaSourceId, 'b');
        expect(start.itemId, 'item');
        expect(start.playSessionId, 'session');
        expect(start.audioStreamIndex, 2);
        expect(start.subtitleStreamIndex, 4);
        expect(progress.audioStreamIndex, 2);
        expect(progress.subtitleStreamIndex, 4);
      });

      test('${entry.key}: a single version is reported under the item id', () {
        final model = entry.value(null);
        expect(model.mediaSourceId, 'item');
        expect(model.stopReport(Duration.zero, null).mediaSourceId, 'item');
      });
    }
  });
}
