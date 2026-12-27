import 'dart:async';
import 'dart:developer';
import 'dart:math' show Random, max, min;

import 'package:async/async.dart';
import 'package:auto_route/auto_route.dart';
import 'package:collection/collection.dart';

import 'package:chudder/jellyfin/row_item_fields.dart';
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
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/book_viewer/book_viewer_screen.dart';
import 'package:chudder/screens/library_search/widgets/library_play_options_.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/duration_extensions.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/item_base_model/loading_cards.dart';
import 'package:chudder/util/item_base_model/starting_play.dart';
import 'package:chudder/util/list_extensions.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/action_site.dart';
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
    final site = ActionSite.of(context);
    final parentRefresh = parentContext == null ? null : ActionSite.of(parentContext);
    var newProvider = provider;

    if (newProvider == null) {
      newProvider = bookDetailsProvider(this?.id ?? "");
      await site.read(bookDetailsProvider(this?.id ?? "").notifier).fetchDetails(this!);
    }

    site.read(bookViewerProvider.notifier).fetchBook(this);
    await openBookViewer(
      site.context,
      newProvider,
      initialPage: currentPage ?? this?.currentPage,
    );
    unawaited(parentRefresh?.refreshOrigin());
    await site.refreshOrigin();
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
    final site = ActionSite.of(context);
    final router = context.router;

    final api = site.read(jellyApiProvider);
    final op = CancelableOperation.fromFuture(api.itemsGet(
        parentId: albumModel.id,
        includeItemTypes: FladderItemType.galleryItem.map((e) => e.dtoKind).expand((e) => e).toList(),
        recursive: true));

    _showLoadingIndicator(context, albumModel, op);

    final getChildItems = await op.valueOrCancellation(null);
    if (op.isCanceled) return;
    _closeLoadingDialog(site.navigator.context);
    if (getChildItems == null) {
      log('unableToPlayMedia [PhotoAlbumModel.play]: '
          'getChildItems was null for album=${albumModel.id}');
      return _unableToPlay(site);
    }

    final photos = getChildItems.body?.items.whereType<PhotoModel>() ?? [];
    if (photos.isEmpty) return;

    await router.push(PhotoViewerRoute(
      items: photos.toList(),
    ));
    await site.refreshOrigin();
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
    final site = ActionSite.of(context);

    final op = CancelableOperation.fromFuture(site.read(playbackModelHelper).createPlaybackModel(
          context,
          this,
          forcedPlaybackType: PlaybackType.tv,
          showPlaybackOptions: false,
          startPosition: Duration.zero,
        ));

    final early = _showVideoLoading(site, op, this);

    final model = await op.valueOrCancellation(null);

    if (op.isCanceled || model is! TvPlaybackModel) {
      _videoStartFailed(site, op, early,
          why: '[ChannelModel.play]: createPlaybackModel returned $model for channel=${this!.id}');
      return;
    }

    await _playVideo(
      site,
      startPosition: Duration.zero,
      current: model.copyWith(
        channel: this,
      ),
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
    final site = ActionSite.of(context);

    await playAudioQueue(
      site,
      await _fetchAudioTrackQueue(audio, site.read),
      first: audio,
      startPosition: startPosition,
      showPlaybackOption: showPlaybackOption,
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
    final site = ActionSite.of(context);

    if (shuffleEnabled != null) {
      site.read(mediaPlaybackProvider.notifier).update((s) => s.copyWith(shuffleEnabled: shuffleEnabled));
    }

    final queueSource = ArtistCatalogQueueSource(artistId: artist.id, limit: 300);
    // In order the first few start it, and the player asks for the rest as it
    // goes. Shuffled, or from one song on, the songs around it count too.
    final fromTheTop =
        startTrack == null && !site.read(mediaPlaybackProvider).shuffleEnabled && !_queueWholeAtStart(site);
    var queue = await queueSource.fetchQueue(site.read, limit: fromTheTop ? _playlistAudioInitialQueueLimit : null);
    // Further into a long catalogue than was asked for: ahead of the rest,
    // not another song in its place.
    if (startTrack != null && !queue.any((track) => track.id == startTrack.id)) queue = [startTrack, ...queue];

    final selectedItem = queue.isEmpty
        ? null
        : startTrack != null
            ? queue.firstWhere((element) => element.id == startTrack.id)
            : (shuffleEnabled == true && queue.length > 1)
                ? queue[Random().nextInt(queue.length)]
                : queue.first;

    await playAudioQueue(
      site,
      queue,
      first: selectedItem,
      queueSource: queueSource,
      startPosition: startPosition,
      showPlaybackOption: showPlaybackOption,
    );
  }
}

/// Plays [track] in the list of songs [source] goes on with, of which the
/// first [shown] were on the page it was picked from: those start it, and the
/// player asks for the rest.
Future<void> playTrackOf(
  ActionSite site,
  AudioModel track, {
  required PlaybackQueueSource source,
  required int shown,
}) async {
  Future<List<ItemBaseModel>> songs({int? limit}) => source.fetchQueue(site.read, limit: limit);
  bool has(List<ItemBaseModel> queue) => queue.any((song) => song.id == track.id);

  final whole = site.read(mediaPlaybackProvider).shuffleEnabled || _queueWholeAtStart(site);
  final (_, first) = await (
    site.read(videoPlayerProvider.notifier).init(),
    songs(limit: whole ? null : shown),
  ).wait;
  var queue = whole || has(first) ? first : await songs();
  if (!has(queue)) queue = [track, ...queue];
  await playAudioQueue(site, queue, first: queue.firstWhere((song) => song.id == track.id), queueSource: source);
}

extension AudioModelListPlayback on List<AudioModel> {
  Future<void> play(
    BuildContext context,
    WidgetRef ref, {
    Duration? startPosition,
    bool showPlaybackOption = false,
  }) async {
    if (isEmpty) return;
    await playAudioQueue(
      ActionSite.of(context),
      cast<ItemBaseModel>().toList(),
      startPosition: startPosition,
      showPlaybackOption: showPlaybackOption,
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
    final site = ActionSite.of(context);

    await playAudioQueue(
      site,
      await _fetchAlbumQueue(album, site.read),
      startPosition: startPosition,
      showPlaybackOption: showPlaybackOption,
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
      ActionSite.of(context),
      queueSource: AlbumInstantMixQueueSource(albumId: album.id, limit: 50),
      startPosition: startPosition,
      showPlaybackOption: showPlaybackOption,
    );
  }

  Future<void> addToQueue(BuildContext context, WidgetRef ref) async {
    final album = this;
    if (album == null) return;
    final site = ActionSite.of(context);
    await _addToQueue(site, await _fetchAlbumQueue(album, site.read));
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
      ActionSite.of(context),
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
      ActionSite.of(context),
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
    await _addToQueue(ActionSite.of(context), [audio]);
  }
}

extension ArtistModelAddToQueue on ArtistModel? {
  Future<void> addToQueue(BuildContext context, WidgetRef ref) async {
    final artist = this;
    if (artist == null) return;
    final site = ActionSite.of(context);

    final queueSource = ArtistCatalogQueueSource(artistId: artist.id, limit: 300);
    await _addToQueue(site, await queueSource.fetchQueue(site.read));
  }
}

/// Says a play could not start, on the page it was started from while that is
/// there and over whatever is showing after.
void _unableToPlay(ActionSite site) => site.snack(site.l10n.unableToPlayMedia);

/// What [op] came to; null when it was cancelled, or failed.
Future<T?> _outcome<T>(CancelableOperation<T?> op) async {
  try {
    return await op.valueOrCancellation(null);
  } catch (error) {
    _playbackLog.info('play: could not be set up: $error');
    return null;
  }
}

/// Puts [queue] after what plays now, and says so.
Future<void> _addToQueue(ActionSite site, List<ItemBaseModel> queue) async {
  if (queue.isEmpty) return _unableToPlay(site);
  await site.read(videoPlayerProvider.notifier).addToTemporaryQueue(queue);
  site.snack(site.l10n.addedToQueue(queue.length));
}

/// The one way a queue of music starts: its playback model made for [first]
/// (the queue's first when null), then loaded at [startPosition] or where it
/// was left. Every audio play goes through here; each used to carry its own
/// copy of these steps, reading the page's ref after every await. Take the
/// [site] before the first await of the caller's own.
Future<void> playAudioQueue(
  ActionSite site,
  List<ItemBaseModel> queue, {
  ItemBaseModel? first,
  PlaybackQueueSource? queueSource,
  Duration? startPosition,
  bool showPlaybackOption = false,
}) async {
  if (queue.isEmpty) return _unableToPlay(site);

  final op = CancelableOperation.fromFuture(site.read(playbackModelHelper).createPlaybackModel(
        site.context,
        first ?? queue.first,
        libraryQueue: queue,
        queueSource: queueSource,
        showPlaybackOptions: showPlaybackOption,
        startPosition: startPosition,
      ));

  final model = await op.valueOrCancellation(null);
  if (op.isCanceled || model == null) {
    if (!op.isCanceled && !showPlaybackOption) _unableToPlay(site);
    return;
  }

  final currentIndex = queue.indexWhere((element) => element.id == model.item.id).clamp(0, queue.length - 1);
  final actualStartPosition = startPosition ?? await model.startDuration() ?? Duration.zero;

  await site.read(videoPlayerProvider.notifier).loadAudioPlaybackItem(
        model,
        queue,
        currentIndex,
        actualStartPosition,
      );
}

Future<List<ItemBaseModel>> _fetchAlbumQueue(AlbumModel album, ProviderReader read) async {
  final response = await read(jellyApiProvider).itemsGet(
        parentId: album.id,
        includeItemTypes: [BaseItemKind.audio],
        enableUserData: true,
        enableImages: true,
        imageTypeLimit: 1,
        fields: rowItemFields(),
        sortBy: [ItemSortBy.sortname, ItemSortBy.parentindexnumber],
        sortOrder: [SortOrder.ascending],
        limit: 200,
      );

  final tracks = response.body?.items.whereType<AudioModel>().toList() ?? [];
  return tracks;
}

Future<List<ItemBaseModel>> _fetchAudioTrackQueue(AudioModel audio, ProviderReader read) async {
  final albumId = audio.albumId ?? audio.parentId;
  if (albumId == null || albumId.isEmpty) {
    return [audio];
  }

  final response = await read(jellyApiProvider).itemsGet(
        parentId: albumId,
        includeItemTypes: [BaseItemKind.audio],
        enableUserData: true,
        enableImages: true,
        imageTypeLimit: 1,
        fields: rowItemFields(),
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
  ActionSite site, {
  required PlaybackQueueSource queueSource,
  Duration? startPosition,
  bool showPlaybackOption = false,
}) async {
  await playAudioQueue(
    site,
    await queueSource.fetchQueue(site.read),
    queueSource: queueSource,
    startPosition: startPosition,
    showPlaybackOption: showPlaybackOption,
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
    final site = ActionSite.of(context);

    // Last played from a collection's page: it plays on in that queue, and
    // belongs to that collection. Otherwise a film on its own still belongs
    // to its collection, for the languages remembered there; anything else
    // played on its own belongs to nothing.
    final remembered = site.read(rememberedQueuesProvider).containing(itemModel.id);
    site.read(playbackOriginProvider.notifier).state = remembered?.scope;
    // Finding the collection can take a request for each one there is. Only
    // languages remembered for one are waited for; without any, it is looked
    // for once the film plays, with the rest of its queue.
    Future<void>? origin;
    if (remembered == null &&
        site.read(languagePreferencesProvider).rememberCollectionsOf(site.read(userProvider)?.id)) {
      origin = _setOriginFromCollection(itemModel, site.container);
    }

    // Already playing this, minimized: bring it back rather than start it
    // over. Only for a plain play - a position or a choice of playback type
    // is a request to load it afresh. Before the SyncPlay branch on purpose:
    // in a group this used to set the group's queue to the item it was
    // already playing, which threw everyone back to that queue's position.
    if (startPosition == null && !showPlaybackOption && _isMinimized(site, itemModel)) {
      if (remembered == null) unawaited(origin ?? _setOriginFromCollection(itemModel, site.container));
      await _resumeMinimized(site, itemModel);
      return;
    }

    // When SyncPlay is active, delegate to SyncPlay queue management.
    // _startPlayback (triggered by the server's PlayQueue response)
    // handles player init and route opening.
    final isSyncPlayActive = site.read(isSyncPlayActiveProvider);
    if (isSyncPlayActive) {
      if (origin != null) {
        await origin;
      } else if (remembered == null) {
        unawaited(_setOriginFromCollection(itemModel, site.container));
      }
      await _playSyncPlay(site, itemModel, startPosition: startPosition);
      return;
    }

    final modelTimer = Stopwatch()..start();
    Future<PlaybackModel?> createModel() => site.read(playbackModelHelper).createPlaybackModel(
          site.context,
          itemModel,
          showPlaybackOptions: showPlaybackOption,
          startPosition: startPosition,
          startAheadOfFullItem: !preferDownloaded,
          preferDownloaded: preferDownloaded,
        );
    // The page is up while the languages are waited for.
    final op = CancelableOperation.fromFuture(origin == null ? createModel() : origin.then((_) => createModel()));

    // Nothing while the choice of direct or transcode is still being asked:
    // a loader under that dialog says something is already being launched,
    // and on a pad it took the focus and could not be sent away.
    final early = !showPlaybackOption ? _showVideoLoading(site, op, itemModel) : null;

    final model = await op.valueOrCancellation(null);
    _playbackLog.info('play: playback model ready after ${modelTimer.elapsedMilliseconds}ms');
    if (op.isCanceled || model == null) {
      // Cancelled from the choice of direct or transcode, nothing to say.
      _videoStartFailed(site, op, early,
          why: '[ItemBaseModel._default]: createPlaybackModel returned null for item=${itemModel.id}',
          quiet: showPlaybackOption);
      return;
    }

    final actualStartPosition = startPosition ?? await model.startDuration() ?? Duration.zero;

    // Started before the player opens, not after: [_playVideo] returns only
    // once the player is left again, and a queue put back then was never
    // seen. Each waits for the item to be the one playing.
    unawaited(remembered != null
        ? _restoreRememberedQueue(remembered, model.item, site.container)
        : _queueRestOfCollection(model.item, site.container));
    await _playVideo(
      site,
      startPosition: actualStartPosition,
      current: model,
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
  static _EarlyPlayer? open(ActionSite site, CancelableOperation op, {ItemBaseModel? item}) {
    if (site.read(videoPlayerSettingsProvider).wantedPlayer == PlayerOptions.nativePlayer) return null;
    if (site.read(isSyncPlayActiveProvider)) return null;
    if (site.read(isVideoPlayerRouteOpenProvider)) return null;
    final player = site.read(videoPlayerProvider);
    if (player.isCasting) return null;

    final replacing = site.read(playBackModel);
    final pause = replacing != null && site.read(mediaPlaybackProvider).playing;
    if (pause) unawaited(player.pause());
    final opening = PlayerOpening(item, replacing: replacing);
    site.read(playerOpeningProvider.notifier).state = opening;
    final route = site.navigator.push(VideoPlayerRoute());
    final early = _EarlyPlayer._(opening, route, pausedReplaced: pause);
    // Left before the video got there: what it was waiting for is not wanted.
    route.whenComplete(() {
      if (!op.isCompleted && !op.isCanceled) op.cancel();
      early.arrived(site);
    });
    return early;
  }

  /// The video is on the page: the opening is over.
  void arrived(ActionSite site) {
    if (identical(site.read(playerOpeningProvider), opening)) site.read(playerOpeningProvider.notifier).state = null;
  }

  /// Takes the page down for a video that is not coming, and puts back what
  /// played before, minimized, as it was.
  void end(ActionSite site) {
    arrived(site);
    final model = site.read(playBackModel);
    if (model == null) {
      site.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(state: VideoPlayerState.disposed));
    } else if (identical(model, opening.replacing) && !loading && pausedReplaced) {
      unawaited(site.read(videoPlayerProvider).play());
    }
    if (!site.navigator.mounted) return;
    site.navigator.popUntil((route) => route is! VideoPlayerRoute);
  }
}

/// What says a video is on its way: the player page, opened at once (see
/// [_EarlyPlayer]), or where that cannot be, the loading card. Null for the
/// card.
_EarlyPlayer? _showVideoLoading(ActionSite site, CancelableOperation op, ItemBaseModel? item) {
  final early = _EarlyPlayer.open(site, op, item: item);
  if (early == null) _showLoadingIndicator(site.context, item, op);
  StartingPlay.waitsFor(op);
  return early;
}

/// A video start that came to nothing before it got to the player: the page
/// opened for it goes, or the card, and unless it was cancelled - or [quiet] -
/// the snack says it could not be played. [why] goes to the log.
void _videoStartFailed(
  ActionSite site,
  CancelableOperation op,
  _EarlyPlayer? early, {
  required String why,
  bool quiet = false,
}) {
  early?.end(site);
  if (op.isCanceled) return;
  _closeLoadingDialog(site.navigator.context);
  if (quiet) return;
  log('unableToPlayMedia $why');
  _unableToPlay(site);
}

/// Waits, though not for ever, until what is loaded has a moving picture: what
/// is asked of the server before then slows the film's own requests.
Future<void> _oncePictureMoves(ProviderContainer container) async {
  bool moves(MediaPlaybackModel state) => state.playing && !state.buffering && !state.awaitingFirstFrame;
  if (moves(container.read(mediaPlaybackProvider))) return;
  final moving = Completer<void>();
  final subscription = container.listen(mediaPlaybackProvider.select(moves), (_, now) {
    if (now && !moving.isCompleted) moving.complete();
  });
  await moving.future.timeout(const Duration(seconds: 10), onTimeout: () {}).whenComplete(subscription.close);
}

/// Whether [itemId] is (or within a while becomes) what plays.
Future<bool> _onceItemPlays(ProviderContainer container, String itemId) =>
    _oncePlays(container, (model) => model.item.id == itemId);

/// Whether what plays is (or within a while becomes) what [wanted] looks for.
Future<bool> _oncePlays(ProviderContainer container, bool Function(PlaybackModel model) wanted) {
  final now = container.read(playBackModel);
  if (now != null && wanted(now)) return Future.value(true);
  final playing = Completer<bool>();
  final subscription = container.listen(playBackModel, (_, model) {
    if (model != null && wanted(model) && !playing.isCompleted) playing.complete(true);
  });
  return playing.future.timeout(const Duration(seconds: 30), onTimeout: () => false).whenComplete(subscription.close);
}

/// [model] with a queue that is the [started] first of a long list, of which
/// [load] fetches the whole once it plays; see [_completeQueue].
PlaybackModel _growing(
  ActionSite site,
  PlaybackModel model,
  List<ItemBaseModel> started, {
  required Future<List<ItemBaseModel>> Function() load,
  void Function(List<ItemBaseModel> whole)? onWhole,
}) {
  final growing = Object();
  unawaited(_completeQueue(site.container, growing: growing, started: started, load: load, onWhole: onWhole));
  return model.updatePlaybackQueue(model.playbackQueue.copyWith(growing: growing));
}

/// Whether a queue has to be whole as it starts: a SyncPlay group and a cast
/// are handed it then, and Android's own player hears only then what is next.
bool _queueWholeAtStart(ActionSite site) =>
    site.read(isSyncPlayActiveProvider) ||
    site.read(videoPlayerProvider).isCasting ||
    site.read(videoPlayerSettingsProvider).wantedPlayer == PlayerOptions.nativePlayer;

/// The rest of a queue that started with the [started] first of a long list:
/// [load]ed once the picture moves, and tried a few times, for as long as that
/// queue plays. [onWhole] hears of the whole of it.
Future<void> _completeQueue(
  ProviderContainer ref, {
  required Object growing,
  required List<ItemBaseModel> started,
  required Future<List<ItemBaseModel>> Function() load,
  void Function(List<ItemBaseModel> whole)? onWhole,
}) async {
  if (!await _oncePlays(ref, (model) => identical(model.playbackQueue.growing, growing))) return;
  await _oncePictureMoves(ref);
  for (var attempt = 1; attempt <= 3; attempt++) {
    if (!ref.read(videoPlayerProvider.notifier).queueGrowsBy(growing)) return;
    try {
      final whole = await load();
      if (!ref.read(videoPlayerProvider.notifier).queueGrowsBy(growing)) return;
      ref
          .read(videoPlayerProvider.notifier)
          .completeQueue(whole, growing: growing, started: {for (final item in started) item.id});
      onWhole?.call(whole);
      _playbackLog.info('play: queue of ${started.length} completed to ${whole.length}');
      return;
    } catch (error) {
      _playbackLog.info('play: the rest of the queue did not come (attempt $attempt): $error');
      await Future<void>.delayed(Duration(seconds: 5 * attempt));
    }
  }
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
/// film in one. Usually a single cached lookup; playback does not wait more
/// than a moment for it - the origin is filled in once it comes, for the offer
/// to remember a language change.
Future<void> _setOriginFromCollection(ItemBaseModel item, ProviderContainer ref) async {
  if (item is! MovieModel) return;
  final lookup = ref.read(filmCollectionsProvider).collectionOf(item).catchError((Object _) => null);
  await lookup
      .then((collection) => _setOrigin(collection, item, ref))
      .timeout(const Duration(milliseconds: 400), onTimeout: () {});
}

/// Makes [collection] what [item] is played from, unless something else has
/// been played since.
void _setOrigin(({String id, String name})? collection, ItemBaseModel item, ProviderContainer ref) {
  if (collection == null) return;
  final origin = ref.read(playbackOriginProvider.notifier);
  final playing = ref.read(playBackModel)?.item.id;
  if (origin.state != null || (playing != null && playing != item.id)) return;
  origin.state = LanguageScope(id: collection.id, name: collection.name, kind: LanguageScopeKind.collection);
}

/// A film played on its own goes on with the rest of its collection, the way
/// an episode goes on with its show: its collection becomes the queue around
/// it, once it plays. Left alone when it already plays in a queue. Nothing is
/// asked before the picture moves: on the first play of a session this can be
/// a hundred requests, next to the film's own.
Future<void> _queueRestOfCollection(ItemBaseModel film, ProviderContainer ref) async {
  if (film is! MovieModel) return;
  try {
    if (!await _onceItemPlays(ref, film.id)) return;
    await _oncePictureMoves(ref);
    // The film as it plays: fetched in full by now, it names its collection.
    final playing = ref.read(playBackModel)?.item;
    if (playing is! MovieModel || playing.id != film.id) return;
    final collection = await ref.read(filmCollectionsProvider).collectionOf(playing);
    if (collection == null) return;
    _setOrigin(collection, playing, ref);
    final items = await ref.read(filmCollectionsProvider).playableIn(collection.id);
    if (items.length < 2 || !items.any((item) => item.id == film.id)) return;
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
  ActionSite site,
  ItemBaseModel itemModel, {
  Duration? startPosition,
}) async {
  // Build the full play queue so episodes are sent to the group WITH their
  // series context. The local playback path builds this via
  // createPlaybackModel -> collectQueue; the SyncPlay path must match it.
  // A lone single-episode queue is not started by the official Jellyfin
  // clients (e.g. the webOS TV app) even though movies — naturally
  // single-item — work fine. Movies return an empty seriesQueue and fall
  // back to a single item.
  final helper = site.read(playbackModelHelper);

  // The loader goes up before the queue is fetched, not after: the fetch is
  // a round trip, and the tap felt dead for the whole of it.
  final notifier = site.read(syncPlayProvider.notifier);
  final pending = notifier.awaitNextStartPlayback(
    timeout: const Duration(seconds: 20),
  );
  final op = CancelableOperation.fromFuture(pending);
  _showLoadingIndicator(site.context, itemModel, op, autoCloseOnComplete: true);

  final List<ItemBaseModel> seriesQueue = await helper.collectQueue(itemModel);
  // A film goes on with its collection, the way it does outside a group -
  // there the queue is put around it once it plays, here the group is
  // handed the whole of it, or every member's film ended in nothing.
  final List<ItemBaseModel> queue =
      seriesQueue.isEmpty && itemModel is MovieModel ? await _filmQueue(itemModel, site.container) : seriesQueue;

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
    _closeLoadingDialog(site.navigator.context);
    return;
  }

  final ok = await op.valueOrCancellation(false) ?? false;
  // Loading dialog auto-closes via _LoadIndicatorCancelable when [op]
  // completes; do not pop the root navigator manually here, otherwise we
  // may pop the player route that `_startPlayback` pushed on top of the
  // dialog.
  if (!op.isCanceled && !ok) {
    log('unableToPlayMedia [_playSyncPlay]: '
        'awaitNextStartPlayback returned false for item=${itemModel.id}');
    _unableToPlay(site);
  }
}

/// How many series/albums to expand into their episodes or tracks at a time.
/// Playing a whole library used to request every one of them at once, which
/// hangs the app long before the queue is ready.
const _libraryExpandConcurrency = 5;

/// The queue a list of films and shows plays as, a show standing for its
/// episodes: what can start at once, and the whole of it.
class _LibraryQueue {
  _LibraryQueue(this.items, {required this.api, required this.shuffle, this.loadAll});

  final List<ItemBaseModel> items;
  final JellyService api;
  final bool shuffle;

  /// All of the list, when [items] are only the first of it.
  final Future<List<ItemBaseModel>> Function()? loadAll;

  final _episodes = <String, List<ItemBaseModel>>{};

  static bool _isShow(ItemBaseModel item) => item.type == FladderItemType.series;

  Future<List<ItemBaseModel>> _expand(ItemBaseModel item) async =>
      _isShow(item) ? _episodes[item.id] ??= await api.fetchEpisodeFromShow(seriesId: item.id) : [item];

  static List<ItemBaseModel> _playable(Iterable<ItemBaseModel> items) =>
      items.where((item) => item.playAble).toList().uniqueBy((item) => item.id);

  /// The whole queue, [after] what it was started with when it is shuffled.
  Future<List<ItemBaseModel>> whole({List<ItemBaseModel> after = const []}) async {
    final all = await loadAll?.call() ?? items;
    final expanded = await all.mapConcurrent(_libraryExpandConcurrency, _expand);
    final queue = _playable(expanded.expand((items) => items));
    if (!shuffle) return queue;
    final started = {for (final item in after) item.id};
    return [...after, ...queue.where((item) => !started.contains(item.id)).toList()..shuffle()];
  }

  /// The first of the queue, from [startId] on when in order: enough to start
  /// with. Null where that is no quicker than the whole, or is not known.
  Future<List<ItemBaseModel>?> opening(String? startId) async {
    final shows = items.any(_isShow);
    if (loadAll == null && (!shows || items.length == 1)) return null;
    if (shuffle) {
      if (!shows) return _orNull(_playable(items)..shuffle());
      // Any one episode, of a show that comes up as often as it has seasons.
      for (final left = [...items]; left.isNotEmpty;) {
        final item = left.removeAt(_weightedPick(left));
        final playable = _playable(await _expand(item));
        if (playable.isNotEmpty) return [playable[Random().nextInt(playable.length)]];
      }
      return null;
    }
    final from = startId == null ? 0 : items.indexWhere((item) => item.id == startId);
    if (from < 0) return null;
    final first = <ItemBaseModel>[];
    for (final item in items.skip(from)) {
      if (_isShow(item) && first.isNotEmpty) break;
      first.addAll(_playable(await _expand(item)));
      if (_isShow(item) && first.isNotEmpty) break;
    }
    return _orNull(_playable(first));
  }

  static List<ItemBaseModel>? _orNull(List<ItemBaseModel> items) => items.isEmpty ? null : items;

  static int _weightedPick(List<ItemBaseModel> items) {
    int weight(ItemBaseModel item) => _isShow(item) ? max(1, item.childCount ?? 1) : 1;
    var at = Random().nextInt(items.fold(0, (sum, item) => sum + weight(item)));
    for (final (index, item) in items.indexed) {
      at -= weight(item);
      if (at < 0) return index;
    }
    return items.length - 1;
  }
}

extension ItemBaseModelsBooleans on List<ItemBaseModel> {
  /// Plays these in order - or mixed, with [shuffle] - with a show standing
  /// for its episodes. [startPosition] and [showPlaybackOptions] apply to the
  /// first, as they do to a single item's play.
  ///
  /// [startId] starts at that item instead of the first, with the ones before
  /// it kept in the queue (not when shuffled).
  ///
  /// Starts as soon as the first of it can: a show is a request, and a library
  /// of them is hundreds. The rest of the queue follows once that plays. With
  /// [loadAll] these are only the first of a longer list, and that is all of
  /// it, these first. A SyncPlay group and a cast are handed the whole queue
  /// as they start, and wait for it.
  Future<void> playLibraryItems(
    BuildContext context,
    WidgetRef ref, {
    bool shuffle = false,
    Duration? startPosition,
    bool showPlaybackOptions = false,
    String? startId,

    /// The collection or playlist these are, for languages remembered there.
    LanguageScope? origin,
    Future<List<ItemBaseModel>> Function()? loadAll,
  }) async {
    if (isEmpty) return;
    final site = ActionSite.of(context);
    site.read(playbackOriginProvider.notifier).state = origin;
    final list = _LibraryQueue(this, api: site.read(jellyApiProvider), shuffle: shuffle, loadAll: loadAll);
    var grows = false;
    void remember(List<ItemBaseModel> queue) {
      if (origin == null) return;
      site.read(rememberedQueuesProvider).remember(origin, queue.map((e) => e.id).toList());
    }

    final op = CancelableOperation.fromFuture(Future(() async {
      final opening = _queueWholeAtStart(site) ? null : await list.opening(startId);
      final expandedList = opening ?? await list.whole();
      final startAt = shuffle || opening != null ? 0 : _indexOfStart(expandedList, startId);

      // If in SyncPlay group, set the queue via SyncPlay
      final isSyncPlayActive = site.read(isSyncPlayActiveProvider);
      if (isSyncPlayActive) {
        _closeLoadingDialog(site.navigator.context); // Pop loading indicator
        final first = expandedList.elementAtOrNull(startAt);
        if (first == null) return (null, expandedList);
        final ids = expandedList.map((e) => e.id).toList();
        final syncPlay = site.read(syncPlayProvider.notifier);
        // With the whole list, as a play outside a group has it: the model
        // made for the first item used to know only itself, and every
        // member's queue showed what played and what came next at most.
        syncPlay.prepareStart(first, startPosition ?? Duration.zero, queue: expandedList);
        // Remembered as it would be outside a group, before the group takes it.
        if (origin != null) site.read(rememberedQueuesProvider).remember(origin, ids);
        await syncPlay.setNewQueue(
          itemIds: ids,
          playingItemPosition: startAt,
          startPositionTicks: startPosition?.toRuntimeTicks ?? 0,
        );
        return (null, expandedList);
      }

      PlaybackModel? model = await site.read(playbackModelHelper).createPlaybackModel(
            site.context,
            expandedList.elementAtOrNull(startAt),
            libraryQueue: expandedList,
            startPosition: startPosition,
            showPlaybackOptions: showPlaybackOptions,
          );

      if (model != null && opening != null) {
        grows = true;
        model = _growing(site, model, opening, load: () => list.whole(after: opening), onWhole: remember);
      }

      return (model, expandedList);
    }));

    // Shuffled, what plays first is not known until the list is in.
    final early = _showVideoLoading(site, op, shuffle ? null : elementAtOrNull(_indexOfStart(this, startId)));

    final result = await _outcome(op);
    if (op.isCanceled || result == null) {
      _videoStartFailed(site, op, early,
          why: '[playLibraryItems]: aggregated playback result was null (items=$length)');
      return;
    }

    final PlaybackModel? model = result.$1;
    final List<ItemBaseModel> expandedList = result.$2;

    // SyncPlay path: queue was set via setNewQueue, no local PlaybackModel
    if (model == null && expandedList.isNotEmpty) {
      await site.refreshOrigin();
      return;
    }

    // A queue that still grows is remembered once it is whole.
    if (!grows) remember(expandedList);

    // On whether or not the list it was started from is still there: the
    // films are loaded, and skipping the player left them playing unseen.
    await _playVideo(
      site,
      queue: expandedList,
      current: model,
      startPosition: startPosition,
      cancelOperation: op,
      early: early,
    );
  }

  /// Plays these as music, in order or mixed. [startId] starts at that track
  /// instead of the first, with the ones before it kept in the queue (not
  /// when shuffled).
  /// [startPosition] is how far into the song at [startId] it goes on, for
  /// music that comes from another device; any other play starts at its start.
  Future<void> playMusicItems(
    BuildContext context,
    WidgetRef ref, {
    bool shuffle = false,
    String? startId,
    Duration? startPosition,
  }) async {
    if (isEmpty) return;
    final site = ActionSite.of(context);

    final op = CancelableOperation.fromFuture(Future(() async {
      final newList = await mapConcurrent(_libraryExpandConcurrency, (element) async {
        switch (element) {
          case AudioModel audio:
            return <ItemBaseModel>[audio];
          case AlbumModel album:
            return await _fetchAlbumQueue(album, site.read);
          case ArtistModel artist:
            return await ArtistCatalogQueueSource(artistId: artist.id, limit: 300).fetchQueue(site.read);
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

      final model = await site.read(playbackModelHelper).createPlaybackModel(
            site.context,
            expandedList.elementAtOrNull(shuffle ? 0 : _indexOfStart(expandedList, startId)),
            libraryQueue: expandedList,
          );

      return (model, expandedList);
    }));

    _showLoadingIndicator(context, null, op);
    StartingPlay.waitsFor(op);

    final result = await op.valueOrCancellation(null);
    if (op.isCanceled) return;
    _closeLoadingDialog(site.navigator.context);

    final PlaybackModel? model = result?.$1;
    final List<ItemBaseModel> expandedList = result?.$2 ?? const [];

    if (model == null || expandedList.isEmpty) return _unableToPlay(site);

    final currentIndex =
        expandedList.indexWhere((element) => element.id == model.item.id).clamp(0, expandedList.length - 1);
    final goesOn = !shuffle && startPosition != null && (startId == null || model.item.id == startId);
    final actualStartPosition = goesOn ? startPosition : await model.startDuration() ?? Duration.zero;

    await site.read(videoPlayerProvider.notifier).loadAudioPlaybackItem(
          model,
          expandedList,
          currentIndex,
          actualStartPosition,
        );

    await site.refreshOrigin();
  }
}

/// Where in [items] the play starts: at [startId] when it is among them,
/// and otherwise at the first.
int _indexOfStart(List<ItemBaseModel> items, String? startId) {
  if (startId == null) return 0;
  final index = items.indexWhere((item) => item.id == startId);
  return index < 0 ? 0 : index;
}

/// Closes the loading dialog and nothing else.
///
/// These call sites all mean "close the loader", but a bare pop closes
/// whatever happens to be on top — and the loader is often already gone,
/// because the cancel button closes it itself. That popped the page
/// underneath instead, which is how cancelling left a blank screen. Nor every
/// dialog that is open: a question the film itself brought up while it loaded
/// (a cast's, about its subtitle) went with it, unanswered.
void _closeLoadingDialog(BuildContext context) {
  try {
    LoadingCards.closeAll();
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
  return LoadingCards.show(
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

/// Whether [item] is what plays, in a minimized player.
bool _isMinimized(ActionSite site, ItemBaseModel item) =>
    site.read(playBackModel)?.item.id == item.id &&
    site.read(mediaPlaybackProvider).state == VideoPlayerState.minimized;

/// Brings the minimized player showing [item] back to full screen.
Future<void> _resumeMinimized(ActionSite site, ItemBaseModel item) async {
  _playbackLog.info('play: ${item.name} is already playing; opening the player');
  site.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(state: VideoPlayerState.fullScreen));
  await site.read(videoPlayerProvider.notifier).openPlayer(site.navigator.context);
  site.closeFullScreen();
}

/// Loads [current] and opens the player on it, then waits for the player to
/// be left. Everything after the first await goes through [site]: the page
/// that pressed play may be gone by then.
Future<void> _playVideo(
  ActionSite site, {
  required PlaybackModel? current,
  Duration? startPosition,
  List<ItemBaseModel>? queue,
  CancelableOperation? cancelOperation,

  /// The player page, when it was opened ahead of [current] (see
  /// [_EarlyPlayer]).
  _EarlyPlayer? early,
}) async {
  final openedRoute = early?.route;
  if (current == null) {
    early?.end(site);
    _closeLoadingDialog(site.navigator.context);
    log('unableToPlayMedia [_playVideo]: '
        'current PlaybackModel was null (queue=${queue?.length ?? 0})');
    _unableToPlay(site);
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
  final loadedCorrectly = await site.read(videoPlayerProvider.notifier).loadPlaybackItem(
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
    await site.read(videoPlayerProvider).stop();
    return true;
  }

  early?.arrived(site);

  if (!loadedCorrectly) {
    early?.end(site);
    _closeLoadingDialog(site.navigator.context);
    site.snack(site.l10n.errorOpeningMedia);
    return;
  }

  if (await cancelledAfterLoading()) return;

  _closeLoadingDialog(site.navigator.context);

  if (await cancelledAfterLoading()) return;

  // Opened already: what is left is to wait, as the push would have, for
  // the player to be left.
  if (openedRoute != null) {
    watching = true;
    await openedRoute;
  } else {
    await site.read(videoPlayerProvider.notifier).openPlayer(site.navigator.context);
  }
  _playbackLog.info('play: player route opened at ${playTimer.elapsedMilliseconds}ms');

  if (await cancelledAfterLoading()) return;
  await site.playerLeft();
}
