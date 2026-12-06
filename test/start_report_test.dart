// The start report: the position goes in positionTicks and the wall clock in
// the start time, and a start reported before the start seek has landed
// still says where the playback starts.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

void main() {
  group('startReport', () {
    final model = DirectPlaybackModel(
      item: MovieModel(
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
      ),
      media: const Media(url: 'x'),
      playbackInfo: const PlaybackInfoResponse(playSessionId: 'session'),
    );

    test('the position is the position, and the start time is the clock', () {
      final now = DateTime.utc(2026, 12, 5, 20);
      final report = model.startReport(const Duration(minutes: 42), PlayMethod.directplay, now: now);
      expect(report.positionTicks, const Duration(minutes: 42).inMicroseconds * 10);
      expect(report.playbackStartTimeTicks, now.millisecondsSinceEpoch * 10000);
    });
  });

  group('startReportPosition', () {
    const loadedAt = Duration(minutes: 42);

    test('a new playback whose start seek has not landed reports where it starts', () {
      expect(startReportPosition(live: Duration.zero, loadedAt: loadedAt, newPlayback: true), loadedAt);
      // The surface coming back on Android plays a moment from the top
      // before the seek to the resume point lands.
      expect(
        startReportPosition(live: const Duration(milliseconds: 400), loadedAt: loadedAt, newPlayback: true),
        loadedAt,
      );
    });

    test('once the seek has landed, the player knows best', () {
      const live = Duration(minutes: 42, milliseconds: 300);
      expect(startReportPosition(live: live, loadedAt: loadedAt, newPlayback: true), live);
    });

    test('a resume after a pause reports where the player is', () {
      const live = Duration(minutes: 10);
      expect(startReportPosition(live: live, loadedAt: loadedAt, newPlayback: false), live);
    });

    test('nothing known is left to the caller', () {
      expect(startReportPosition(live: Duration.zero, newPlayback: true), isNull);
      expect(startReportPosition(live: Duration.zero, loadedAt: Duration.zero, newPlayback: true), Duration.zero);
    });

    test('a film started from the top reports the top', () {
      expect(startReportPosition(live: Duration.zero, loadedAt: Duration.zero, newPlayback: true), Duration.zero);
      const live = Duration(milliseconds: 500);
      expect(startReportPosition(live: live, loadedAt: Duration.zero, newPlayback: true), live);
    });
  });
}
