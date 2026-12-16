// ignore_for_file: public_member_api_docs, sort_constructors_first

import 'package:collection/collection.dart';
import 'package:dart_mappable/dart_mappable.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/models/items/specific_parent.dart';
import 'package:chudder/models/items/special_feature_model.dart';
import 'package:chudder/models/items/watched_state.dart';

part 'season_model.mapper.dart';

/// What a season is called on screen, everywhere: the name the show gave
/// it, with the server's English "Season" in the app's language, or - for a
/// season the show sent no name for - the app's word and its [number]. The
/// season picker said "Season 1" over posters that said "Seizoen 1".
String seasonLabel(AppLocalizations l10n, int number, {String? name}) =>
    name == null || name.isEmpty ? '${l10n.season(1)} $number' : name.replaceFirst('Season', l10n.season(1));

@MappableClass()
class SeasonModel extends ItemBaseModel with SeasonModelMappable {
  final ImagesData? parentImages;
  final String seasonName;
  final List<EpisodeModel> episodes;
  final List<SpecialFeatureModel> specialFeatures;
  final int episodeCount;
  final String seriesId;
  final int season;
  final String seriesName;
  const SeasonModel({
    required this.parentImages,
    required this.seasonName,
    this.episodes = const [],
    this.specialFeatures = const [],
    required this.episodeCount,
    required this.seriesId,
    required this.season,
    required this.seriesName,
    required super.name,
    required super.id,
    required super.overview,
    required super.parentId,
    required super.playlistId,
    required super.images,
    required super.childCount,
    required super.primaryRatio,
    required super.userData,
    required super.canDelete,
    required super.canDownload,
    super.jellyType,
  });
  factory SeasonModel.fromBaseDto(dto.BaseItemDto item, Ref? ref) {
    return SeasonModel(
      name: item.name ?? "",
      id: item.id ?? "",
      childCount: item.childCount,
      season: item.indexNumber ?? 0,
      overview: OverviewModel.fromBaseItemDto(item, ref),
      userData: UserData.fromDto(item.userData),
      parentId: item.seasonId ?? item.parentId,
      playlistId: item.playlistItemId,
      images: ref != null ? ImagesData.fromBaseItem(item, ref) : null,
      primaryRatio: item.primaryImageAspectRatio,
      seasonName: item.seasonName ?? "",
      episodeCount: item.episodeCount ?? 0,
      // The show's poster at the size everything else asks for. At 2000 it was
      // the same picture at twice the bytes - 406kB against 202kB - and a
      // second thing for the server to keep, for a poster shown no larger than
      // any other.
      parentImages: ref != null ? ImagesData.fromBaseItemParent(item, ref) : null,
      seriesId: item.seriesId ?? item.parentId ?? item.id ?? "",
      canDelete: item.canDelete,
      canDownload: item.canDownload,
      seriesName: item.seriesName ?? "",
    );
  }

  EpisodeModel? get nextUp {
    return episodes.lastWhereOrNull((element) => element.userData.progress > 0) ??
        episodes.firstWhereOrNull((element) => element.userData.played == false);
  }

  @override
  String windowTitle(AppLocalizations l10n) {
    final prefix = seriesName.isNotEmpty ? '$seriesName • ' : '';
    return '$prefix${localizedName(l10n)}';
  }

  @override
  bool get syncAble => episodes.isNotEmpty && episodes.any((element) => element.syncAble);

  /// A season has no place to resume from. What the server may send for it
  /// is how much of it was watched, which drew a resume bar on its poster.
  @override
  double get progress => 0;

  /// The season's own pictures, and the show's for each kind it has none of.
  ///
  /// The season always has an images object, so falling back on the whole of
  /// it never happened: a season with no poster of its own - which is every
  /// season Jellyfin 12 has no picture for - showed none at all. Kept per
  /// model, so the backdrop picked from the show's stays the same one.
  @override
  ImagesData? get getPosters => images == null ? parentImages : (_posters[this] ??= images!.orFrom(parentImages));

  static final _posters = Expando<ImagesData>('seasonPosters');

  String localizedName(AppLocalizations l10n) => seasonLabel(l10n, season, name: name);

  @override
  WatchedState watchedState(AppLocalizations l10n) => userData.played
      ? const Played()
      : userData.unPlayedItemCount != null
          ? PartiallyPlayed(userData.unPlayedItemCount!.toString())
          : const Unplayed();

  /// The show this season belongs to. Its parent is not that: Jellyfin 12
  /// leaves ParentId out of a show's seasons unless asked for it, and may
  /// give a season a parent other than the show. The series it builds had
  /// an empty id then, and syncing a season - which looks the show up by that
  /// id - failed with "something went wrong". The parent is only what is left
  /// for a season stored without a show.
  String get showId => specificParentId(seriesId, parentId) ?? "";

  @override
  SeriesModel get parentBaseModel => SeriesModel(
        originalTitle: '',
        sortName: '',
        status: "",
        name: seriesName,
        id: showId,
        playlistId: playlistId,
        overview: overview,
        parentId: parentId,
        images: images,
        childCount: childCount,
        primaryRatio: primaryRatio,
        userData: const UserData(),
      );

  static List<SeasonModel> seasonsFromDto(List<dto.BaseItemDto>? dto, Ref? ref) {
    return dto?.map((e) => SeasonModel.fromBaseDto(e, ref)).toList() ?? [];
  }
}
