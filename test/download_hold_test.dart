// Downloads that wait for a film running short: when, which, and that none of
// them stays behind. On a virtual clock, with a downloader that only notes.
import 'package:background_downloader/background_downloader.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/syncing/download_stream.dart';
import 'package:chudder/providers/adaptive_quality_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync/background_download_provider.dart';
import 'package:chudder/providers/sync/download_hold_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/adaptive_quality.dart';
import 'package:chudder/util/download_hold.dart';

NetworkSample _sample(DateTime at, num ahead, {bool stalled = false, bool paused = false, bool seeking = false}) =>
    NetworkSample(
      at: at,
      stalled: stalled,
      paused: paused,
      seeking: seeking,
      cacheSpeed: 1000,
      cachedAhead: Duration(milliseconds: (ahead * 1000).round()),
    );

/// What the judge says each second to what is in hand then.
List<bool> _judge(Iterable<num> ahead, {bool paused = false, bool Function(int second)? stalled}) {
  final hold = DownloadHold();
  final start = DateTime.utc(2026);
  return [
    for (final (second, value) in ahead.indexed)
      hold.observe(
        _sample(start.add(Duration(seconds: second)), value, paused: paused, stalled: stalled?.call(second) ?? false),
      ),
  ];
}

class _Downloader implements FileDownloader {
  _Downloader(this.queue);
  final StateController<Map<String, DownloadStream>> Function() queue;
  final paused = <String>[];
  final resumed = <String>[];

  /// Whether a pause has come through when it was asked for.
  bool prompt = true;

  void status(String id, TaskStatus status) =>
      queue().update((state) => {...state, id: state[id]!.copyWith(status: status)});

  @override
  Future<bool> pause(Task task) async {
    paused.add(task.taskId);
    if (prompt) status(task.taskId, TaskStatus.paused);
    return true;
  }

  @override
  Future<bool> resume(Task task) async {
    resumed.add(task.taskId);
    status(task.taskId, TaskStatus.running);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Background extends BackgroundDownloader {
  _Background(this.downloader);
  final _Downloader downloader;
  final starts = <bool>[];

  @override
  FileDownloader build() => downloader;

  @override
  Future<void> holdStarts(bool hold) async {
    if (hold != (starts.lastOrNull ?? false)) starts.add(hold);
  }
}

DownloadStream _download(String id, {TaskStatus status = TaskStatus.running, bool? canResume = true}) => DownloadStream(
  id: id,
  task: DownloadTask(taskId: id, url: 'http://server.invalid/$id'),
  status: status,
  canResume: canResume,
);

final _film = DirectPlaybackModel(
  item: EpisodeModel(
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
  ),
  media: const Media(url: 'episode'),
  bitRateOptions: const {},
);

class _Evening {
  _Evening(this.async, SharedPreferences preferences, List<DownloadStream> downloads) {
    downloader = _Downloader(() => container.read(downloadQueueProvider.notifier));
    background = _Background(downloader);
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        backgroundDownloaderProvider.overrideWith(() => background),
        networkSamplerProvider.overrideWithValue((at) async => ahead == null ? null : _sample(at, ahead!)),
      ],
    );
    container.read(downloadQueueProvider.notifier).state = {for (final one in downloads) one.id: one};
    container.read(downloadHoldProvider);
    async.flushMicrotasks();
  }

  final FakeAsync async;
  late final ProviderContainer container;
  late final _Downloader downloader;
  late final _Background background;

  /// Seconds of film in hand; null when no mpv plays.
  double? ahead = 60;

  void play(PlaybackModel? model) {
    container.read(playBackModel.notifier).state = model;
    async.flushMicrotasks();
  }

  void seconds(int count, {double change = 0}) {
    for (var i = 0; i < count; i++) {
      async.elapse(const Duration(seconds: 1));
      if (ahead != null) ahead = (ahead! + change).clamp(0, 300);
    }
  }

  TaskStatus status(String id) => container.read(downloadQueueProvider)[id]!.status;
}

void main() {
  late SharedPreferences preferences;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
  });

  void evening(List<DownloadStream> downloads, void Function(_Evening evening) body) => fakeAsync((async) {
    final evening = _Evening(async, preferences, downloads);
    body(evening);
    evening.play(null);
    evening.container.dispose();
    async.flushTimers();
  });

  group('the judge', () {
    test('a store that fills, or is full, holds nothing', () {
      expect(_judge([for (var i = 0; i < 60; i++) i]), everyElement(isFalse));
      expect(_judge(List.filled(120, 11)), everyElement(isFalse), reason: 'a high bitrate has few seconds when full');
    });

    test('one that runs down does', () {
      final said = _judge([for (var i = 0; i < 40; i++) 30 - i * 0.7]);
      expect(said.take(20), everyElement(isFalse));
      expect(said.last, isTrue);
    });

    test('a film that stands still for the network does; paused by the viewer it does not', () {
      expect(_judge(List.filled(10, 0), stalled: (_) => true).last, isTrue);
      expect(_judge(List.filled(30, 2), paused: true), everyElement(isFalse));
    });

    test('lets go once there is plenty, or no more fits', () {
      final down = [for (var i = 0; i < 20; i++) 14 - i * 0.6];
      final plenty = _judge([...down, for (var i = 0; i < 60; i++) 3.0 + i]);
      expect(plenty[60], isTrue);
      expect(plenty.last, isFalse);
      expect(_judge([...down, ...List.filled(40, 12)]).last, isFalse);
    });

    test('a line too slow for the film alone keeps them waiting', () {
      expect(_judge([for (var i = 0; i < 20; i++) 14 - i * 0.6, ...List.filled(120, 1)]).last, isTrue);
    });
  });

  test('a film running short pauses what runs, and lets it go on when it has plenty', () {
    evening([_download('a'), _download('b', status: TaskStatus.enqueued)], (evening) {
      evening.play(_film);
      evening.seconds(30);
      expect(evening.downloader.paused, isEmpty);

      evening.seconds(80, change: -0.8);
      expect(evening.downloader.paused, ['a']);
      expect(evening.background.starts, [true], reason: 'the next in line would start in its place');

      evening.seconds(60, change: 1);
      expect(evening.status('a'), TaskStatus.running);
      expect(evening.background.starts, [true, false]);
    });
  });

  test('the end of the film lets everything go on, also a pause that comes through late', () {
    evening([_download('a')], (evening) {
      evening.downloader.prompt = false;
      evening.play(_film);
      evening.ahead = 5;
      evening.seconds(20, change: -1);
      expect(evening.downloader.paused, ['a']);

      evening.play(null);
      expect(evening.downloader.resumed, isEmpty);
      evening.downloader.status('a', TaskStatus.paused);
      evening.async.flushMicrotasks();
      expect(evening.status('a'), TaskStatus.running);
      expect(evening.background.starts, [true, false]);
    });
  });

  test('paused by hand stays paused, started by hand goes on during the film', () {
    evening([_download('mine', status: TaskStatus.paused), _download('a'), _download('b')], (evening) {
      evening.play(_film);
      evening.ahead = 5;
      evening.seconds(20, change: -1);
      expect(evening.downloader.paused, ['a', 'b']);

      final hold = evening.container.read(downloadHoldProvider);
      hold.leaveTo(['b']);
      hold.leaveTo(['a'], start: true);
      evening.downloader.resume(_download('a').task!);
      evening.seconds(10);
      expect(evening.status('a'), TaskStatus.running);

      evening.play(null);
      expect(evening.status('mine'), TaskStatus.paused);
      expect(evening.status('b'), TaskStatus.paused);
      expect(evening.downloader.resumed, ['a']);
    });
  });

  test('one that cannot be paused goes on; the next does not start', () {
    evening([_download('made', canResume: false)], (evening) {
      evening.play(_film);
      evening.ahead = 5;
      evening.seconds(20, change: -1);
      expect(evening.downloader.paused, isEmpty);
      expect(evening.background.starts, [true]);
    });
  });

  test('the app closed during the film: they go on at the next start, once they are known', () async {
    evening([_download('a')], (evening) {
      evening.play(_film);
      evening.ahead = 5;
      evening.seconds(20, change: -1);
      expect(evening.status('a'), TaskStatus.paused);
      // Gone without a word.
      final next = _Evening(evening.async, preferences, const []);
      expect(next.downloader.resumed, isEmpty);
      next.container.read(downloadQueueProvider.notifier).state = {'a': _download('a', status: TaskStatus.paused)};
      evening.async.flushMicrotasks();
      expect(next.status('a'), TaskStatus.running);
      next.container.dispose();
    });
  });

  test('the last of a film running out of itself holds nothing back', () {
    evening([_download('a')], (evening) {
      evening.play(_film);
      final playback = evening.container.read(mediaPlaybackProvider.notifier);
      for (var left = 14; left > 0; left--) {
        evening.ahead = left.toDouble();
        playback.state = playback.state.copyWith(
          duration: const Duration(minutes: 40),
          position: const Duration(minutes: 40) - Duration(seconds: left),
        );
        evening.seconds(1);
      }
      expect(evening.downloader.paused, isEmpty);
    });
  });

  test('casting, or another player, holds nothing back', () {
    evening([_download('a')], (evening) {
      evening.play(_film);
      evening.ahead = 5;
      evening.seconds(20, change: -1);
      evening.ahead = null;
      evening.seconds(2);
      expect(evening.status('a'), TaskStatus.running);
    });
  });
}
