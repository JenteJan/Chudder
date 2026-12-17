import 'dart:async';
import 'dart:developer';
import 'dart:math' show Random, min;

import 'package:async/async.dart';
import 'package:auto_route/auto_route.dart';
import 'package:collection/collection.dart';

import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/screens/video_player/video_player_route.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/book_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/album_model.dart';
import 'package:chudder/models/items/artist_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/channel_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/photos_model.dart';
import 'package:chudder/models/items/playlist_model.dart';
import 'package:chudder/models/items/season_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/tv_playback_model.dart';
import 'package:chudder/models/video_stream_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/models/settings/language_preferences_model.dart';
import 'package:chudder/providers/book_viewer_provider.dart';
import 'package:chudder/providers/film_collection_provider.dart';
import 'package:chudder/providers/settings/language_preferences_provider.dart';
import 'package:chudder/providers/items/book_details_provider.dart';
import 'package:chudder/providers/remembered_queue_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/book_viewer/book_viewer_screen.dart';
import 'package:chudder/screens/library_search/widgets/library_play_options_.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/duration_extensions.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/list_extensions.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/refresh_state.dart';
import 'package:chudder/widgets/full_screen_helpers/full_screen_wrapper.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/modal_dim.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:logging/logging.dart' as logging;
import 'package:square_progress_indicator/square_progress_indicator.dart';

import '../../models/syncplay/syncplay_models.dart';

part 'play_playlist_helpers.dart';

extension BookBaseModelExtension on BookModel? {
  Future<void> play(
    BuildContext context,
    WidgetRef ref, {
    int? currentPage,
    StateNotifierProvider<BookDetailsProviderNotifier, BookProviderModel>? provider,
    BuildContext? parentContext,
  }) async {
    if (kIsWeb) {
      FladderSnack.show(context.localized.unableToPlayBooksOnWeb, context: context);
      return;
    }
    if (this == null) {
      return;
    }
    var newProvider = provider;

    if (newProvider == null) {
      newProvider = bookDetailsProvider(this?.id ?? "");
      await ref.watch(bookDetailsProvider(this?.id ?? "").notifier).fetchDetails(this!);
    }

    ref.read(bookViewerProvider.notifier).fetchBook(this);
    await openBookViewer(
      context,
      newProvider,
      initialPage: currentPage ?? this?.currentPage,
    );
    parentContext?.refreshData();
    if (context.mounted) {
      await context.refreshData();
    }
  }
}

extension PhotoAlbumExtension on PhotoAlbumModel? {
  Future<void> play(
    BuildContext context,
    WidgetRef ref, {
    int? currentPage,
    StateNotifierProvider<BookDetailsProviderNotifier, BookProviderModel>? provider,
    BuildContext? parentContext,
  }) async {
    final albumModel = this;
    if (albumModel == null) return;

    final api = ref.read(jellyApiProvider);
    final op = CancelableOperation.fromFuture(api.itemsGet(
        parentId: albumModel.id,
        includeItemTypes: FladderItemType.galleryItem.map((e) => e.dtoKind).expand((e) => e).toList(),
        recursive: true));

    _showLoadingIndicator(context, albumModel, op);

    final getChildItems = await op.valueOrCancellation(null);
    if (op.isCanceled || getChildItems == null) {
      if (!op.isCanceled) {
        log('unableToPlayMedia [PhotoAlbumModel.play]: '
            'getChildItems was null for album=${albumModel.id}');
        _closeLoadingDialog(context);
        FladderSnack.show(context.localized.unableToPlayMedia, context: context);
      }
      return;
    }

    final photos = getChildItems.body?.items.whereType<PhotoModel>() ?? [];

    _closeLoadingDialog(context);

    if (photos.isEmpty) {
      return;
    }

    await context.pushRoute(PhotoViewerRoute(
      items: photos.toList(),
    ));

    if (context.mounted) {
      await context.refreshData();
    }
    return;
  }
}

extension ChannelModelExtension on ChannelModel? {
  Future<void> play(
    BuildContext context,
    WidgetRef ref, {
    int? currentPage,
    StateNotifierProvider<BookDetailsProviderNotifier, BookProviderModel>? provider,
    BuildContext? parentContext,
  }) async {
    if (this == null) return;

    final op = CancelableOperation.fromFuture(ref.read(playbackModelHelper).createPlaybackModel(
          context,
          this,
          forcedPlaybackType: PlaybackType.tv,
          showPlaybackOptions: false,
          startPosition: Duration.zero,
        ));

    final early = _showVideoLoading(context, ref, op, this);

    final model = await op.valueOrCancellation(null);

    if (op.isCanceled || model is! TvPlaybackModel) {
      _videoStartFailed(context, ref, op, early,
          why: '[ChannelModel.play]: createPlaybackModel returned $model for channel=${this!.id}');
      return;
    }

    await _playVideo(
      context,
      startPosition: Duration.zero,
      current: model.copyWith(
        channel: this,
      ),
      ref: ref,
      cancelOperation: op,
      early: early,
    );
  }
}

extension AudioModelAudioPlayback on AudioModel? {
  Future<void> play(
    BuildContext context,
    WidgetRef ref, {
    Duration? startPosition,
    bool showPlaybackOption = false,
  }) async {
    final audio = this;
    if (audio == null) return;

    final queue = await _fetchAudioTrackQueue(audio, ref);
    if (queue.isEmpty) {
      FladderSnack.show(context.localized.unableToPlayMedia, context: context);
      return;
    }

    final currentIndex = queue.indexWhere((element) => element.id == audio.id).clamp(0, queue.length - 1);
    final op = CancelableOperation.fromFuture(ref.read(playbackModelHelper).createPlaybackModel(
          context,
          audio,
          libraryQueue: queue,
          showPlaybackOptions: showPlaybackOption,
          startPosition: startPosition,
        ));

    final model = await op.valueOrCancellation(null);
    if (op.isCanceled || model == null) {
      if (!op.isCanceled && !showPlaybackOption) {
        FladderSnack.show(context.localized.unableToPlayMedia, context: context);
      }
      return;
    }

    final actualStartPosition = startPosition ?? await model.startDuration() ?? Duration.zero;

    await ref.read(videoPlayerProvider.notifier).loadAudioPlaybackItem(
          model,
          queue,
          currentIndex,
          actualStartPosition,
        );
  }
}

extension PlayQueueSource on PlaybackQueueSource? {
  Future<void> play(
    BuildContext context,
    WidgetRef ref, {
    Duration? startPosition,
    bool showPlaybackOption = false,
  }) async {
    final queueSource = this;
    if (queueSource == null) return;

    final queue = await queueSource.fetchQueue(ref.read);
    if (queue.isEmpty) {
      FladderSnack.show(context.localized.unableToPlayMedia, context: context);
      return;
    }

    final op = CancelableOperation.fromFuture(ref.read(playbackModelHelper).createPlaybackModel(
          context,
          queue.firstOrNull,
          libraryQueue: queue,
          queueSource: queueSource,
          showPlaybackOptions: showPlaybackOption,
          startPosition: startPosition,
        ));

    final model = await op.valueOrCancellation(null);
    if (op.isCanceled || model == null) {
      if (!op.isCanceled && !showPlaybackOption) {
        FladderSnack.show(context.localized.unableToPlayMedia, context: context);
      }
      return;
    }

    final currentIndex = queue.indexWhere((element) => element.id == model.item.id).clamp(0, queue.length - 1);
    final actualStartPosition = startPosition ?? await model.startDuration() ?? Duration.zero;

    await ref.read(videoPlayerProvider.notifier).loadAudioPlaybackItem(
          model,
          queue,
          currentIndex,
          actualStartPosition,
        );
  }
}

extension ArtistModelLatestTracksPlayback on ArtistModel? {
  Future<void> playLatestTracks(
    BuildContext context,
    WidgetRef ref, {
    AudioModel? startTrack,
    Duration? startPosition,
    bool showPlaybackOption = false,
    bool? shuffleEnabled,
  }) async {
    final artist = this;
    if (artist == null) return;

    if (shuffleEnabled != null) {
      ref.read(mediaPlaybackProvider.notifier).update((s) => s.copyWith(shuffleEnabled: shuffleEnabled));
    }

    final queueSource = ArtistCatalogQueueSource(artistId: artist.id, limit: 300);
    final queue = await queueSource.fetchQueue(ref.read);

    if (queue.isEmpty) {
      FladderSnack.show(context.localized.unableToPlayMedia, context: context);
      return;
    }

    final selectedItem = startTrack != null
        ? queue.firstWhereOrNull((element) => element.id == startTrack.id) ?? queue.first
        : (shuffleEnabled == true && queue.length > 1)
            ? queue[Random().nextInt(queue.length)]
            : queue.first;
    final currentIndex = queue.indexWhere((element) => element.id == selectedItem.id).clamp(0, queue.length - 1);

    final op = CancelableOperation.fromFuture(ref.read(playbackModelHelper).createPlaybackModel(
          context,
          selectedItem,
          libraryQueue: queue,
          queueSource: queueSource,
          showPlaybackOptions: showPlaybackOption,
          startPosition: startPosition,
        ));

    final model = await op.valueOrCancellation(null);
    if (op.isCanceled || model == null) {
      if (!op.isCanceled && !showPlaybackOption) {
        FladderSnack.show(context.localized.unableToPlayMedia, context: context);
      }
      return;
    }

    final actualStartPosition = startPosition ?? await model.startDuration() ?? Duration.zero;

    await ref.read(videoPlayerProvider.notifier).loadAudioPlaybackItem(
          model,
          queue,
          currentIndex,
          actualStartPosition,
        );
  }
}

extension AudioModelListPlayback on List<AudioModel> {
  Future<void> play(
    BuildContext context,
    WidgetRef ref, {
    Duration? startPosition,
    bool showPlaybackOption = false,
  }) async {
    if (isEmpty) return;

    final queue = cast<ItemBaseModel>().toList();

    final op = CancelableOperation.fromFuture(ref.read(playbackModelHelper).createPlaybackModel(
          context,
          queue.first,
          libraryQueue: queue,
          showPlaybackOptions: showPlaybackOption,
          startPosition: startPosition,
        ));

    final model = await op.valueOrCancellation(null);
    if (op.isCanceled || model == null) {
      if (!op.isCanceled && !showPlaybackOption) {
        FladderSnack.show(context.localized.unableToPlayMedia, context: context);
      }
      return;
    }

    final actualStartPosition = startPosition ?? await model.startDuration() ?? Duration.zero;

    await ref.read(videoPlayerProvider.notifier).loadAudioPlaybackItem(
          model,
          queue,
          0,
          actualStartPosition,
        );
  }
}

extension AlbumModelInstantMixPlayback on AlbumModel? {
  Future<void> play(
    BuildContext context,
    WidgetRef ref, {
    Duration? startPosition,
    bool showPlaybackOption = false,
  }) async {
    final album = this;
    if (album == null) return;

    final queue = await _fetchAlbumQueue(album, ref);
    if (queue.isEmpty) {
      FladderSnack.show(context.localized.unableToPlayMedia, context: context);
      return;
    }

    final op = CancelableOperation.fromFuture(ref.read(playbackModelHelper).createPlaybackModel(
          context,
          queue.first,
          libraryQueue: queue,
          showPlaybackOptions: showPlaybackOption,
          startPosition: startPosition,
        ));

    final model = await op.valueOrCancellation(null);
    if (op.isCanceled || model == null) {
      if (!op.isCanceled && !showPlaybackOption) {
        FladderSnack.show(context.localized.unableToPlayMedia, context: context);
      }
      return;
    }

    final currentIndex = queue.indexWhere((element) => element.id == model.item.id).clamp(0, queue.length - 1);
    final actualStartPosition = startPosition ?? await model.startDuration() ?? Duration.zero;

    await ref.read(videoPlayerProvider.notifier).loadAudioPlaybackItem(
          model,
          queue,
          currentIndex,
          actualStartPosition,
        );
  }

  Future<void> playInstantMix(
    BuildContext context,
    WidgetRef ref, {
    Duration? startPosition,
    bool showPlaybackOption = false,
  }) async {
    final album = this;
    if (album == null) return;

    await _playInstantMix(
      context,
      ref,
      queueSource: AlbumInstantMixQueueSource(albumId: album.id, limit: 50),
      startPosition: startPosition,
      showPlaybackOption: showPlaybackOption,
    );
  }

  Future<void> addToQueue(BuildContext context, WidgetRef ref) async {
    final album = this;
    if (album == null) return;

    final queue = await _fetchAlbumQueue(album, ref);
    if (queue.isEmpty) {
      FladderSnack.show(context.localized.unableToPlayMedia, context: context);
      return;
    }

    await ref.read(videoPlayerProvider.notifier).addToTemporaryQueue(queue);
    if (context.mounted) {
      FladderSnack.show(context.localized.addedToQueue(queue.length), context: context);
    }
  }
}

extension ArtistModelInstantMixPlayback on ArtistModel? {
  Future<void> playInstantMix(
    BuildContext context,
    WidgetRef ref, {
    Duration? startPosition,
    bool showPlaybackOption = false,
  }) async {
    final artist = this;
    if (artist == null) return;

    await _playInstantMix(
      context,
      ref,
      queueSource: ArtistInstantMixQueueSource(artistId: artist.id, limit: 50),
      startPosition: startPosition,
      showPlaybackOption: showPlaybackOption,
    );
  }
}

extension AudioModelInstantMixPlayback on AudioModel? {
  Future<void> playInstantMix(
    BuildContext context,
    WidgetRef ref, {
    Duration? startPosition,
    bool showPlaybackOption = false,
  }) async {
    final audio = this;
    if (audio == null) return;

    await _playInstantMix(
      context,
      ref,
      queueSource: AudioInstantMixQueueSource(audioId: audio.id, limit: 50),
      startPosition: startPosition,
      showPlaybackOption: showPlaybackOption,
    );
  }
}

extension AudioModelAddToQueue on AudioModel? {
  Future<void> addToQueue(BuildContext context, WidgetRef ref) async {
    final audio = this;
    if (audio == null) return;

    await ref.read(videoPlayerProvider.notifier).addToTemporaryQueue([audio]);
    FladderSnack.show(context.localized.addedToQueue(1), context: context);
  }
}

extension ArtistModelAddToQueue on ArtistModel? {
  Future<void> addToQueue(BuildContext context, WidgetRef ref) async {
    final artist = this;
    if (artist == null) return;

    final queueSource = ArtistCatalogQueueSource(artistId: artist.id, limit: 300);
    final queue = await queueSource.fetchQueue(ref.read);

    if (queue.isEmpty) {
      FladderSnack.show(context.localized.unableToPlayMedia, context: context);
      return;
    }

    await ref.read(videoPlayerProvider.notifier).addToTemporaryQueue(queue);
    if (context.mounted) {
      FladderSnack.show(context.localized.addedToQueue(queue.length), context: context);
    }
  }
}

Future<List<ItemBaseModel>> _fetchAlbumQueue(AlbumModel album, WidgetRef ref) async {
  final response = await ref.read(jellyApiProvider).itemsGet(
        parentId: album.id,
        includeItemTypes: [BaseItemKind.audio],
        enableUserData: true,
        enableImages: true,
        imageTypeLimit: 1,
        fields: [ItemFields.primaryimageaspectratio, ItemFields.mediasources, ItemFields.mediastreams],
        sortBy: [ItemSortBy.sortname, ItemSortBy.parentindexnumber],
        sortOrder: [SortOrder.ascending],
        limit: 200,
      );

  final tracks = response.body?.items.whereType<AudioModel>().toList() ?? [];
  return tracks;
}

Future<List<ItemBaseModel>> _fetchAudioTrackQueue(AudioModel audio, WidgetRef ref) async {
  final albumId = audio.albumId ?? audio.parentId;
  if (albumId == null || albumId.isEmpty) {
    return [audio];
  }

  final response = await ref.read(jellyApiProvider).itemsGet(
        parentId: albumId,
        includeItemTypes: [BaseItemKind.audio],
        enableUserData: true,
        enableImages: true,
        imageTypeLimit: 1,
        fields: [ItemFields.primaryimageaspectratio, ItemFields.mediasources, ItemFields.mediastreams],
        sortBy: [ItemSortBy.sortname, ItemSortBy.parentindexnumber],
        sortOrder: [SortOrder.ascending],
        limit: 200,
      );

  final tracks = response.body?.items.whereType<AudioModel>().toList() ?? [];

  if (tracks.isEmpty) {
    return [audio];
  }
  return tracks;
}

Future<void> _playInstantMix(
  BuildContext context,
  WidgetRef ref, {
  required PlaybackQueueSource queueSource,
  Duration? startPosition,
  bool showPlaybackOption = false,
}) async {
  final queue = await queueSource.fetchQueue(ref.read);
  if (queue.isEmpty) {
    FladderSnack.show(context.localized.unableToPlayMedia, context: context);
    return;
  }

  final op = CancelableOperation.fromFuture(ref.read(playbackModelHelper).createPlaybackModel(
        context,
        queue.first,
        libraryQueue: queue,
        queueSource: queueSource,
        showPlaybackOptions: showPlaybackOption,
        startPosition: startPosition,
      ));

  final model = await op.valueOrCancellation(null);
  if (op.isCanceled || model == null) {
    if (!op.isCanceled && !showPlaybackOption) {
      FladderSnack.show(context.localized.unableToPlayMedia, context: context);
    }
    return;
  }

  final currentIndex = queue.indexWhere((element) => element.id == model.item.id).clamp(0, queue.length - 1);
  final actualStartPosition = startPosition ?? await model.startDuration() ?? Duration.zero;

  await ref.read(videoPlayerProvider.notifier).loadAudioPlaybackItem(
        model,
        queue,
        currentIndex,
        actualStartPosition,
      );
}

extension ItemBaseModelExtensions on ItemBaseModel? {
  Future<void> play(
    BuildContext context,
    WidgetRef ref, {
    Duration? startPosition,
    bool showPlaybackOption = false,

    /// Play the downloaded copy if there is one, even with the server in
    /// reach; see [PlaybackModelHelper.createPlaybackModel].
    bool preferDownloaded = false,
  }) async =>
      switch (this) {
        PhotoAlbumModel album => album.play(context, ref),
        AlbumModel album => album.play(context, ref),
        AudioModel audio => audio.play(context, ref),
        ArtistModel artist => artist.playLatestTracks(context, ref),
        PlaylistModel playlist => playlist.play(
            context,
            ref,
            startPosition: startPosition,
            showPlaybackOption: showPlaybackOption,
          ),
        BookModel book => book.play(context, ref),
        ChannelModel channel => channel.play(context, ref),
        _ => _default(
            context,
            this,
            ref,
            startPosition: startPosition,
            showPlaybackOption: showPlaybackOption,
            preferDownloaded: preferDownloaded,
          ),
      };

  Future<void> _default(
    BuildContext context,
    ItemBaseModel? itemModel,
    WidgetRef ref, {
    Duration? startPosition,
    bool showPlaybackOption = false,
    bool preferDownloaded = false,
  }) async {
    if (itemModel == null) return;

    // Last played from a collection's page: it plays on in that queue, and
    // belongs to that collection. Otherwise a film on its own still belongs
    // to its collection, for the languages remembered there; anything else
    // played on its own belongs to nothing.
    final remembered = ref.read(rememberedQueuesProvider).containing(itemModel.id);
    if (remembered != null) {
      ref.read(playbackOriginProvider.notifier).state = remembered.scope;
    } else {
      await _setOriginFromCollection(itemModel, ref);
    }

    // Already playing this, minimized: bring it back rather than start it
    // over. Only for a plain play - a position or a choice of playback type
    // is a request to load it afresh. Before the SyncPlay branch on purpose:
    // in a group this used to set the group's queue to the item it was
    // already playing, which threw everyone back to that queue's position.
    if (startPosition == null && !showPlaybackOption && await _resumeIfCurrent(context, itemModel, ref)) return;

    // When SyncPlay is active, delegate to SyncPlay queue management.
    // _startPlayback (triggered by the server's PlayQueue response)
    // handles player init and route opening.
    final isSyncPlayActive = ref.read(isSyncPlayActiveProvider);
    if (isSyncPlayActive) {
      await _playSyncPlay(context, itemModel, ref, startPosition: startPosition);
      return;
    }

    final modelTimer = Stopwatch()..start();
    final op = CancelableOperation.fromFuture(ref.read(playbackModelHelper).createPlaybackModel(
          context,
          itemModel,
          showPlaybackOptions: showPlaybackOption,
          startPosition: startPosition,
          startAheadOfFullItem: !preferDownloaded,
          preferDownloaded: preferDownloaded,
        ));

    // Nothing while the choice of direct or transcode is still being asked:
    // a loader under that dialog says something is already being launched,
    // and on a pad it took the focus and could not be sent away.
    final early = !showPlaybackOption ? _showVideoLoading(context, ref, op, itemModel) : null;

    final model = await op.valueOrCancellation(null);
    _playbackLog.info('play: playback model ready after ${modelTimer.elapsedMilliseconds}ms');
    if (op.isCanceled || model == null) {
      // Cancelled from the choice of direct or transcode, nothing to say.
      _videoStartFailed(context, ref, op, early,
          why: '[ItemBaseModel._default]: createPlaybackModel returned null for item=${itemModel.id}',
          quiet: showPlaybackOption);
      return;
    }

    final actualStartPosition = startPosition ?? await model.startDuration() ?? Duration.zero;

    // Started before the player opens, not after: [_playVideo] returns only
    // once the player is left again, and a queue put back then was never
    // seen. Each waits for the item to be the one playing.
    final container = ProviderScope.containerOf(context, listen: false);
    unawaited(remembered != null
        ? _restoreRememberedQueue(remembered, model.item, container)
        : _queueRestOfCollection(model.item, container));
    await _playVideo(
      context,
      startPosition: actualStartPosition,
      current: model,
      ref: ref,
      cancelOperation: op,
      early: early,
    );
  }
}

/// The player page, opened at once as the loader of a video about to play,
/// rather than a loading card over the page it was picked from: a card and
/// then the page were two things to draw for one wait, and the card's
/// barrier darkened a film playing on in its floating window as if it had
/// stopped. Back on the page, or its close, cancels.
///
/// Over a film playing minimized, that film is paused, not stopped: only
/// once what is coming is ready to play does it take the film's place (see
/// [VideoPlayerNotifier.loadPlaybackItem], which reports the film stopped).
/// Cancelled or failed before then, the film is minimized again and plays on.
class _EarlyPlayer {
  _EarlyPlayer._(this.opening, this.route, {required this.pausedReplaced});

  final PlayerOpening opening;

  /// Completes when the page is left.
  final Future<void> route;

  /// Whether what played before was playing, and was paused for this.
  final bool pausedReplaced;

  /// Set once the load has begun: what played before is being stopped, and
  /// is not to be played on.
  bool loading = false;

  /// Opens the page for [item], or answers null where a loading card is
  /// shown instead (see [_showVideoLoading]):
  /// - the native player, an activity of its own: a page opened ahead of it
  ///   would only flash up behind it;
  /// - a SyncPlay group, where the server's answer starts every member and
  ///   that start opens the page (see `_startPlayback`);
  /// - casting, where the page is the receiver's remote and is built off its
  ///   state, and pausing what played before would pause the receiver;
  /// - the page already open: there is nothing to open.
  static _EarlyPlayer? open(BuildContext context, WidgetRef ref, CancelableOperation op, {ItemBaseModel? item}) {
    if (ref.read(videoPlayerSettingsProvider).wantedPlayer == PlayerOptions.nativePlayer) return null;
    if (ref.read(isSyncPlayActiveProvider)) return null;
    if (ref.read(isVideoPlayerRouteOpenProvider)) return null;
    final player = ref.read(videoPlayerProvider);
    if (player.isCasting) return null;

    final replacing = ref.read(playBackModel);
    final pause = replacing != null && ref.read(mediaPlaybackProvider).playing;
    if (pause) unawaited(player.pause());
    final opening = PlayerOpening(item, replacing: replacing);
    ref.read(playerOpeningProvider.notifier).state = opening;
    final route = Navigator.of(context, rootNavigator: true).push(VideoPlayerRoute());
    // Left before the video got there: what it was waiting for is not wanted.
    route.whenComplete(() {
      if (!op.isCompleted && !op.isCanceled) op.cancel();
      try {
        if (identical(ref.read(playerOpeningProvider), opening)) ref.read(playerOpeningProvider.notifier).state = null;
      } catch (_) {
        // The page it was started from is gone, and the providers with it.
      }
    });
    return _EarlyPlayer._(opening, route, pausedReplaced: pause);
  }

  /// The video is on the page: the opening is over.
  void arrived(WidgetRef ref) {
    if (identical(ref.read(playerOpeningProvider), opening)) ref.read(playerOpeningProvider.notifier).state = null;
  }

  /// Takes the page down for a video that is not coming, and puts back what
  /// played before, minimized, as it was.
  void end(BuildContext context, WidgetRef ref) {
    arrived(ref);
    final model = ref.read(playBackModel);
    if (model == null) {
      ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(state: VideoPlayerState.disposed));
    } else if (identical(model, opening.replacing) && !loading && pausedReplaced) {
      unawaited(ref.read(videoPlayerProvider).play());
    }
    if (!context.mounted) return;
    Navigator.of(context, rootNavigator: true).popUntil((route) => route is! VideoPlayerRoute);
  }
}

/// What says a video is on its way: the player page, opened at once (see
/// [_EarlyPlayer]), or where that cannot be, the loading card. Null for the
/// card.
_EarlyPlayer? _showVideoLoading(BuildContext context, WidgetRef ref, CancelableOperation op, ItemBaseModel? item) {
  final early = _EarlyPlayer.open(context, ref, op, item: item);
  if (early == null) _showLoadingIndicator(context, item, op);
  return early;
}

/// A video start that came to nothing before it got to the player: the page
/// opened for it goes, or the card, and unless it was cancelled - or [quiet] -
/// the snack says it could not be played. [why] goes to the log.
void _videoStartFailed(
  BuildContext context,
  WidgetRef ref,
  CancelableOperation op,
  _EarlyPlayer? early, {
  required String why,
  bool quiet = false,
}) {
  early?.end(context, ref);
  if (op.isCanceled || !context.mounted) return;
  _closeLoadingDialog(context);
  if (quiet) return;
  log('unableToPlayMedia $why');
  FladderSnack.show(context.localized.unableToPlayMedia, context: context);
}

/// Whether [itemId] is (or within a while becomes) what plays.
Future<bool> _onceItemPlays(ProviderContainer container, String itemId) {
  if (container.read(playBackModel)?.item.id == itemId) return Future.value(true);
  final playing = Completer<bool>();
  final subscription = container.listen(playBackModel, (_, model) {
    if (model?.item.id == itemId && !playing.isCompleted) playing.complete(true);
  });
  return playing.future.timeout(const Duration(seconds: 30), onTimeout: () => false).whenComplete(subscription.close);
}

/// Puts back the queue [item] last played in from its collection's page, in
/// the order it had then. What has gone from the server since is left out.
Future<void> _restoreRememberedQueue(RememberedQueue remembered, ItemBaseModel item, ProviderContainer ref) async {
  try {
    final items = await _rememberedItems(remembered, ref);
    if (items.length < 2 || !items.any((found) => found.id == item.id)) {
      _playbackLog.info('play: remembered queue of ${remembered.scope.name} no longer holds ${item.name}');
      return;
    }
    if (!await _onceItemPlays(ref, item.id)) {
      _playbackLog.info('play: ${item.name} did not start; its queue was not put back');
      return;
    }
    ref.read(videoPlayerProvider.notifier).adoptQueue(items, forItemId: item.id, replace: true);
    ref.read(rememberedQueuesProvider).touch(remembered);
    _playbackLog.info('play: ${item.name} back in the queue of ${remembered.scope.name} (${items.length})');
  } catch (error) {
    _playbackLog.info('play: could not restore the queue of ${remembered.scope.name}: $error');
  }
}

/// What of [remembered] is still on the server and playable, in its order.
Future<List<ItemBaseModel>> _rememberedItems(RememberedQueue remembered, ProviderContainer ref) async {
  // A few dozen ids a request: a collection of shows can run to hundreds
  // of episodes, more than one request line holds.
  final chunks = remembered.itemIds.slices(80).toList();
  final fetched = await chunks.mapConcurrent(4, (ids) async {
    final response = await ref.read(jellyApiProvider).itemsGet(
      ids: ids,
      fields: const [ItemFields.primaryimageaspectratio, ItemFields.parentid, ItemFields.providerids],
    );
    return response.body?.items ?? const <ItemBaseModel>[];
  });
  final byId = {for (final found in fetched.expand((items) => items)) found.id: found};
  return remembered.itemIds.map((id) => byId[id]).nonNulls.where((found) => found.playAble).toList();
}

/// The queue a film plays in when it is played on its own: the one it was
/// last played in from its collection's page, or else the rest of its
/// collection. Empty when it is in neither, or when they no longer hold it.
///
/// For a SyncPlay group, which is handed its whole queue up front; on its
/// own a film plays at once and the queue is put around it afterwards.
Future<List<ItemBaseModel>> _filmQueue(MovieModel film, ProviderContainer ref) async {
  try {
    final remembered = ref.read(rememberedQueuesProvider).containing(film.id);
    if (remembered != null) {
      final items = await _rememberedItems(remembered, ref);
      if (items.length >= 2 && items.any((item) => item.id == film.id)) {
        ref.read(rememberedQueuesProvider).touch(remembered);
        return items;
      }
    }
    final collection = await ref.read(filmCollectionsProvider).collectionOf(film);
    if (collection == null) return const [];
    final items = await ref.read(filmCollectionsProvider).playableIn(collection.id);
    return items.length >= 2 && items.any((item) => item.id == film.id) ? items : const [];
  } catch (error) {
    _playbackLog.info('play: no queue for ${film.name} in the group: $error');
    return const [];
  }
}

/// Sets [playbackOriginProvider] to the collection [item] is in, when it is a
/// film in one, and answers with that collection. Usually a single cached
/// lookup; playback does not wait more than a moment for it - the origin is
/// filled in once it comes, for the offer to remember a language change.
Future<({String id, String name})?> _setOriginFromCollection(ItemBaseModel item, WidgetRef ref) async {
  final origin = ref.read(playbackOriginProvider.notifier);
  origin.state = null;
  if (item is! MovieModel) return null;
  final lookup = ref.read(filmCollectionsProvider).collectionOf(item).catchError((Object _) => null);
  unawaited(lookup.then((collection) {
    if (collection == null) return;
    // Only if nothing else has been played since.
    final playing = ref.read(playBackModel)?.item.id;
    if (origin.state != null || (playing != null && playing != item.id)) return;
    origin.state = LanguageScope(id: collection.id, name: collection.name, kind: LanguageScopeKind.collection);
  }));
  return lookup.timeout(const Duration(milliseconds: 400), onTimeout: () => null);
}

/// A film played on its own goes on with the rest of its collection, the way
/// an episode goes on with its show: its collection becomes the queue around
/// it, once it plays. Left alone when it already plays in a queue.
Future<void> _queueRestOfCollection(ItemBaseModel film, ProviderContainer ref) async {
  if (film is! MovieModel) return;
  try {
    final collection = await ref.read(filmCollectionsProvider).collectionOf(film);
    if (collection == null) return;
    final items = await ref.read(filmCollectionsProvider).playableIn(collection.id);
    if (items.length < 2 || !items.any((item) => item.id == film.id)) return;
    if (!await _onceItemPlays(ref, film.id)) return;
    ref.read(videoPlayerProvider.notifier).adoptQueue(items, forItemId: film.id);
    _playbackLog.info('play: ${film.name} queued with the rest of ${collection.name} (${items.length})');
  } catch (error) {
    _playbackLog.info('play: no collection queue for ${film.name}: $error');
  }
}

/// Play item through SyncPlay - sets the queue and lets SyncPlay
/// handle synchronized playback. Mirrors the local playback path by
/// showing the same loader dialog so the user knows the request was
/// accepted while the server distributes the new queue and our own
/// `_startPlayback` runs.
Future<void> _playSyncPlay(
  BuildContext context,
  ItemBaseModel itemModel,
  WidgetRef ref, {
  Duration? startPosition,
}) async {
  // Build the full play queue so episodes are sent to the group WITH their
  // series context. The local playback path builds this via
  // createPlaybackModel -> collectQueue; the SyncPlay path must match it.
  // A lone single-episode queue is not started by the official Jellyfin
  // clients (e.g. the webOS TV app) even though movies — naturally
  // single-item — work fine. Movies return an empty seriesQueue and fall
  // back to a single item.
  final helper = ref.read(playbackModelHelper);

  // The loader goes up before the queue is fetched, not after: the fetch is
  // a round trip, and the tap felt dead for the whole of it.
  final notifier = ref.read(syncPlayProvider.notifier);
  final pending = notifier.awaitNextStartPlayback(
    timeout: const Duration(seconds: 20),
  );
  final op = CancelableOperation.fromFuture(pending);
  _showLoadingIndicator(context, itemModel, op, autoCloseOnComplete: true);

  final List<ItemBaseModel> seriesQueue = await helper.collectQueue(itemModel);
  // A film goes on with its collection, the way it does outside a group -
  // there the queue is put around it once it plays, here the group is
  // handed the whole of it, or every member's film ended in nothing.
  final List<ItemBaseModel> queue = seriesQueue.isEmpty && itemModel is MovieModel && context.mounted
      ? await _filmQueue(itemModel, ProviderScope.containerOf(context, listen: false))
      : seriesQueue;

  // Series/Season tiles resolve to their next-up episode (mirrors
  // createPlaybackModel's firstItemToPlay switch).
  ItemBaseModel target = itemModel;
  if (itemModel is SeriesModel || itemModel is SeasonModel) {
    final resolved = seriesQueue.whereType<EpisodeModel>().toList().nextUp;
    if (resolved != null) target = resolved;
  }

  final List<String> itemIds = queue.isNotEmpty ? queue.map((e) => e.id).toList() : [target.id];
  final int playingItemPosition =
      queue.isNotEmpty ? queue.indexWhere((e) => e.id == target.id).clamp(0, itemIds.length - 1) : 0;

  // Fall back to the resolved item's saved resume position (mirrors the local
  // path's `model.startDuration()`) so "Continue Watching" resumes mid-item
  // for the whole group instead of restarting from 0. Previously, every play
  // that didn't pass an explicit startPosition sent startPositionTicks: 0.
  final effectiveStart = startPosition ?? target.userData.playBackPosition;
  final startPositionTicks = secondsToTicks(effectiveStart.inMilliseconds / 1000);

  // Loading starts here, alongside the queue's trip to the server and back,
  // rather than after it.
  notifier.prepareStart(target, effectiveStart, queue: queue);

  final queueAccepted = await notifier.setNewQueue(
    itemIds: itemIds,
    playingItemPosition: playingItemPosition,
    startPositionTicks: startPositionTicks,
  );

  // setNewQueue is debounced server-side to avoid two participants
  // racing the same request. When suppressed there is no PlayQueue
  // broadcast and no `_startPlayback`, so awaiting it would always time
  // out 20s later with a misleading "unable to play" snack. Cancel the
  // pending wait and treat it as a successful no-op (the playback is
  // already in flight from another participant or our own previous
  // click).
  if (!queueAccepted) {
    log('SyncPlay: _playSyncPlay short-circuited - setNewQueue debounced '
        'or rejected for item=${itemModel.id}');
    if (!op.isCanceled) {
      await op.cancel();
    }
    // Op is cancelled so the auto-close listener on the dialog won't
    // fire (CancelableOperation.value never completes after cancel).
    // No player route has been pushed yet (no PlayQueue → no
    // _startPlayback), so popping the root navigator here safely closes
    // just the loader dialog.
    if (context.mounted) {
      try {
        _closeLoadingDialog(context);
      } catch (_) {}
    }
    return;
  }

  final ok = await op.valueOrCancellation(false) ?? false;
  // Loading dialog auto-closes via _LoadIndicatorCancelable when [op]
  // completes; do not pop the root navigator manually here, otherwise we
  // may pop the player route that `_startPlayback` pushed on top of the
  // dialog.
  if (!op.isCanceled && !ok && context.mounted) {
    log('unableToPlayMedia [_playSyncPlay]: '
        'awaitNextStartPlayback returned false for item=${itemModel.id}');
    FladderSnack.show(context.localized.unableToPlayMedia, context: context);
  }
}

/// How many series/albums to expand into their episodes or tracks at a time.
/// Playing a whole library used to request every one of them at once, which
/// hangs the app long before the queue is ready.
const _libraryExpandConcurrency = 5;

extension ItemBaseModelsBooleans on List<ItemBaseModel> {
  /// Plays these in order - or mixed, with [shuffle] - with a show standing
  /// for its episodes. [startPosition] and [showPlaybackOptions] apply to the
  /// first, as they do to a single item's play.
  Future<void> playLibraryItems(
    BuildContext context,
    WidgetRef ref, {
    bool shuffle = false,
    Duration? startPosition,
    bool showPlaybackOptions = false,

    /// The collection or playlist these are, for languages remembered there.
    LanguageScope? origin,
  }) async {
    if (isEmpty) return;
    ref.read(playbackOriginProvider.notifier).state = origin;

    final op = CancelableOperation.fromFuture(Future(() async {
      final newList = await mapConcurrent(_libraryExpandConcurrency, (element) async {
        switch (element.type) {
          case FladderItemType.series:
            return await ref.read(jellyApiProvider).fetchEpisodeFromShow(seriesId: element.id);
          default:
            return [element];
        }
      });

      var expandedList =
          newList.expand((element) => element).toList().where((element) => element.playAble).toList().uniqueBy(
                (value) => value.id,
              );

      if (shuffle) {
        expandedList.shuffle();
      }

      // If in SyncPlay group, set the queue via SyncPlay
      final isSyncPlayActive = ref.read(isSyncPlayActiveProvider);
      if (isSyncPlayActive) {
        _closeLoadingDialog(context); // Pop loading indicator
        final first = expandedList.firstOrNull;
        if (first == null) return (null, expandedList);
        final ids = expandedList.map((e) => e.id).toList();
        final syncPlay = ref.read(syncPlayProvider.notifier);
        // With the whole list, as a play outside a group has it: the model
        // made for the first item used to know only itself, and every
        // member's queue showed what played and what came next at most.
        syncPlay.prepareStart(first, startPosition ?? Duration.zero, queue: expandedList);
        // Remembered as it would be outside a group, before the group takes it.
        if (origin != null) ref.read(rememberedQueuesProvider).remember(origin, ids);
        await syncPlay.setNewQueue(
          itemIds: ids,
          playingItemPosition: 0,
          startPositionTicks: startPosition?.toRuntimeTicks ?? 0,
        );
        return (null, expandedList);
      }

      PlaybackModel? model = await ref.read(playbackModelHelper).createPlaybackModel(
            context,
            expandedList.firstOrNull,
            libraryQueue: expandedList,
            startPosition: startPosition,
            showPlaybackOptions: showPlaybackOptions,
          );

      return (model, expandedList);
    }));

    // Shuffled, what plays first is not known until the list is in.
    final early = _showVideoLoading(context, ref, op, shuffle ? null : firstOrNull);

    final result = await op.valueOrCancellation(null);
    if (op.isCanceled || result == null) {
      _videoStartFailed(context, ref, op, early,
          why: '[playLibraryItems]: aggregated playback result was null (items=$length)');
      return;
    }

    final PlaybackModel? model = result.$1;
    final List<ItemBaseModel> expandedList = result.$2;

    // SyncPlay path: queue was set via setNewQueue, no local PlaybackModel
    if (model == null && expandedList.isNotEmpty) {
      if (context.mounted) {
        RefreshState.maybeOf(context)?.refresh();
      }
      return;
    }

    if (origin != null) ref.read(rememberedQueuesProvider).remember(origin, expandedList.map((e) => e.id).toList());

    if (context.mounted) {
      await _playVideo(
        context,
        ref: ref,
        queue: expandedList,
        current: model,
        startPosition: startPosition,
        cancelOperation: op,
        early: early,
      );
      if (context.mounted) {
        RefreshState.maybeOf(context)?.refresh();
      }
    }
  }

  Future<void> playMusicItems(BuildContext context, WidgetRef ref, {bool shuffle = false}) async {
    if (isEmpty) return;

    final op = CancelableOperation.fromFuture(Future(() async {
      final newList = await mapConcurrent(_libraryExpandConcurrency, (element) async {
        switch (element) {
          case AudioModel audio:
            return <ItemBaseModel>[audio];
          case AlbumModel album:
            return await _fetchAlbumQueue(album, ref);
          case ArtistModel artist:
            return await ArtistCatalogQueueSource(artistId: artist.id, limit: 300).fetchQueue(ref.read);
          default:
            return const <ItemBaseModel>[];
        }
      });

      final expandedList =
          newList.expand((element) => element).whereType<AudioModel>().cast<ItemBaseModel>().toList().uniqueBy(
                (value) => value.id,
              );

      if (shuffle) {
        expandedList.shuffle();
      }

      final model = await ref.read(playbackModelHelper).createPlaybackModel(
            context,
            expandedList.firstOrNull,
            libraryQueue: expandedList,
          );

      return (model, expandedList);
    }));

    _showLoadingIndicator(context, null, op);

    final result = await op.valueOrCancellation(null);
    if (op.isCanceled || result == null) {
      if (!op.isCanceled) {
        _closeLoadingDialog(context);
        FladderSnack.show(context.localized.unableToPlayMedia, context: context);
      }
      return;
    }

    final PlaybackModel? model = result.$1;
    final List<ItemBaseModel> expandedList = result.$2;

    if (model == null || expandedList.isEmpty) {
      _closeLoadingDialog(context);
      FladderSnack.show(context.localized.unableToPlayMedia, context: context);
      return;
    }

    final currentIndex =
        expandedList.indexWhere((element) => element.id == model.item.id).clamp(0, expandedList.length - 1);
    final actualStartPosition = await model.startDuration() ?? Duration.zero;

    try {
      _closeLoadingDialog(context);
    } catch (_) {}

    await ref.read(videoPlayerProvider.notifier).loadAudioPlaybackItem(
          model,
          expandedList,
          currentIndex,
          actualStartPosition,
        );

    if (context.mounted) {
      RefreshState.maybeOf(context)?.refresh();
    }
  }
}

/// Closes the loading dialog and nothing else.
///
/// These call sites all mean "close the loader", but a bare pop closes
/// whatever happens to be on top — and the loader is often already gone,
/// because the cancel button closes it itself. That popped the page
/// underneath instead, which is how cancelling left a blank screen.
void _closeLoadingDialog(BuildContext context) {
  try {
    Navigator.of(context, rootNavigator: true).popUntil((route) => route is! RawDialogRoute);
  } catch (e) {
    log('Error closing loading dialog: $e');
  }
}

Future<void> _showLoadingIndicator(
  BuildContext context,
  ItemBaseModel? item,
  CancelableOperation op, {
  bool autoCloseOnComplete = false,
}) async {
  return showDialog(
    barrierDismissible: false,
    useRootNavigator: true,
    // A film playing on minimized is not dimmed with the page: the card is
    // about the page, and the film went dark under it as if it had stopped.
    routeSettings: ModalDim.sparesPlayer,
    context: context,
    // Framed like every other dialog: on a pad the selection stays inside,
    // and back closes it - which cancels what it was waiting for.
    builder: (context) => TvDialogFrame(
      child: _LoadIndicatorCancelable(
        op: op,
        item: item,
        autoCloseOnComplete: autoCloseOnComplete,
      ),
    ),
  );
}

class _LoadIndicatorCancelable extends StatefulWidget {
  final ItemBaseModel? item;
  final CancelableOperation op;
  final bool autoCloseOnComplete;
  const _LoadIndicatorCancelable({
    required this.op,
    this.item,
    this.autoCloseOnComplete = false,
  });

  @override
  State<_LoadIndicatorCancelable> createState() => _LoadIndicatorCancelableState();
}

class _LoadIndicatorCancelableState extends State<_LoadIndicatorCancelable> {
  @override
  void initState() {
    super.initState();
    if (!widget.autoCloseOnComplete) {
      return;
    }
    // Auto-close as soon as the underlying operation finishes. Used by
    // the SyncPlay flow where `_startPlayback` pushes the player route
    // on top of this dialog after the server's PlayQueue update; if the
    // caller popped the root navigator manually after awaiting the op,
    // it would pop the player route instead of this dialog, which would
    // minimize the player and surface a spurious "unable to play" snack.
    widget.op.value.whenComplete(() {
      if (!mounted) {
        return;
      }
      try {
        _closeLoadingDialog(context);
      } catch (_) {}
    });
  }

  @override
  void dispose() {
    // Closed by back or escape rather than the button: nothing else would
    // stop what it was waiting for, and the player would open over whatever
    // the user had moved on to.
    if (!widget.op.isCompleted && !widget.op.isCanceled) {
      try {
        widget.op.cancel();
      } catch (_) {}
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final radius = const BorderRadius.all(Radius.circular(4));

    return LookDialog(
      constraints: const BoxConstraints(
        maxWidth: 450,
        maxHeight: 500,
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          mainAxisSize: MainAxisSize.max,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          spacing: 16,
          children: [
            Expanded(
              child: Row(
                spacing: 16,
                children: [
                  if (widget.item != null)
                    Flexible(
                      child: Container(
                        decoration: FladderTheme.defaultPosterDecoration,
                        clipBehavior: Clip.hardEdge,
                        height: 175,
                        child: AspectRatio(
                          aspectRatio: 0.7,
                          child: SquareProgressIndicator(
                            color: Theme.of(context).colorScheme.primary,
                            strokeCap: StrokeCap.round,
                            strokeWidth: 8,
                            child: Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Container(
                                decoration: BoxDecoration(
                                  borderRadius: radius,
                                  color: Theme.of(context).colorScheme.surfaceContainer,
                                ),
                                foregroundDecoration: BoxDecoration(
                                  borderRadius: radius,
                                  border: Border.all(width: 1, color: Colors.white.withAlpha(45)),
                                ),
                                clipBehavior: Clip.hardEdge,
                                child: FladderImage(
                                  image: widget.item!.getPosters?.primary,
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    )
                  else
                    SquareProgressIndicator(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.start,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        Text(
                          context.localized.loading,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        if (widget.item != null) ...[
                          Text(
                            widget.item!.title,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // On a pad as well - it used to be hidden there, which left a
            // loader that could neither be reached nor sent away, and the
            // pad dead under it.
            LookCloseButton(
              autofocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
              onTap: () {
                try {
                  widget.op.cancel();
                } catch (_) {}
                _closeLoadingDialog(context);
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Lands in the diagnostics file beside the SyncPlay traces.
final _playbackLog = logging.Logger('Playback');

/// Brings a minimized player showing [item] back to full screen. Returns
/// whether it did; false means [item] is not what is playing.
Future<bool> _resumeIfCurrent(BuildContext context, ItemBaseModel item, WidgetRef ref) async {
  final playing = ref.read(playBackModel)?.item;
  if (playing == null || playing.id != item.id) return false;
  if (ref.read(mediaPlaybackProvider).state != VideoPlayerState.minimized) return false;
  _playbackLog.info('play: ${item.name} is already playing; opening the player');
  ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(state: VideoPlayerState.fullScreen));
  await ref.read(videoPlayerProvider.notifier).openPlayer(context);
  if (context.mounted && AdaptiveLayout.of(context).isDesktop && defaultTargetPlatform != TargetPlatform.macOS) {
    fullScreenHelper.closeFullScreen(ref);
  }
  return true;
}

Future<void> _playVideo(
  BuildContext context, {
  required PlaybackModel? current,
  Duration? startPosition,
  List<ItemBaseModel>? queue,
  required WidgetRef ref,
  VoidCallback? onPlayerExit,
  CancelableOperation? cancelOperation,

  /// The player page, when it was opened ahead of [current] (see
  /// [_EarlyPlayer]).
  _EarlyPlayer? early,
}) async {
  final openedRoute = early?.route;
  if (current == null) {
    early?.end(context, ref);
    if (context.mounted) {
      _closeLoadingDialog(context);
      log('unableToPlayMedia [_playVideo]: '
          'current PlaybackModel was null (queue=${queue?.length ?? 0})');
      FladderSnack.show(context.localized.unableToPlayMedia, context: context);
    }
    return;
  }

  if (cancelOperation?.isCanceled ?? false) return;

  // The player page opened ahead of the film, left before the film got
  // there. Back while it loaded left it loading: the setup was done, so
  // nothing was cancelled, and the film came up as sound with no page.
  // Only until the film is up on it: leaving after watching is no cancel.
  var pageLeft = false;
  var watching = false;
  unawaited(openedRoute?.whenComplete(() => pageLeft = !watching));

  final actualStartPosition = startPosition ?? await current.startDuration() ?? Duration.zero;

  final playTimer = Stopwatch()..start();
  early?.loading = true;
  final loadedCorrectly = await ref.read(videoPlayerProvider.notifier).loadPlaybackItem(
        current,
        actualStartPosition,
        openFullScreen: true,
      );
  _playbackLog.info('play: ${current.item.name} loaded in ${playTimer.elapsedMilliseconds}ms');

  /// Past this point the player is loaded and playing, so a cancel has to tear
  /// it down rather than just walk away: returning left the media audible with
  /// no route pushed and no way back to it.
  Future<bool> cancelledAfterLoading() async {
    // A microtask's room for the page's leaving to be heard.
    await Future<void>.delayed(Duration.zero);
    if (!(cancelOperation?.isCanceled ?? false) && !pageLeft) return false;
    _playbackLog.info('play: ${current.item.name} left while loading; stopping it');
    await ref.read(videoPlayerProvider).stop();
    return true;
  }

  early?.arrived(ref);

  if (!loadedCorrectly) {
    early?.end(context, ref);
    if (context.mounted) {
      _closeLoadingDialog(context);
      FladderSnack.show(context.localized.errorOpeningMedia, context: context);
    }
    return;
  }

  if (await cancelledAfterLoading()) return;

  try {
    _closeLoadingDialog(context);
  } catch (_) {}

  if (await cancelledAfterLoading()) return;

  // Opened already: what is left is to wait, as the push would have, for
  // the player to be left.
  if (openedRoute != null) {
    watching = true;
    await openedRoute;
  } else {
    await ref.read(videoPlayerProvider.notifier).openPlayer(context);
  }
  _playbackLog.info('play: player route opened at ${playTimer.elapsedMilliseconds}ms');
  if (AdaptiveLayout.of(context).isDesktop && defaultTargetPlatform != TargetPlatform.macOS) {
    fullScreenHelper.closeFullScreen(ref);
  }

  if (context.mounted) {
    if (await cancelledAfterLoading()) return;
    await context.refreshData();
  }

  onPlayerExit?.call();
}
