import 'package:flutter/widgets.dart';

import 'package:dart_mappable/dart_mappable.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/items/season_model.dart';
import 'package:chudder/models/items/special_feature_model.dart';
import 'package:chudder/models/items/watched_state.dart';
import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/screens/details_screens/show_detail_screen.dart';

part 'series_model.mapper.dart';

@MappableClass()
class SeriesModel extends ItemBaseModel with SeriesModelMappable {
  final List<EpisodeModel>? availableEpisodes;
  final List<SeasonModel>? seasons;
  final EpisodeModel? selectedEpisode;
  final List<SpecialFeatureModel>? specialFeatures;
  final String originalTitle;
  final String sortName;
  final String status;
  final List<ItemBaseModel> related;
  final List<SeerrDashboardPosterModel> seerrRelated;
  final List<SeerrDashboardPosterModel> seerrRecommended;
  final Map<String, dynamic>? providerIds;

  /// The show and everything under it with metadata and artwork of its own,
  /// in viewing order: what the metadata editor offers to switch between
  /// when it is opened on the show. Empty until the page has its seasons.
  List<ItemBaseModel> get editTargets {
    final seasonList = seasons ?? const <SeasonModel>[];
    if (seasonList.any((season) => season.episodes.isNotEmpty)) {
      return [
        this,
        for (final season in seasonList) ...[season, ...season.episodes],
      ];
    }
    return [this, ...seasonList, ...?availableEpisodes];
  }
  const SeriesModel({
    this.availableEpisodes,
    this.seasons,
    this.selectedEpisode,
    this.specialFeatures,
    required this.originalTitle,
    required this.sortName,
    required this.status,
    this.related = const [],
    this.seerrRelated = const [],
    this.seerrRecommended = const [],
    this.providerIds,
    required super.name,
    required super.id,
    required super.overview,
    required super.parentId,
    required super.playlistId,
    required super.images,
    required super.childCount,
    required super.primaryRatio,
    required super.userData,
    super.canDownload,
    super.canDelete,
    super.jellyType,
  });

  EpisodeModel? get nextUp => availableEpisodes?.nextUp ?? availableEpisodes?.firstOrNull;

  @override
  String detailedName(AppLocalizations l10n) => name;

  @override
  ItemBaseModel get parentBaseModel => copyWith(id: id);

  @override
  Widget get detailScreenWidget => ShowDetailScreen(item: this);

  @override
  bool get emptyShow => childCount == 0;

  @override
  bool get playAble => userData.unPlayedItemCount != 0;

  @override
  bool get identifiable => true;

  /// A show has no place to resume from. What the server may send for it is
  /// how much of it was watched, which drew a resume bar on its poster and
  /// made its play button a "resume".
  @override
  double get progress => 0;

  @override
  bool get unWatched =>
      !userData.played && userData.progress <= 0 && userData.unPlayedItemCount == 0 && childCount != 0;

  @override
  String get subText => overview.yearAired?.toString() ?? "";

  List<ItemBaseModel> fetchAllShows() {
    return availableEpisodes?.map((e) => e).toList() ?? [];
  }

  @override
  WatchedState watchedState(AppLocalizations l10n) => userData.played
      ? const Played()
      : userData.unPlayedItemCount != null
          ? PartiallyPlayed(userData.unPlayedItemCount!.toString())
          : const Unplayed();

  @override
  bool get syncAble => true;

  factory SeriesModel.fromBaseDto(dto.BaseItemDto item, Ref? ref) {
    if (ref == null) {
      return SeriesModel(
        name: item.name ?? "",
        id: item.id ?? "",
        childCount: item.childCount,
        overview: OverviewModel(
          summary: item.overview ?? "",
          yearAired: item.productionYear,
          productionYear: item.productionYear,
          dateAdded: item.dateCreated,
          genres: item.genres ?? [],
        ),
        userData: UserData.fromDto(item.userData),
        parentId: item.parentId,
        playlistId: item.playlistItemId,
        images: null,
        primaryRatio: item.primaryImageAspectRatio,
        originalTitle: item.originalTitle ?? "",
        sortName: item.sortName ?? "",
        canDelete: item.canDelete,
        canDownload: item.canDownload,
        status: item.status ?? "Continuing",
        seerrRelated: const [],
        seerrRecommended: const [],
        providerIds: item.providerIds,
      );
    }

    return SeriesModel(
      name: item.name ?? "",
      id: item.id ?? "",
      childCount: item.childCount,
      overview: OverviewModel.fromBaseItemDto(item, ref),
      userData: UserData.fromDto(item.userData),
      parentId: item.parentId,
      playlistId: item.playlistItemId,
      images: ImagesData.fromBaseItem(item, ref),
      primaryRatio: item.primaryImageAspectRatio,
      originalTitle: item.originalTitle ?? "",
      sortName: item.sortName ?? "",
      canDelete: item.canDelete,
      canDownload: item.canDownload,
      status: item.status ?? "Continuing",
      seerrRelated: const [],
      seerrRecommended: const [],
      providerIds: item.providerIds,
    );
  }
}
