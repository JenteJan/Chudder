// Plays without a player or a playback request: what is started, with which
// queue, and what a group is handed.

import 'package:flutter/material.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/video_stream_model.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

/// Builds a model at once, and notes the queue it was given.
class FakeModels extends PlaybackModelHelper {
  FakeModels({required super.ref});

  final queues = <List<String>>[];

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
  }) async {
    if (item == null) return null;
    queues.add([for (final item in libraryQueue ?? const <ItemBaseModel>[]) item.id]);
    return DirectPlaybackModel(
      item: item,
      media: Media(url: item.id),
      mediaStreams: MediaStreamsModel(versionStreams: const []),
      queue: libraryQueue ?? const [],
      queueSource: queueSource,
    );
  }
}

class FakePlayer extends VideoPlayerNotifier {
  FakePlayer(super.ref) {
    state = FakeWrapper(ref: ref);
  }

  @override
  Future<void> init() async {}

  /// The queue of every start of music, where in it that was, and how far into
  /// that song.
  final music = <({List<String> queue, int at, Duration from, PlaybackModel model})>[];

  @override
  Future<bool> loadAudioPlaybackItem(
    PlaybackModel model,
    List<ItemBaseModel> queue,
    int currentIndex,
    Duration startPosition,
  ) async {
    music.add((queue: [for (final song in queue) song.id], at: currentIndex, from: startPosition, model: model));
    ref.read(playBackModel.notifier).state = model;
    return true;
  }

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
    ref
        .read(mediaPlaybackProvider.notifier)
        .update((state) => state.copyWith(state: VideoPlayerState.fullScreen, playing: true));
    ref.read(playBackModel.notifier).state = model;
    return true;
  }
}

class FakeWrapper extends MediaControlsWrapper {
  FakeWrapper({required super.ref});

  @override
  Widget? videoWidget(Key key, BoxFit fit, {FilterQuality filterQuality = FilterQuality.low}) =>
      ColoredBox(key: key, color: Colors.blueGrey);

  @override
  Future<void> pause() async {}

  @override
  Future<void> play() async {}
}

/// A group, or none: notes the queues it is handed.
class FakeGroup extends SyncPlay {
  final queues = <List<String>>[];

  @override
  void prepareStart(ItemBaseModel item, Duration startPosition, {List<ItemBaseModel>? queue}) {}

  @override
  Future<bool> setNewQueue({
    required List<String> itemIds,
    int playingItemPosition = 0,
    int startPositionTicks = 0,
  }) async {
    queues.add(itemIds);
    return true;
  }
}
