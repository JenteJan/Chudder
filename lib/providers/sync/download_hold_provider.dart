import 'dart:async';

import 'package:background_downloader/background_downloader.dart' show TaskStatus;
import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/providers/adaptive_quality_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync/background_download_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/download_hold.dart';

final _log = Logger('Downloads');

/// Downloads give way to a film from the server that runs short on this line:
/// see [DownloadHold] for when. Started with the player.
///
/// A download the server makes on the fly cannot be paused without losing it:
/// one that is running goes on, and only keeps the next from starting.
final downloadHoldProvider = Provider<DownloadHoldRunner>((ref) {
  final runner = DownloadHoldRunner(ref);
  ref.listen(playBackModel, (previous, next) => runner._onModel(next), fireImmediately: true);
  // Those of a film the app was closed in are only known once the downloader
  // has read them back.
  ref.listen(downloadQueueProvider, (previous, next) => runner._onQueue());
  ref.onDispose(runner._stop);
  return runner;
});

class DownloadHoldRunner {
  DownloadHoldRunner(this.ref);

  final Ref ref;

  static const _every = Duration(seconds: 1);
  static const _pausedKey = 'downloadsPausedForFilm';

  Timer? _timer;
  DownloadHold? _hold;
  bool _busy = false;

  /// Whether the downloads wait now.
  bool get _holding => _hold?.held ?? false;

  /// The downloads paused here and not by hand, which are not ours to start
  /// again. Written down, so that they go on after the app was closed in the
  /// middle of a film.
  late Set<String> _paused = {...?ref.read(sharedPreferencesProvider).getStringList(_pausedKey)};

  /// Started again by hand while a film plays: left alone until it is over.
  final Set<String> _byHand = {};

  void _setPaused(Set<String> ids) {
    if (ids.length == _paused.length && ids.containsAll(_paused)) return;
    _paused = ids;
    final preferences = ref.read(sharedPreferencesProvider);
    unawaited(ids.isEmpty ? preferences.remove(_pausedKey) : preferences.setStringList(_pausedKey, [...ids]));
  }

  void _onModel(PlaybackModel? model) {
    final streamed = (model is DirectPlaybackModel || model is TranscodePlaybackModel) && !model!.isAudioPlayback;
    if (streamed) {
      _timer ??= Timer.periodic(_every, (_) => _tick());
      return;
    }
    final wasRunning = _timer != null;
    _stop();
    _byHand.clear();
    if (wasRunning) unawaited(_release());
  }

  void _onQueue() {
    if (_paused.isNotEmpty && !_holding) unawaited(_release());
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _hold = null;
  }

  /// [ids] were paused, stopped or, with [start], started by hand.
  Future<void> leaveTo(Iterable<String> ids, {bool start = false}) async {
    _setPaused(_paused.difference({...ids}));
    if (!start || _timer == null) return;
    _byHand.addAll(ids);
    // Started by hand, it may start.
    if (_holding) await ref.read(backgroundDownloaderProvider.notifier).holdStarts(false);
  }

  Future<void> _tick() async {
    if (_busy) return;
    _busy = true;
    try {
      final queue = ref.read(downloadQueueProvider).values;
      if (!_holding && !queue.any((stream) => stream.status == TaskStatus.running)) {
        _hold = null;
        return;
      }
      final sample = await ref.read(networkSamplerProvider)(clock.now());
      if (_timer == null) return;
      final before = _holding;
      if (sample == null || _hasTheRest(sample.cachedAhead)) {
        // Not mpv here, so nothing to judge by; or nothing left to fetch.
        _hold = null;
      } else {
        (_hold ??= DownloadHold()).observe(sample);
      }
      if (_holding) {
        if (!before) _log.info('Downloads wait: the film has ${sample!.cachedAhead.inSeconds}s in hand');
        await _pause(startsToo: !before);
      } else if (before) {
        await _release();
      }
    } catch (error) {
      _log.warning('Holding downloads back failed: $error');
    } finally {
      _busy = false;
    }
  }

  /// Whether what is in hand is all there is up to the end, which only gets
  /// less from there.
  bool _hasTheRest(Duration ahead) {
    final playback = ref.read(mediaPlaybackProvider);
    return playback.duration > Duration.zero &&
        playback.position + ahead >= playback.duration - const Duration(seconds: 3);
  }

  Future<void> _pause({required bool startsToo}) async {
    if (startsToo && _byHand.isEmpty) await ref.read(backgroundDownloaderProvider.notifier).holdStarts(true);
    // Every second again: whether one can be paused is only known a moment
    // after it started.
    for (final stream in [...ref.read(downloadQueueProvider).values]) {
      final task = stream.task;
      if (task == null || stream.status != TaskStatus.running || !stream.canPause) continue;
      if (_paused.contains(stream.id) || _byHand.contains(stream.id)) continue;
      _setPaused({..._paused, stream.id});
      final paused = await ref.read(backgroundDownloaderProvider).pause(task);
      if (!paused) _setPaused({..._paused}..remove(stream.id));
    }
  }

  /// Lets go on what was paused here. One whose pause has not come through yet
  /// follows when it has, see [_onQueue].
  Future<void> _release() async {
    try {
      await ref.read(backgroundDownloaderProvider.notifier).holdStarts(false);
      final queue = ref.read(downloadQueueProvider);
      for (final id in [..._paused]) {
        final stream = queue[id];
        final task = stream?.task;
        if (stream == null || task == null || stream.status == TaskStatus.running) continue;
        _setPaused({..._paused}..remove(id));
        if (stream.status != TaskStatus.paused) continue;
        _log.info('Download goes on after waiting for the film');
        await ref.read(backgroundDownloaderProvider).resume(task);
      }
    } catch (error) {
      _log.warning('Letting downloads go on failed: $error');
    }
  }
}
