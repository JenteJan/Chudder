part of 'media_control_wrapper.dart';

extension AudioQueueHandler on MediaControlsWrapper {
  void _updateQueueState(PlaybackQueueState Function(PlaybackQueueState) updater) {
    final model = ref.read(playBackModel);
    if (model == null) return;
    ref.read(playBackModel.notifier).update((_) => model.updatePlaybackQueue(updater(model.playbackQueue)));
    tellDeviceQueue();
    unawaited(_syncMpvPlaylist());
  }

  /// A device that goes through the queue by itself was given it with the item
  /// that plays, and hears here what comes after that now.
  void tellDeviceQueue() {
    if (_player case final ServerItemPlayer device) {
      device.updateUpcoming(castUpcomingFor(ref, ref.read(playBackModel)));
    }
  }

  /// Music plays in mpv, whatever plays the films here; that one waits.
  Future<void> _setupMusicPlayer() async {
    _previousPlayer = _player;
    await _player?.stop();
    await setup(newMusicPlayer());
  }

  void _followMpvPlaylist() {
    _playlistIndexSub?.cancel();
    _playlistIndexSub = (_player is LibMPV ? (_player as LibMPV).playlistIndexStream : const Stream<int>.empty())
        .listen(_onMpvPlaylistIndexChanged);
  }

  /// Back from a cast with [item] alone in mpv: the songs after it follow.
  Future<void> _queueBackHere(ItemBaseModel item) async {
    _mpvPlaylistItems = [item];
    _mpvPlaylistCurrentIndex = 0;
    _prefetchBuffer ??= AudioPrefetchBuffer();
    _followMpvPlaylist();
    await _applyReplayGain(item);
    unawaited(_syncMpvPlaylist());
  }

  /// With the settings as they are now: the queue's player was set up when it
  /// began.
  Future<void> _applyReplayGain(ItemBaseModel item) async {
    if (_player case final LibMPV player) {
      player.refreshSettings(ref.read(videoPlayerSettingsProvider));
      await player.applyReplayGainForItem(item);
    }
  }

  Future<void> _withQueueTransition(Future<void> Function() op) async {
    if (_audioQueueTransitioning) return;
    _audioQueueTransitioning = true;
    try {
      await op();
    } catch (error, stackTrace) {
      log('Queue transition error: $error\n$stackTrace');
    } finally {
      _audioQueueTransitioning = false;
    }
  }

  Future<void> loadAudioQueue(
    List<ItemBaseModel> queue,
    int initialIndex,
    Duration startPosition,
    bool startPlayback,
  ) async {
    _betweenItems = false;
    // Cast to a device, that is where music plays too. This device's own
    // player stays the one to come back to.
    final casting = isCasting;
    if (!casting && (!_isAudioQueueMode || _player is! LibMPV)) await _setupMusicPlayer();
    _isAudioQueueMode = true;

    _playlistIndexSub?.cancel();
    _prefetchBuffer?.invalidate();
    _prefetchBuffer = AudioPrefetchBuffer();
    _mpvPlaylistItems = [];
    _mpvPlaylistCurrentIndex = 0;
    _audioQueueRefillInProgress = false;
    _audioQueueSourceDepleted = false;
    _audioQueueNextStartIndex = queue.length;
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(queueRefilling: false));

    final currentItem = queue[initialIndex.clamp(0, queue.length - 1)];
    if (casting) {
      _mpvPlaylistItems = [currentItem];
      final model = ref.read(playBackModel) ?? await _modelForQueue(queue, currentItem);
      if (model == null) return;
      await loadVideo(model, startPosition, true);
    } else {
      final resolver = AudioUrlResolver(ref);
      _prefetchBuffer!.prefetch(queue.sublist(initialIndex.clamp(0, queue.length - 1)), resolver);

      final firstUrl =
          await _prefetchBuffer!.getUrl(currentItem.id) ?? await AudioUrlResolver(ref).resolve(currentItem);
      _mpvPlaylistItems = [currentItem];

      await _applyReplayGain(currentItem);
      await _player?.loadVideo(firstUrl, false, startPosition: startPosition);
      _player?.applySubtitleSettings(ref.read(subtitleSettingsProvider));

      _followMpvPlaylist();

      unawaited(_syncMpvPlaylist());
    }

    final context = ref.read(localizationContextProvider);
    if (context != null) {
      ref.read(windowTitleProvider.notifier).setPlayTitle(currentItem.windowTitle(context.localized));
    }

    unawaited(ref.read(audioLyricsProvider.notifier).loadForTrack(currentItem.id));

    final playbackModel = ref.read(playBackModel);
    if (playbackModel != null) {
      await _refreshMediaControls(model: playbackModel, playing: false);
    }

    if (startPlayback) {
      await play();
    }
  }

  /// Music queued with nothing playing has no model yet, and a device is sent
  /// the item of that.
  Future<PlaybackModel?> _modelForQueue(List<ItemBaseModel> queue, ItemBaseModel first) async {
    final made = await ref.read(playbackModelHelper).createPlaybackModel(null, first, libraryQueue: queue);
    final model = made?.updatePlaybackQueue(PlaybackQueueState.fromQueue(queue, initialItemId: first.id));
    ref.read(playBackModel.notifier).update((_) => model);
    return model;
  }

  Future<void> setShuffleEnabled(bool enabled) async {
    final currentId = ref.read(playBackModel)?.item.id;
    _updateQueueState((qs) => qs.withShuffleEnabled(enabled, currentId: currentId));
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(shuffleEnabled: enabled));
  }

  Future<void> setAudioRepeatMode(AudioRepeatMode repeatMode) async {
    _updateQueueState((qs) => qs.withRepeatMode(repeatMode));
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(repeatMode: repeatMode));
  }

  Future<void> removeAudioQueueItem(String itemId) async {
    _updateQueueState((qs) => qs.removeItemById(itemId));
  }

  Future<void> removeAudioQueueSectionItem(AudioQueueSection section, int sectionIndex) async {
    _updateQueueState((qs) => qs.removeSectionItem(section, sectionIndex));
  }

  /// [oldIndex] and [newIndex] count within the section as the queue lists
  /// show it: "up next", or the rest of the queue after the current item.
  Future<void> reorderAudioQueueSection(AudioQueueSection section, int oldIndex, int newIndex) async {
    final currentId = ref.read(playBackModel)?.item.id;
    final wrapAround = ref.read(mediaPlaybackProvider).repeatMode == AudioRepeatMode.all;
    _updateQueueState((qs) => switch (section) {
          AudioQueueSection.nextUp => qs.reorderSection(section, oldIndex, newIndex),
          AudioQueueSection.existing => qs.reorderUpcoming(currentId, oldIndex, newIndex, wrapAround: wrapAround),
        });
  }

  /// Puts [items] straight after what is playing.
  Future<void> playNextInQueue(List<ItemBaseModel> items) async {
    final model = ref.read(playBackModel);
    if (items.isEmpty || model == null) return;
    // A video's queue is one list; music keeps its "up next".
    if (!model.isAudioPlayback) {
      _updateQueueState((qs) => qs.insertAfterCurrent(items, model.item));
      return;
    }
    _updateQueueState((qs) => qs.playNext(items));
  }

  List<ItemBaseModel> fullAudioQueue() {
    return ref.read(playBackModel)?.playbackQueue.queue ?? const <ItemBaseModel>[];
  }

  Future<void> addToTemporaryQueue(List<ItemBaseModel> items) async {
    if (items.isEmpty) return;
    final model = ref.read(playBackModel);
    if (model == null) {
      await loadAudioQueue(items, 0, Duration.zero, true);
      return;
    }
    if (!model.isAudioPlayback) {
      _updateQueueState((qs) => qs.addToEnd(items, model.item));
      return;
    }
    _updateQueueState((qs) => qs.addToNextUp(items));
  }

  void clearTemporaryQueue() {
    _updateQueueState((qs) => qs.clearNextUp());
  }

  Future<void> _onAudioTrackCompleted() async {
    // A device cast to has none of the songs lined up here.
    final remainingItems = _mpvPlaylistItems.length - _mpvPlaylistCurrentIndex - 1;
    if (_player is LibMPV && remainingItems > 0) return;
    final playbackModel = ref.read(playBackModel);
    if (playbackModel == null || !_isAudioQueueMode) return;

    if (playbackModel.playbackQueue.repeatMode == AudioRepeatMode.one) {
      await _withQueueTransition(() async {
        await _applyReplayGain(playbackModel.item);
        await _player?.loadVideo(await AudioUrlResolver(ref).resolve(playbackModel.item), true);
      });
      return;
    }

    await _playNextQueueItem();
  }

  Future<void> _playNextQueueItem({Duration startPosition = Duration.zero, bool manual = false}) async {
    await _withQueueTransition(() async {
      final playbackModel = ref.read(playBackModel);
      if (playbackModel == null) return;
      final fromId = playbackModel.item.id;
      final transition = playbackModel.playbackQueue.nextTransition(fromId);
      if (transition == null) return;
      await _applyQueueItem(transition.item, transition.state, playbackModel, startPosition, manual: manual);
    });
    await _syncMpvPlaylist();
  }

  Future<void> _playPreviousQueueItem() async {
    await _withQueueTransition(() async {
      final playbackModel = ref.read(playBackModel);
      if (playbackModel == null) return;
      final transition = playbackModel.playbackQueue.previousTransition(playbackModel.item.id);
      if (transition == null) {
        await _player?.seek(Duration.zero);
        return;
      }
      await _applyQueueItem(transition.item, transition.state, playbackModel, Duration.zero, manual: true);
    });
    await _syncMpvPlaylist();
  }

  Future<void> jumpToQueueItem(ItemBaseModel item) async {
    await _withQueueTransition(() async {
      final playbackModel = ref.read(playBackModel);
      if (playbackModel == null) return;

      final newQueueState = playbackModel.playbackQueue.jumpToItem(item.id);

      await _applyQueueItem(item, newQueueState, playbackModel, Duration.zero);
    });
    await _syncMpvPlaylist();
  }

  bool _shouldCrossfade(ItemBaseModel current, ItemBaseModel next, {bool manual = false}) {
    if (!ref.read(videoPlayerSettingsProvider).enableCrossfade) return false;
    if (manual) return true;
    if (current is! AudioModel || next is! AudioModel) return false;
    final currentAlbumId = current.albumId;
    final nextAlbumId = next.albumId;
    if (currentAlbumId == null || currentAlbumId.isEmpty) return true;
    if (currentAlbumId != nextAlbumId) return true;
    final currentTrack = current.trackNumber;
    final nextTrack = next.trackNumber;
    if (currentTrack == null || nextTrack == null || currentTrack <= 0 || nextTrack <= 0) return true;
    return nextTrack != currentTrack + 1;
  }

  Future<void> _applyQueueItem(
    ItemBaseModel item,
    PlaybackQueueState newQueueState,
    PlaybackModel currentModel,
    Duration startPosition, {
    bool load = true,
    bool manual = false,
  }) async {
    final isChangingItem = currentModel.item.id != item.id;
    // While a remote device owns the server session (Jellyfin Cast receiver),
    // the phone must not post start/stop — it would register a duplicate
    // session alongside the receiver's.
    if (isChangingItem && !remoteReportsProgress) {
      final stopPosition = _player?.lastState.position ?? Duration.zero;
      final stopDuration = _player?.lastState.duration ?? currentModel.item.overview.runTime;
      _pendingStopReport = _reportSongStopped(currentModel, stopPosition, stopDuration, after: _queueStartReport);
    }

    final nextModel = await ref.read(playbackModelHelper).createPlaybackModel(
          null,
          item,
          oldModel: currentModel,
          libraryQueue: newQueueState.queue,
          showPlaybackOptions: false,
          startPosition: startPosition,
        );
    if (nextModel == null) return;

    final latestNextUpQueue = ref.read(playBackModel)?.playbackQueue.nextUpQueue ?? const [];
    final originalNextUpQueue = currentModel.playbackQueue.nextUpQueue;
    final concurrentItems = latestNextUpQueue.where((e) => !originalNextUpQueue.any((q) => q.id == e.id)).toList();
    final mergedQueueState = concurrentItems.isNotEmpty
        ? newQueueState.copyWith(nextUpQueue: [...newQueueState.nextUpQueue, ...concurrentItems])
        : newQueueState;

    final updatedModel = nextModel.updatePlaybackQueue(mergedQueueState);
    ref.read(playBackModel.notifier).update((_) => updatedModel);

    if (load) {
      final url = updatedModel.media?.url ?? '';
      if (_isAudioQueueMode && _player is LibMPV && _shouldCrossfade(currentModel.item, item, manual: manual)) {
        final mpvPlayer = _player as LibMPV;
        mpvPlayer.refreshSettings(ref.read(videoPlayerSettingsProvider));
        await mpvPlayer.crossfadeToUrl(url, startPosition, item: item);
        _playlistIndexSub?.cancel();
        _playlistIndexSub = mpvPlayer.playlistIndexStream.listen(_onMpvPlaylistIndexChanged);
      } else {
        await _applyReplayGain(item);
        if (isCasting) {
          _pointCastAt(updatedModel);
          _lastLoadPosition = startPosition;
          _loadedAt = clock.now();
        }
        await _player?.loadVideo(url, true, startPosition: startPosition);
      }
      _player?.applySubtitleSettings(ref.read(subtitleSettingsProvider));
      if (_player is LibMPV) {
        _mpvPlaylistItems = [item];
        _mpvPlaylistCurrentIndex = 0;
      }
    }

    final context = ref.read(localizationContextProvider);
    if (context != null) {
      ref.read(windowTitleProvider.notifier).setPlayTitle(item.windowTitle(context.localized));
    }

    if (!remoteReportsProgress) _queueStartReport = _reportStarted(updatedModel, startPosition);
    unawaited(ref.read(audioLyricsProvider.notifier).loadForTrack(item.id));
    await _refreshMediaControls(model: updatedModel, playing: true);
  }

  /// Tells the server a song of the queue was left, once it has heard of its
  /// start. Not waited for by the next song: that one is up a round trip
  /// sooner, and its own start report waits for this instead.
  Future<void> _reportSongStopped(
    PlaybackModel model,
    Duration position,
    Duration? duration, {
    required Future<void>? after,
  }) async {
    try {
      await after;
      await model.playbackStopped(position, duration, ref);
    } catch (error) {
      log('Failed to report a song stopped: $error');
    }
  }

  int? temporaryQueueStartInDisplay({required bool wrapAround}) {
    final playbackModel = ref.read(playBackModel);
    return playbackModel?.playbackQueue.nextUpStartInDisplay(playbackModel.item.id);
  }

  int? temporaryQueueCountInDisplay() {
    final playbackModel = ref.read(playBackModel);
    return playbackModel?.playbackQueue.nextUpCountInDisplay(playbackModel.item.id);
  }

  List<ItemBaseModel> audioQueueForDisplay({required bool wrapAround}) {
    final playbackModel = ref.read(playBackModel);
    // A film played on its own has no queue, only what was added after it:
    // that is still something to show. Checking the queue alone hid it, and
    // the player's list stayed empty while the next item played all the same.
    if (playbackModel == null) return const <ItemBaseModel>[];
    return playbackModel.playbackQueue.queueForDisplay(playbackModel.item.id, wrapAround: wrapAround);
  }

  Future<void> _onMpvPlaylistIndexChanged(int newIndex) async {
    if (!_isAudioQueueMode) return;
    if (newIndex < 0 || newIndex >= _mpvPlaylistItems.length || newIndex == _mpvPlaylistCurrentIndex) return;

    _mpvPlaylistCurrentIndex = newIndex;
    final newItem = _mpvPlaylistItems[newIndex];
    // mpv plays it already, at the last song's gain: before anything is asked
    // of the server. Not while a song is being loaded: that one sets its own,
    // and the list here is still the one before it.
    if (!_audioQueueTransitioning || _followingMpvStep) unawaited(_applyReplayGain(newItem));
    if (_audioQueueTransitioning) {
      await _syncMpvPlaylist();
      return;
    }

    _followingMpvStep = true;
    await _withQueueTransition(() async {
      final playbackModel = ref.read(playBackModel);
      if (playbackModel == null) return;
      final fromId = playbackModel.item.id;
      final newQueueState = playbackModel.playbackQueue.advanceFromCurrentTo(fromId, newItem.id);
      await _applyQueueItem(newItem, newQueueState, playbackModel, Duration.zero, load: false);
    });
    _followingMpvStep = false;
    await _syncMpvPlaylist();
  }

  Future<void> _syncMpvPlaylist() async {
    if (_syncingPlaylist) {
      _syncPlaylistPending = true;
      return;
    }
    if (!_isAudioQueueMode || _player is! LibMPV) return;
    _syncingPlaylist = true;
    try {
      final playbackModel = ref.read(playBackModel);
      if (playbackModel == null) return;
      final player = _player as LibMPV;

      if (_mpvPlaylistItems.isEmpty) {
        _mpvPlaylistCurrentIndex = 0;
        return;
      }
      if (_mpvPlaylistCurrentIndex >= _mpvPlaylistItems.length) {
        _mpvPlaylistCurrentIndex = _mpvPlaylistItems.length - 1;
      }

      for (var i = _mpvPlaylistItems.length - 1; i > _mpvPlaylistCurrentIndex; i--) {
        await player.removeFromPlaylist(i);
      }
      _mpvPlaylistItems = _mpvPlaylistItems.sublist(0, _mpvPlaylistCurrentIndex + 1);

      if (playbackModel.playbackQueue.repeatMode == AudioRepeatMode.one) return;

      final buffer = _prefetchBuffer;
      if (buffer == null) return;
      await _tryRefillAudioQueue(playbackModel, buffer.bufferSize);

      final refreshedModel = ref.read(playBackModel);
      if (refreshedModel == null) return;
      final resolver = AudioUrlResolver(ref);
      final queued = <String>{};

      for (final item in refreshedModel.playbackQueue.queueAheadForPrefetch()) {
        if (queued.contains(item.id)) continue;
        if (_mpvPlaylistItems.length - _mpvPlaylistCurrentIndex - 1 >= buffer.bufferSize) break;

        buffer.prefetch([item], resolver);
        final url = await buffer.getUrl(item.id);
        if (url == null || url.isEmpty) break;

        await player.addToPlaylist(url);
        _mpvPlaylistItems.add(item);
        queued.add(item.id);
      }
    } finally {
      _syncingPlaylist = false;
      if (_syncPlaylistPending) {
        _syncPlaylistPending = false;
        unawaited(_syncMpvPlaylist());
      }
    }
  }

  Future<void> _tryRefillAudioQueue(PlaybackModel playbackModel, int bufferSize) async {
    final queueSource = playbackModel.queueSource;
    if (queueSource == null || !queueSource.supportsRefill) return;
    if (_audioQueueRefillInProgress || _audioQueueSourceDepleted) return;

    final remaining = playbackModel.playbackQueue.queueAheadForPrefetch().length;
    if (remaining > bufferSize) return;

    _audioQueueRefillInProgress = true;
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(queueRefilling: true));
    try {
      final fetchedItems = await queueSource.fetchQueue(
        ref.read,
        limit: queueSource.limit,
        startIndex: _audioQueueNextStartIndex,
      );
      _audioQueueNextStartIndex += fetchedItems.length;
      if (fetchedItems.isEmpty) {
        _audioQueueSourceDepleted = true;
        return;
      }

      final currentModel = ref.read(playBackModel);
      if (currentModel == null) return;
      final updatedModel = currentModel.updatePlaybackQueue(
        currentModel.playbackQueue.appendToQueue(fetchedItems),
      );
      ref.read(playBackModel.notifier).update((_) => updatedModel);
    } catch (error, stackTrace) {
      log('Audio queue refill failed: $error\n$stackTrace');
    } finally {
      _audioQueueRefillInProgress = false;
      ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(queueRefilling: false));
    }
  }

  Future<bool> _disableRepeatOneForSkip() async {
    final playbackModel = ref.read(playBackModel);
    if (playbackModel?.playbackQueue.repeatMode == AudioRepeatMode.one) {
      await setAudioRepeatMode(AudioRepeatMode.all);
      return true;
    }
    return false;
  }
}
