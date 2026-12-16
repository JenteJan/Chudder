part of 'play_item_helpers.dart';

const _playlistAudioInitialQueueLimit = 5;
const _playlistAudioRefillLimit = 100;

extension PlaylistModelPlayback on PlaylistModel? {
  Future<void> play(
    BuildContext context,
    WidgetRef ref, {
    Duration? startPosition,
    bool showPlaybackOption = false,
  }) async {
    final playlist = this;
    if (playlist == null) return;
    final site = ActionSite.of(context);
    final router = context.router;

    site.read(playbackOriginProvider.notifier).state =
        LanguageScope(id: playlist.id, name: playlist.name, kind: LanguageScopeKind.playlist);

    await site.read(videoPlayerProvider.notifier).init();

    final op = CancelableOperation.fromFuture(Future(() async {
      final previewItems = await _fetchPlaylistItems(playlist.id, site.read, maxItems: 50);
      final previewClassification = _classifyPlaylistItems(previewItems);

      if (!previewClassification.hasAny) return null;

      final actionCount = [
        previewClassification.hasPlayable,
        previewClassification.hasMusic,
        previewClassification.hasGallery,
      ].where((value) => value).length;

      if (actionCount > 1) {
        return (
          classification: previewClassification,
          model: null,
          queue: <ItemBaseModel>[],
          isAudio: false,
          photos: <PhotoModel>[]
        );
      }

      if (previewClassification.hasMusic) {
        final queueSource = PlaylistAudioQueueSource(
          playlistId: playlist.id,
          limit: _playlistAudioRefillLimit,
          shuffle: false,
        );
        final initialQueue = await queueSource.fetchQueue(
          site.read,
          limit: _playlistAudioInitialQueueLimit,
          startIndex: 0,
        );
        if (initialQueue.isEmpty) return null;
        final model = await site.read(playbackModelHelper).createPlaybackModel(
              site.context,
              initialQueue.firstOrNull,
              libraryQueue: initialQueue,
              queueSource: queueSource,
            );
        return (classification: null, model: model, queue: initialQueue, isAudio: true, photos: <PhotoModel>[]);
      }

      final fullItems = await _fetchPlaylistItems(playlist.id, site.read);
      final full = _classifyPlaylistItems(fullItems);

      if (previewClassification.hasPlayable) {
        if (full.playable.isEmpty) return null;
        final model = await site.read(playbackModelHelper).createPlaybackModel(
              site.context,
              full.playable.firstOrNull,
              libraryQueue: full.playable,
            );
        return (classification: null, model: model, queue: full.playable, isAudio: false, photos: <PhotoModel>[]);
      }

      return (classification: null, model: null, queue: <ItemBaseModel>[], isAudio: false, photos: full.gallery);
    }));

    _showLoadingIndicator(site.context, playlist, op);

    final result = await op.valueOrCancellation(null);

    // Not known to be a video until it is in: the card, not the player page.
    if (op.isCanceled) return;
    _closeLoadingDialog(site.navigator.context);
    if (result == null) return _unableToPlay(site);

    if (result.classification != null) {
      final classification = result.classification!;
      final context = site.context;
      await showLibraryPlayOptions(
        context,
        context.localized.libraryPlayItems,
        playVideos: classification.hasPlayable ? () => _playPlaylistVideos(site, playlist.id) : null,
        playMusic: classification.hasMusic ? () => _playPlaylistMusic(site, playlist.id) : null,
        viewGallery: classification.hasGallery ? () => _playPlaylistGallery(site, router, playlist.id) : null,
      );
      return;
    }

    if (result.photos.isNotEmpty) {
      await router.push(PhotoViewerRoute(items: result.photos));
      await site.refreshOrigin();
      return;
    }

    if (result.model == null || result.queue.isEmpty) return _unableToPlay(site);

    final model = result.model!;
    final queue = result.queue;

    if (result.isAudio) {
      final currentIndex = queue.indexWhere((e) => e.id == model.item.id).clamp(0, queue.length - 1);
      final actualStartPosition = startPosition ?? await model.startDuration() ?? Duration.zero;
      await ref
          .read(videoPlayerProvider.notifier)
          .loadAudioPlaybackItem(model, queue, currentIndex, actualStartPosition);
    } else {
      await _playVideo(site, current: model, startPosition: startPosition, queue: queue);
    }
  }
}

Future<void> _playPlaylistMusic(ActionSite site, String playlistId) async {
  await site.read(videoPlayerProvider.notifier).init();

  final op = CancelableOperation.fromFuture(Future(() async {
    final queueSource = PlaylistAudioQueueSource(
      playlistId: playlistId,
      limit: _playlistAudioRefillLimit,
      shuffle: false,
    );
    final initialQueue = await queueSource.fetchQueue(
      site.read,
      limit: _playlistAudioInitialQueueLimit,
      startIndex: 0,
    );
    if (initialQueue.isEmpty) return null;
    final model = await site.read(playbackModelHelper).createPlaybackModel(
          site.context,
          initialQueue.firstOrNull,
          libraryQueue: initialQueue,
          queueSource: queueSource,
        );
    if (model == null) return null;
    return (model, initialQueue);
  }));

  _showLoadingIndicator(site.context, null, op);

  final result = await op.valueOrCancellation(null);

  if (op.isCanceled) return;
  _closeLoadingDialog(site.navigator.context);
  if (result == null) return _unableToPlay(site);

  final (model, queue) = result;
  final currentIndex = queue.indexWhere((e) => e.id == model.item.id).clamp(0, queue.length - 1);
  final actualStartPosition = await model.startDuration() ?? Duration.zero;
  await site.read(videoPlayerProvider.notifier).loadAudioPlaybackItem(model, queue, currentIndex, actualStartPosition);
}

Future<void> _playPlaylistVideos(ActionSite site, String playlistId) async {
  await site.read(videoPlayerProvider.notifier).init();

  final op = CancelableOperation.fromFuture(Future(() async {
    final items = await _fetchPlaylistItems(playlistId, site.read);
    final classified = _classifyPlaylistItems(items);
    if (classified.playable.isEmpty) return null;
    final model = await site.read(playbackModelHelper).createPlaybackModel(
          site.context,
          classified.playable.firstOrNull,
          libraryQueue: classified.playable,
        );
    if (model == null) return null;
    return (model, classified.playable);
  }));

  final early = _showVideoLoading(site, op, null);

  final result = await op.valueOrCancellation(null);

  if (op.isCanceled || result == null) {
    _videoStartFailed(site, op, early, why: '[_playPlaylistVideos]: nothing to play in playlist=$playlistId');
    return;
  }

  final (model, queue) = result;
  await _playVideo(site, current: model, queue: queue, cancelOperation: op, early: early);
}

Future<void> _playPlaylistGallery(ActionSite site, StackRouter router, String playlistId) async {
  final op = CancelableOperation.fromFuture(Future(() async {
    final items = await _fetchPlaylistItems(playlistId, site.read);
    return _classifyPlaylistItems(items).gallery;
  }));

  _showLoadingIndicator(site.context, null, op);

  final photos = await op.valueOrCancellation(null);

  if (op.isCanceled) return;
  _closeLoadingDialog(site.navigator.context);
  if (photos == null || photos.isEmpty) return _unableToPlay(site);

  await router.push(PhotoViewerRoute(items: photos));
  await site.refreshOrigin();
}

class _PlaylistClassification {
  final List<ItemBaseModel> playable;
  final List<ItemBaseModel> music;
  final List<PhotoModel> gallery;

  const _PlaylistClassification({
    required this.playable,
    required this.music,
    required this.gallery,
  });

  bool get hasPlayable => playable.isNotEmpty;
  bool get hasMusic => music.isNotEmpty;
  bool get hasGallery => gallery.isNotEmpty;
  bool get hasAny => hasPlayable || hasMusic || hasGallery;
}

_PlaylistClassification _classifyPlaylistItems(List<ItemBaseModel> items) {
  return _PlaylistClassification(
    playable: items.where((item) => FladderItemType.playable.contains(item.type)).toList(),
    music: items.where((item) => FladderItemType.musicPlayable.contains(item.type)).toList(),
    gallery: items.whereType<PhotoModel>().toList(),
  );
}

Future<List<ItemBaseModel>> _fetchPlaylistItems(String playlistId, ProviderReader read, {int? maxItems}) async {
  const pageSize = 100;
  var startIndex = 0;
  final items = <ItemBaseModel>[];

  while (true) {
    final remaining = maxItems != null ? maxItems - items.length : pageSize;
    if (remaining <= 0) break;

    final requestLimit = min(pageSize, remaining);
    final response = await read(jellyApiProvider).playlistsPlaylistIdItemsGet(
      playlistId: playlistId,
      startIndex: startIndex,
      limit: requestLimit,
      enableUserData: true,
      enableImages: true,
      imageTypeLimit: 1,
      fields: [
        ItemFields.primaryimageaspectratio,
        ItemFields.mediasources,
        ItemFields.mediastreams,
        ItemFields.parentid,
        ItemFields.overview,
      ],
    );

    final pageItems = response.body?.items ?? const <ItemBaseModel>[];
    if (pageItems.isEmpty) break;

    items.addAll(pageItems);
    startIndex += pageItems.length;

    final totalCount = response.body?.totalRecordCount;
    if (totalCount != null && startIndex >= totalCount) {
      break;
    }

    if (pageItems.length < requestLimit) {
      break;
    }
  }

  return items;
}
