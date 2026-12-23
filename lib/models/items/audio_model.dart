import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:collection/collection.dart';
import 'package:dart_mappable/dart_mappable.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/widgets/shared/focus_hero.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/artist_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/item_stream_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/items/specific_parent.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/details_screens/empty_item.dart';
import 'package:chudder/util/localization_helper.dart';

part 'audio_model.mapper.dart';

@MappableClass()
class MusicArtistModel with MusicArtistModelMappable {
  final String name;
  final String id;

  MusicArtistModel({
    required this.name,
    required this.id,
  });
}

@MappableClass()
class AudioModel extends ItemStreamModel with AudioModelMappable {
  final String? album;
  final String? albumId;
  final List<MusicArtistModel> artists;
  final List<MusicArtistModel> albumArtists;
  final int? trackNumber;
  final int? discNumber;
  final Map<String, dynamic>? providerIds;
  final double? normalizationGain;

  const AudioModel({
    this.album,
    this.albumId,
    this.artists = const [],
    this.albumArtists = const [],
    this.trackNumber,
    this.discNumber,
    this.providerIds,
    this.normalizationGain,
    required super.name,
    required super.id,
    required super.overview,
    required super.parentId,
    required super.playlistId,
    required super.images,
    required super.childCount,
    required super.primaryRatio,
    required super.userData,
    required super.parentImages,
    required super.mediaStreams,
    super.canDelete,
    super.canDownload,
    super.jellyType,
  });

  @override
  ItemBaseModel get parentBaseModel => copyWith(id: specificParentId(albumId, parentId));

  /// The artist to open from this track: its album artist, or its own artist
  /// for a track that names no album artist.
  ArtistModel? get artistModel {
    final artist = [...albumArtists, ...artists].firstWhereOrNull((artist) => artist.id.isNotEmpty);
    if (artist == null) {
      return null;
    }
    return ArtistModel(
      name: artist.name,
      id: artist.id,
      overview: const OverviewModel(),
      parentId: null,
      playlistId: '',
      images: null,
      childCount: null,
      primaryRatio: null,
      userData: const UserData(),
    );
  }

  @override
  ImagesData? get getPosters => images ?? parentImages;

  @override
  Widget get detailScreenWidget => EmptyItem(item: this);

  @override
  Future<void> navigateTo(BuildContext context, {WidgetRef? ref, Object? tag}) async {
    final targetId = specificParentId(albumId, parentId);
    if (targetId != null) {
      FocusHero.willOpen(tag);
      context.router.push(DetailsRoute(id: targetId, tag: tag));
      return;
    }
    return super.navigateTo(context, ref: ref, tag: tag);
  }

  @override
  bool get playAble => true;

  @override
  bool get syncAble => true;

  String get artistsLabel => artists.isNotEmpty ? artists.map((e) => e.name).join(', ') : '';

  String trackLabel(BuildContext context, int? trackNumber) {
    if (trackNumber == null || trackNumber <= 0) {
      return '';
    }
    return '${context.localized.track(1)}: $trackNumber';
  }

  String albumLabel() {
    final directAlbum = album ?? '';
    if (directAlbum.isNotEmpty) {
      return directAlbum;
    }
    final parentAlbumName = parentBaseModel.name;
    return parentAlbumName;
  }

  @override
  String? get subText {
    final artistText = artists.isNotEmpty ? artists.map((e) => e.name).join(', ') : null;
    final albumText = album;
    if (artistText != null && albumText != null && albumText.isNotEmpty) {
      return '$artistText • $albumText';
    }
    return artistText ?? albumText;
  }

  @override
  String? detailedName(AppLocalizations l10n) {
    if (artists.isNotEmpty) {
      return artists.map((e) => e.name).join(', ');
    }
    return album;
  }

  @override
  String? subTextShort(AppLocalizations l10n) => album;

  @override
  String? label(AppLocalizations l10n) => subText;

  factory AudioModel.fromBaseDto(dto.BaseItemDto item, Ref? ref) {
    final images = ref != null ? ImagesData.fromBaseItem(item, ref) : null;
    final parentImages = ref != null
        ? ImagesData.fromBaseItemParent(
            item.copyWith(
              seriesPrimaryImageTag: item.albumPrimaryImageTag,
              parentPrimaryImageTag: item.albumPrimaryImageTag,
              seriesId: item.trackAlbumId,
              parentId: item.trackAlbumId,
            ),
            ref)
        : null;

    return AudioModel(
      name: item.name ?? '',
      id: item.id ?? '',
      childCount: item.childCount,
      overview: OverviewModel.fromBaseItemDto(item, ref),
      userData: UserData.fromDto(item.userData),
      parentId: item.trackAlbumId,
      playlistId: item.playlistItemId,
      images: images?.copyWith(
        primary: () => images.primary ?? parentImages?.primary,
      ),
      parentImages: parentImages,
      primaryRatio: item.primaryImageAspectRatio,
      mediaStreams: ref != null
          ? MediaStreamsModel.fromMediaStreamsList(item.mediaSources, ref)
          : MediaStreamsModel(versionStreams: []),
      album: item.album,
      albumId: item.trackAlbumId,
      artists:
          item.artistItems?.map((artist) => MusicArtistModel(name: artist.name ?? '', id: artist.id ?? '')).toList() ??
              const [],
      albumArtists:
          item.albumArtists?.map((artist) => MusicArtistModel(name: artist.name ?? '', id: artist.id ?? '')).toList() ??
              const [],
      trackNumber: item.indexNumber,
      discNumber: item.parentIndexNumber,
      providerIds: item.providerIds,
      normalizationGain: item.normalizationGain,
      canDelete: item.canDelete,
      canDownload: item.canDownload,
      jellyType: item.type,
    );
  }
}
