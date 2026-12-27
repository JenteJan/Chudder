import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:share_plus/share_plus.dart';

import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/models/book_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/album_model.dart';
import 'package:chudder/models/items/artist_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/folder_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/photos_model.dart';
import 'package:chudder/models/items/season_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/models/items/special_feature_model.dart';
import 'package:chudder/models/playback/playback_queue_source.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/audio_lyrics_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/providers/hidden_series_provider.dart';
import 'package:chudder/providers/item_membership_provider.dart';
import 'package:chudder/screens/collections/add_to_collection.dart';
import 'package:chudder/screens/collections/collection_add_titles.dart';
import 'package:chudder/screens/collections/open_containing_collection.dart';
import 'package:chudder/screens/details_screens/components/item_toggle_buttons.dart';
import 'package:chudder/screens/details_screens/tracks_detail_screen.dart';
import 'package:chudder/screens/metadata/edit_item.dart';
import 'package:chudder/screens/metadata/identifty_screen.dart';
import 'package:chudder/screens/metadata/info_screen.dart';
import 'package:chudder/screens/metadata/refresh_metadata.dart';
import 'package:chudder/providers/subtitles/subtitle_finder_provider.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/subtitles/subtitle_track_actions.dart';
import 'package:chudder/screens/playlists/add_to_playlists.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/syncing/sync_button.dart';
import 'package:chudder/screens/video_player/components/cast_button.dart';
import 'package:chudder/screens/syncing/downloaded_item_view.dart';
import 'package:chudder/seerr/seerr_models.dart';
import 'package:chudder/src/wallpaper_api.g.dart';
import 'package:chudder/util/clipboard_helper.dart';
import 'package:chudder/screens/shared/media/external_urls.dart';
import 'package:chudder/util/continue_actions.dart';
import 'package:chudder/util/custom_cache_manager.dart';
import 'package:chudder/util/external_links.dart';
import 'package:chudder/util/favourite_prompt.dart';
import 'package:chudder/util/hidden_series.dart';
import 'package:chudder/util/browser/browser.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/item_base_model/video_queue_helpers.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/refresh_state.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/util/trailers.dart';
import 'package:chudder/widgets/pop_up/delete_file.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';
extension ItemBaseModelsBooleans on List<ItemBaseModel> {
  Map<FladderItemType, List<ItemBaseModel>> get groupedItems {
    Map<FladderItemType, List<ItemBaseModel>> groupedItems = {};
    for (int i = 0; i < length; i++) {
      FladderItemType type = this[i].type;
      if (!groupedItems.containsKey(type)) {
        groupedItems[type] = [this[i]];
      } else {
        groupedItems[type]?.add(this[i]);
      }
    }
    return groupedItems;
  }

  FladderItemType get getMostCommonType {
    if (isEmpty) return FladderItemType.movie;
    final Map<FladderItemType, int> counts = {};

    for (final item in this) {
      final type = item.type;
      counts[type] = (counts[type] ?? 0) + 1;
    }

    return counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  }

  double? getMostCommonAspectRatio({double tolerance = 0.01}) {
    final Map<int, List<double>> buckets = {};

    for (final item in this) {
      final aspectRatio = item.primaryRatio;
      if (aspectRatio == null) continue;

      final bucketKey = (aspectRatio / tolerance).round();

      buckets.putIfAbsent(bucketKey, () => []).add(aspectRatio);
    }

    if (buckets.isEmpty) return null;

    final mostCommonBucket = buckets.entries.reduce((a, b) => a.value.length >= b.value.length ? a : b);

    final average = mostCommonBucket.value.reduce((a, b) => a + b) / mostCommonBucket.value.length;
    return average;
  }
}

enum ItemActions {
  play,
  playOn,
  showLyrics,
  playNext,
  addToQueue,
  instantMix,
  openShow,
  openParent,
  openCollection,
  details,
  showAlbum,
  playFromStart,
  addCollection,
  addPlaylist,
  markPlayed,
  markUnplayed,
  setFavorite,
  refreshMetaData,
  editMetaData,
  mediaInfo,
  identify,
  download,
  setAsWallpaper,
  share,
  downloadSubtitles,
  openExternal,
  trailer,
  removeFromContinue,
  hideFromNextUp,
}

extension ItemBaseModelExtensions on ItemBaseModel {
  /// Runs [mark] and has the page take it in. One that failed may have reached
  /// the server all the same, so the page is then loaded again whole.
  Future<void> _marking(BuildContext context, Future<void> Function() mark, {bool playedChanged = false}) async {
    var marked = false;
    try {
      await mark();
      marked = true;
    } finally {
      if (context.mounted) {
        marked ? context.refreshAfterMark(this, playedChanged: playedChanged) : context.refreshData();
      }
    }
  }

  /// [globalPos] is no longer used: the menu is the shared sheet now, not a
  /// popup at the pointer. Kept so callers need not change.
  Future<void> showDetailsMenu(BuildContext context, WidgetRef ref, Offset globalPos) async {
    await showItemActionsSheet(context, ref, this);
  }

  List<ItemAction> generateActions(
    BuildContext context,
    WidgetRef ref, {
    List<ItemAction> otherActions = const [],
    Set<ItemActions> exclude = const {},
    Function(UserData? newData)? onUserDataChanged,
    Function(ItemBaseModel item)? onItemUpdated,
    Function(ItemBaseModel item)? onDeleteSuccesFully,
  }) {
    final isAdmin = ref.read(userProvider)?.isAdmin ?? false;
    // A television stays put: nothing to take along.
    final downloadEnabled = DeviceCan.download &&
        ref.read(userProvider.select(
          (value) => value?.canDownload ?? false,
        )) &&
        syncAble &&
        (canDownload ?? false);
    final downloadUrl = ref.read(userProvider.notifier).createDownloadUrl(this);
    late final syncedItemFuture = ref.read(syncProvider.notifier).getSyncedItem(id);
    final hasSeerrData = overview.seerrUrl?.isNotEmpty == true;
    final showMarkAs = switch (this) {
      AlbumModel() => false,
      ArtistModel() => false,
      _ => true,
    };
    final ItemAction? parentAction = switch (this) {
      EpisodeModel _ => !exclude.contains(ItemActions.openShow)
          ? ItemActionButton(
              icon: Icon(FladderItemType.series.icon),
              action: () => parentBaseModel.navigateTo(context),
              label: Text(context.localized.openShow),
            )
          : null,
      AudioModel _ => !exclude.contains(ItemActions.openParent)
          ? ItemActionButton(
              icon: Icon(FladderItemType.musicAlbum.icon),
              action: () => parentBaseModel.navigateTo(context),
              label: Text(context.localized.showAlbum),
            )
          : null,
      AlbumModel album => !exclude.contains(ItemActions.openParent)
          ? ItemActionButton(
              icon: Icon(FladderItemType.musicArtist.icon),
              action: () => album.parentBaseModel.navigateTo(context),
              label: Text(context.localized.showArtist),
            )
          : null,
      // Only these have a parent with a page: a film's is itself, and a
      // book's or a collection's is the folder it is kept in, which their own
      // page cannot show.
      SeasonModel() || SpecialFeatureModel() || FolderModel() || PhotoAlbumModel() || PhotoModel() =>
        !exclude.contains(ItemActions.openParent) && !galleryItem
          ? ItemActionButton(
              icon: Icon(FladderItemType.folder.icon),
              action: () => parentBaseModel.navigateTo(context),
              label: Text(context.localized.openParent),
            )
          : null,
      _ => null,
    };
    // Offered when the item is known to be in a collection, or might be and
    // the collections are too many to have been looked through.
    final knownCollections = ref.read(membershipCacheProvider).knownCollectionsOf(id);
    final offerCollection = !exclude.contains(ItemActions.openCollection) &&
        !galleryItem &&
        type != FladderItemType.boxset &&
        (knownCollections?.isNotEmpty ?? (this is MovieModel || this is SeriesModel));
    return [
      if (!exclude.contains(ItemActions.play))
        if (playAble)
          ItemActionButton(
            action: () => play(context, ref),
            icon: const ChudderPlayIcon(),
            label: Text(playButtonLabel(context.localized)),
          ),
      // On another device or app, picked in the cast menu. Not from a
      // television, which is the screen things are played on.
      if (!exclude.contains(ItemActions.playOn) && playAble && DeviceCan.cast && this is! BookModel && !galleryItem)
        ItemActionButton(
          kind: ItemActions.playOn,
          action: () => showPlayOnPicker(context, ref, this),
          icon: const Icon(Icons.cast),
          label: Text(context.localized.playOn),
        ),
      if (!exclude.contains(ItemActions.addToQueue))
        if (this is AudioModel || this is AlbumModel || this is ArtistModel)
          ItemActionButton(
            action: () => switch (this) {
              AudioModel audio => audio.addToQueue(context, ref),
              AlbumModel album => album.addToQueue(context, ref),
              ArtistModel artist => artist.addToQueue(context, ref),
              _ => Future.value(),
            },
            icon: const Icon(IconsaxPlusLinear.music_playlist),
            label: Text(context.localized.addToQueue),
          ),
      if (canJoinVideoQueue(ref)) ...[
        if (!exclude.contains(ItemActions.playNext))
          ItemActionButton(
            kind: ItemActions.playNext,
            action: () => joinVideoQueue(context, ref, next: true),
            icon: const Icon(IconsaxPlusLinear.next),
            label: Text(context.localized.playNext),
          ),
        if (!exclude.contains(ItemActions.addToQueue))
          ItemActionButton(
            kind: ItemActions.addToQueue,
            action: () => joinVideoQueue(context, ref, next: false),
            icon: const Icon(IconsaxPlusLinear.task_square),
            label: Text(context.localized.addToQueue),
          ),
      ],
      if (!exclude.contains(ItemActions.instantMix))
        if (this is AudioModel || this is AlbumModel || this is ArtistModel)
          ItemActionButton(
            action: () {
              final limit = 200;
              final queueSource = switch (this) {
                AudioModel audio => AudioInstantMixQueueSource(audioId: audio.id, limit: limit),
                AlbumModel album => AlbumInstantMixQueueSource(albumId: album.id, limit: limit),
                ArtistModel artist => ArtistInstantMixQueueSource(artistId: artist.id, limit: limit),
                _ => null,
              };

              if (queueSource != null) {
                return showTracksDetailsScreen(
                  context: context,
                  item: this,
                  ref: ref,
                  queueSource: queueSource,
                );
              } else {
                return Future.value();
              }
            },
            icon: const Icon(IconsaxPlusLinear.blend_2),
            label: Text(context.localized.instantMix),
          ),
      ?parentAction,
      if (offerCollection)
        ItemActionButton(
          kind: ItemActions.openCollection,
          icon: Icon(FladderItemType.boxset.icon),
          action: () => openContainingCollection(context, ref, this),
          label: Text((knownCollections?.length ?? 1) > 1
              ? context.localized.goToCollections
              : context.localized.goToContainingCollection),
        ),
      if (!galleryItem && !exclude.contains(ItemActions.details))
        ItemActionButton(
          action: () async => await navigateTo(context),
          icon: const Icon(IconsaxPlusLinear.main_component),
          label: Text(context.localized.showDetails),
        )
      else if (!exclude.contains(ItemActions.showAlbum) && galleryItem)
        ItemActionButton(
          icon: Icon(FladderItemType.photoAlbum.icon),
          action: () => parentBaseModel.navigateTo(context),
          label: Text(context.localized.showAlbum),
        ),
      if (this case PhotoModel photo) ...[
        if (!kIsWeb && !exclude.contains(ItemActions.setAsWallpaper) && defaultTargetPlatform == TargetPlatform.android)
          ItemActionButton(
            action: () => setAsWallpaper(photo, ref),
            icon: const Icon(IconsaxPlusLinear.document_upload),
            label: Text(context.localized.setAs),
          ),
        if (!exclude.contains(ItemActions.share) && DeviceCan.shareFiles)
          ItemActionButton(
            action: () => sharePhoto(photo, ref),
            icon: const Icon(IconsaxPlusLinear.share),
            label: Text(context.localized.share),
          ),
      ],
      if (!exclude.contains(ItemActions.playFromStart))
        if ((userData.progress) > 0)
          ItemActionButton(
            icon: const Icon(IconsaxPlusLinear.refresh),
            action: (this is BookModel)
                ? () => ((this as BookModel).play(context, ref, currentPage: 0))
                : () => play(context, ref, startPosition: Duration.zero),
            label: Text((this is BookModel)
                ? context.localized.readFromStart(name)
                : context.localized.playFromStart(subTextShort(context.localized) ?? name)),
          ),
      if (!exclude.contains(ItemActions.trailer) && offersTrailer(this)) _trailerAction(context, ref),
      if (!exclude.contains(ItemActions.removeFromContinue) &&
          (this is MovieModel || this is EpisodeModel) &&
          userData.progress > 0 &&
          !userData.played)
        ItemActionButton(
          kind: ItemActions.removeFromContinue,
          icon: const Icon(IconsaxPlusLinear.forward_item),
          label: Text(context.localized.removeFromContinueWatching),
          action: () => removeFromContinueWatching(context, this, onUserDataChanged: onUserDataChanged),
        ),
      if (!exclude.contains(ItemActions.hideFromNextUp))
        if (seriesIdOf(this) case final seriesId?)
          ItemActionButton(
            kind: ItemActions.hideFromNextUp,
            icon: Icon(ref.read(hiddenSeriesIdsProvider).contains(seriesId)
                ? IconsaxPlusLinear.eye
                : IconsaxPlusLinear.eye_slash),
            label: Text(ref.read(hiddenSeriesIdsProvider).contains(seriesId)
                ? context.localized.showSeriesInNextUp
                : context.localized.hideSeriesFromNextUp),
            action: () => toggleSeriesInNextUp(context, ref, this),
          ),
      ItemActionDivider(),
      if (!exclude.contains(ItemActions.addCollection) && canManageCollections(ref))
        if (type != FladderItemType.boxset)
          ItemActionButton(
            kind: ItemActions.addCollection,
            icon: const Icon(IconsaxPlusLinear.archive_add),
            action: () async {
              await addItemToCollection(context, [this]);
              if (context.mounted) {
                context.refreshAfterMark(this);
              }
            },
            label: Text(context.localized.addToCollection),
          ),
      if (!exclude.contains(ItemActions.addPlaylist))
        if (type != FladderItemType.playlist)
          ItemActionButton(
            kind: ItemActions.addPlaylist,
            icon: const Icon(IconsaxPlusLinear.archive_add),
            action: () async {
              await addItemToPlaylist(context, [this]);
              if (context.mounted) {
                context.refreshAfterMark(this);
              }
            },
            label: Text(context.localized.addToPlaylist),
          ),
      if (showMarkAs) ...[
        if (!exclude.contains(ItemActions.markPlayed))
          ItemActionButton(
            kind: ItemActions.markPlayed,
            icon: const Icon(IconsaxPlusLinear.eye),
            action: () async {
              await _marking(context, playedChanged: true, () async {
                final userData = await ref.read(userProvider.notifier).markAsPlayed(true, id);
                onUserDataChanged?.call(userData?.bodyOrThrow);
              });
            },
            label: Text(context.localized.markAsWatched),
          ),
        if (!exclude.contains(ItemActions.markUnplayed))
          ItemActionButton(
            kind: ItemActions.markUnplayed,
            icon: const Icon(IconsaxPlusLinear.eye_slash),
            label: Text(context.localized.markAsUnwatched),
            action: () async {
              await _marking(context, playedChanged: true, () async {
                final userData = await ref.read(userProvider.notifier).markAsPlayed(false, id);
                onUserDataChanged?.call(userData?.bodyOrThrow);
              });
            },
          ),
      ],
      if (!exclude.contains(ItemActions.setFavorite))
        ItemActionButton(
          kind: ItemActions.setFavorite,
          icon: Icon(userData.isFavourite ? IconsaxPlusLinear.heart_remove : IconsaxPlusLinear.heart_add),
          action: () async {
            await _marking(context, () async {
              final newData = await setAsFavoriteWithPrompt(context, ref, this, !userData.isFavourite);
              if (newData != null) onUserDataChanged?.call(newData);
            });
          },
          label: Text(userData.isFavourite ? context.localized.removeAsFavorite : context.localized.addAsFavorite),
        ),
      ...otherActions,
      ItemActionDivider(),
      if (!exclude.contains(ItemActions.editMetaData) && isAdmin)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.edit),
          action: () async {
            final self = this;
            final newItem = await showEditItemPopup(
              context,
              id,
              targets: self is SeriesModel ? self.editTargets : const [],
            );
            if (newItem != null) {
              onItemUpdated?.call(newItem);
            }
          },
          label: Text(context.localized.editMetadata),
        ),
      if (!exclude.contains(ItemActions.refreshMetaData) && isAdmin)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.global_refresh),
          action: () async {
            showRefreshPopup(context, id, detailedName(context.localized) ?? name);
          },
          label: Text(context.localized.refreshMetadata),
        ),
      if (!exclude.contains(ItemActions.downloadSubtitles) &&
          (this is MovieModel || this is EpisodeModel) &&
          canFindSubtitles(ref.read(userProvider)))
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.subtitle),
          action: () => findSubtitlesFor(context, this),
          label: Text(context.localized.subtitleFinderTitle),
        ),
      if (!exclude.contains(ItemActions.download) && downloadEnabled) ...[
        if (!kIsWeb)
          ItemActionButton(
            icon: FutureBuilder(
              future: syncedItemFuture,
              builder: (context, snapshot) {
                final syncedItem = snapshot.data;
                if (syncedItem != null) {
                  return IgnorePointer(child: SyncButton(item: this));
                }
                return const Icon(IconsaxPlusLinear.import);
              },
            ),
            label: FutureBuilder(
              future: syncedItemFuture,
              builder: (context, snapshot) {
                final syncedItem = snapshot.data;
                if (syncedItem != null) {
                  return Text(
                    context.localized.syncDetails,
                  );
                }
                return Text(context.localized.sync);
              },
            ),
            action: () async {
              final syncedItem = await syncedItemFuture;
              if (!context.mounted) return;
              if (syncedItem != null) {
                await showSyncItemDetails(context, syncedItem, ref);
              } else {
                await ref.read(syncProvider.notifier).addSyncItem(context, this);
              }
              context.refreshData();
            },
          )
        else if (downloadUrl != null) ...[
          ItemActionButton(
            icon: const Icon(IconsaxPlusLinear.document_download),
            action: () => downloadFile(downloadUrl),
            label: Text(context.localized.downloadFile(type.label(context.localized).toLowerCase())),
          ),
          ItemActionButton(
            icon: const Icon(IconsaxPlusLinear.link_21),
            // The link works in other players because it carries the
            // account's token; say so, since people paste these into chats.
            action: () => context.copyToClipboard(
              downloadUrl,
              customMessage: context.localized.copiedStreamUrlContainsToken,
            ),
            label: Text(context.localized.copyStreamUrl),
          )
        ],
      ],
      if (hasSeerrData && tmdbId != null)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.link_21),
          action: () {
            context.pushRoute(SeerrDetailsRoute(
                mediaType: switch (this) {
                  MovieModel() => SeerrMediaType.movie,
                  SeriesModel() => SeerrMediaType.tvshow,
                  _ => SeerrMediaType.movie,
                }
                    .name,
                tmdbId: tmdbId!));
          },
          label: Text(context.localized.seerrDetails),
        ),
      if (canDelete == true)
        ItemActionButton(
          icon: Container(
            child: const Icon(
              IconsaxPlusLinear.trash,
            ),
          ),
          action: () async {
            final response = await FladderSnack.showResponse(
              showDeleteDialog(context, this, ref),
              successTitle: context.localized.deletedItem(name),
            );
            if (response.isSuccess) {
              onDeleteSuccesFully?.call(this);
              if (context.mounted) {
                context.refreshData();
              }
            }
          },
          label: Text(context.localized.delete),
          danger: true,
        ),
      if (!exclude.contains(ItemActions.identify) && identifiable && isAdmin)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.search_normal_1),
          action: () async {
            showIdentifyScreen(context, this);
          },
          label: Text(context.localized.identify),
        ),
      if (!exclude.contains(ItemActions.showLyrics) && this is AudioModel)
        ItemActionButton(
          action: () => _showTrackLyricsPopup(context, ref, this as AudioModel),
          icon: const Icon(IconsaxPlusLinear.musicnote),
          label: Text(context.localized.lyrics),
        ),
      if (!exclude.contains(ItemActions.mediaInfo))
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.info_circle),
          action: () async {
            showInfoScreen(context, this);
          },
          label: Text("${type.label(context.localized)} ${context.localized.info}"),
        ),
      // Where else it can be opened: only the sites people actually look
      // things up on, so the menu does not end in a list of every provider.
      // Not on a television, which has no browser worth opening them in.
      if (!exclude.contains(ItemActions.openExternal) && DeviceCan.openLinks) ...[
        ...externalLinks()
            .where((link) => const {ExternalSite.imdb, ExternalSite.tmdb, ExternalSite.letterboxd, ExternalSite.trakt}
                .contains(link.site))
            .map(
              (link) => ItemActionButton(
                icon: Icon(link.icon),
                action: () => launchUrl(context, link.url),
                label: Text(context.localized.openIn(link.site.label)),
              ),
            ),
      ],
    ];
  }

  /// "Watch trailer", once it is known there is one this device can show:
  /// at once when the item's page already fetched it whole, else when the
  /// server has answered (see [TrailerLookup]).
  ItemAction _trailerAction(BuildContext context, WidgetRef ref) {
    ItemActionButton button(VoidCallback open) => ItemActionButton(
          kind: ItemActions.trailer,
          icon: const Icon(IconsaxPlusLinear.video_play),
          label: Text(context.localized.viewTrailer),
          action: open,
        );
    final now = trailerOpenerNow(context, ref, this);
    return ItemActionLater(
      kind: ItemActions.trailer,
      later: now.known
          ? Future.value(now.open == null ? null : button(now.open!))
          : trailerOpener(context, ref, this).then((open) => open == null ? null : button(open)),
      known: now.open == null ? null : button(now.open!),
    );
  }

  Future<void> setAsWallpaper(PhotoModel photo, WidgetRef ref) async {
    final file = await CustomCacheManager.instance.getSingleFile(
      photo.downloadPath(ref),
      headers: photo.downloadHeaders(ref),
    );
    await WallpaperApi().openWallpaperPopup(file.path);
    await file.delete();
  }

  Future<void> sharePhoto(PhotoModel photo, WidgetRef ref) async {
    final file = await CustomCacheManager.instance.getSingleFile(
      photo.downloadPath(ref),
      headers: photo.downloadHeaders(ref),
    );
    await SharePlus.instance.share(ShareParams(files: [
      XFile(
        file.path,
      ),
    ]));
    await file.delete();
  }

  int? get tmdbId {
    final providerIds = this is MovieModel
        ? (this as MovieModel).providerIds
        : this is SeriesModel
            ? (this as SeriesModel).providerIds
            : null;

    if (providerIds == null || providerIds.isEmpty) return null;

    final value = providerIds['Tmdb'];
    final parsed = int.tryParse(value.toString());
    return parsed;
  }

  int? get tvdbId {
    final providerIds = this is MovieModel
        ? (this as MovieModel).providerIds
        : this is SeriesModel
            ? (this as SeriesModel).providerIds
            : null;

    if (providerIds == null || providerIds.isEmpty) return null;
    final value = providerIds['Tvdb'];
    final parsed = int.tryParse(value.toString());
    return parsed;
  }
}

Future<void> _showTrackLyricsPopup(BuildContext context, WidgetRef ref, AudioModel track) {
  final providerState = ref.read(audioLyricsProvider);
  final isCurrentProviderTrack = providerState.itemId == track.id && providerState.hasLyrics;

  if (isCurrentProviderTrack) {
    return _showTrackLyricsPopupWithTimeline(context, providerState.lines);
  }

  return showTvDialog<void>(
    context: context,
    builder: (context) {
      return LookAlertDialog(
        title: Text(context.localized.lyrics),
        // Held to most of the screen's height, so the lyrics scroll in
        // their own list with its scrollbar rather than the dialog's.
        content: ConstrainedBox(
          constraints: BoxConstraints(minWidth: 540, maxWidth: 540, maxHeight: MediaQuery.sizeOf(context).height * 0.6),
          child: FutureBuilder(
            future: ref.read(jellyApiProvider).audioItemIdLyricsGet(itemId: track.id),
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: LookSpinner(),
                  ),
                );
              }

              final response = snapshot.data;
              final trackDuration = ref.read(playBackModel)?.item.overview.runTime ?? track.overview.runTime;
              final lyricsState = AudioLyricsState(
                rawLines: AudioLyricsTimelineBuilder.parseSyncedLines(response?.body),
                trackDuration: trackDuration,
              );
              final timeline = lyricsState.lines;

              return _buildLyricsTimelineList(context, timeline);
            },
          ),
        ),
        actions: [
          LookDialogAction.cancel(
            label: context.localized.close,
            onTap: () => Navigator.of(context).pop(),
          ),
        ],
      );
    },
  );
}

Future<void> _showTrackLyricsPopupWithTimeline(
  BuildContext context,
  List<SyncedLyricLine> timeline,
) {
  return showTvDialog<void>(
    context: context,
    builder: (context) {
      return LookAlertDialog(
        title: Text(context.localized.lyrics),
        // Held to most of the screen's height, so the lyrics scroll in
        // their own list with its scrollbar rather than the dialog's.
        content: ConstrainedBox(
          constraints: BoxConstraints(minWidth: 540, maxWidth: 540, maxHeight: MediaQuery.sizeOf(context).height * 0.6),
          child: _buildLyricsTimelineList(context, timeline),
        ),
        actions: [
          LookDialogAction.cancel(
            label: context.localized.close,
            onTap: () => Navigator.of(context).pop(),
          ),
        ],
      );
    },
  );
}

Widget _buildLyricsTimelineList(BuildContext context, List<SyncedLyricLine> timeline) {
  if (timeline.isEmpty) {
    return Text(
      context.localized.noSyncedLyrics,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    );
  }

  return Scrollbar(
    thumbVisibility: true,
    child: ListView.separated(
      shrinkWrap: true,
      itemCount: timeline.length,
      separatorBuilder: (context, index) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final line = timeline[index];
        if (line.isInstrumentalGap) {
          return Row(
            spacing: 4,
            children: List.generate(
              4,
              (index) => Icon(
                Icons.music_note_rounded,
                size: 18,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          );
        }

        return SelectableText(
          line.text,
          style: Theme.of(context).textTheme.bodyLarge,
        );
      },
    ),
  );
}
