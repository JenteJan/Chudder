part of 'play_item_helpers.dart';

const _playlistAudioInitialQueueLimit = 5;
const _playlistAudioRefillLimit = 100;

/// How many of a playlist's items say what it holds, and what it starts with.
const _playlistPreview = 50;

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

    final op = CancelableOperation.fromFuture(Future(() async {
      final (_, preview) = await (
        site.read(videoPlayerProvider.notifier).init(),
        _fetchPlaylistItems(playlist.id, site.read, maxItems: _playlistPreview),
      ).wait;
      final previewClassification = _classifyPlaylistItems(preview.items);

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

      if (previewClassification.hasPlayable) {
        final started = await _startPlaylistVideos(site, playlist.id, preview);
        if (started == null) return null;
        final (model, queue) = started;
        return (classification: null, model: model, queue: queue, isAudio: false, photos: <PhotoModel>[]);
      }

      final full = _classifyPlaylistItems(await _restOfPlaylist(playlist.id, site.read, preview));
      return (classification: null, model: null, queue: <ItemBaseModel>[], isAudio: false, photos: full.gallery);
    }));

    _showLoadingIndicator(site.context, playlist, op);

    final result = await _outcome(op);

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

/// [first], the items a playlist was read as far as, and all that come after.
Future<List<ItemBaseModel>> _restOfPlaylist(String playlistId, ProviderReader read, _PlaylistItems first) async =>
    first.all
        ? first.items
        : [...first.items, ...(await _fetchPlaylistItems(playlistId, read, from: first.items.length)).items];

/// Starts a playlist's videos with those among its [first] items; the rest of
/// the queue follows once they play.
Future<(PlaybackModel, List<ItemBaseModel>)?> _startPlaylistVideos(
  ActionSite site,
  String playlistId,
  _PlaylistItems first,
) async {
  final read = site.container.read;
  Future<List<ItemBaseModel>> whole() async =>
      _classifyPlaylistItems(await _restOfPlaylist(playlistId, read, first)).playable;

  final opening = _classifyPlaylistItems(first.items).playable;
  final grows = !first.all && opening.isNotEmpty && !_queueWholeAtStart(site);
  final queue = grows ? opening : await whole();
  final model = await site.read(playbackModelHelper).createPlaybackModel(
        site.context,
        queue.firstOrNull,
        libraryQueue: queue,
      );
  if (model == null) return null;
  return (grows ? _growing(site, model, opening, load: whole) : model, queue);
}

Future<void> _playPlaylistVideos(ActionSite site, String playlistId) async {
  final op = CancelableOperation.fromFuture(Future(() async {
    final (_, first) = await (
      site.read(videoPlayerProvider.notifier).init(),
      _fetchPlaylistItems(playlistId, site.read, maxItems: _playlistPreview),
    ).wait;
    return _startPlaylistVideos(site, playlistId, first);
  }));

  final early = _showVideoLoading(site, op, null);

  final result = await _outcome(op);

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
    return _classifyPlaylistItems(items.items).gallery;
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

/// A playlist's items, and whether they are [all] it has from there on.
typedef _PlaylistItems = ({List<ItemBaseModel> items, bool all});

Future<_PlaylistItems> _fetchPlaylistItems(
  String playlistId,
  ProviderReader read, {
  int? maxItems,
  int from = 0,
}) async {
  const pageSize = 100;
  var startIndex = from;
  final items = <ItemBaseModel>[];

  while (true) {
    final remaining = maxItems != null ? maxItems - items.length : pageSize;
    if (remaining <= 0) return (items: items, all: false);

    final requestLimit = min(pageSize, remaining);
    final response = await read(jellyApiProvider).playlistsPlaylistIdItemsGet(
      playlistId: playlistId,
      startIndex: startIndex,
      limit: requestLimit,
      enableUserData: true,
      enableImages: true,
      imageTypeLimit: 1,
      fields: rowItemFields(),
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

  return (items: items, all: true);
}
