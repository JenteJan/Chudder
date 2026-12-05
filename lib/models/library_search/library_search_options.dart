import 'package:flutter/material.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/util/localization_helper.dart';

enum SortingOptions {
  sortName([ItemSortBy.sortname, ItemSortBy.name]),
  communityRating([ItemSortBy.communityrating]),
  parentalRating([ItemSortBy.officialrating]),
  dateAdded([ItemSortBy.datecreated]),
  dateLastContentAdded([ItemSortBy.datelastcontentadded]),
  favorite([ItemSortBy.isfavoriteorliked]),
  datePlayed([ItemSortBy.dateplayed]),
  folders([ItemSortBy.isfolder]),
  playCount([ItemSortBy.playcount]),
  releaseDate([ItemSortBy.productionyear, ItemSortBy.premieredate]),
  runTime([ItemSortBy.runtime]),
  random([ItemSortBy.random]);

  const SortingOptions(this.value);
  final List<ItemSortBy> value;

  /// The order the choices are listed in: the ways of browsing a library
  /// people reach for first, Random among them for finding something to
  /// watch; favourite last, as the favourites filter already does its job.
  static const List<SortingOptions> byUse = [
    sortName,
    random,
    dateAdded,
    releaseDate,
    communityRating,
    datePlayed,
    dateLastContentAdded,
    runTime,
    playCount,
    parentalRating,
    folders,
    favorite,
  ];

  List<ItemSortBy> get toSortBy => [...value, ItemSortBy.sortname, ItemSortBy.name];

  String label(BuildContext context) => switch (this) {
        sortName => context.localized.name,
        communityRating => context.localized.communityRating,
        parentalRating => context.localized.parentalRating,
        dateAdded => context.localized.dateAdded,
        dateLastContentAdded => context.localized.dateLastContentAdded,
        favorite => context.localized.favorite,
        datePlayed => context.localized.datePlayed,
        folders => context.localized.folders,
        playCount => context.localized.playCount,
        releaseDate => context.localized.releaseDate,
        runTime => context.localized.runTime,
        random => context.localized.random,
      };
}

enum GroupBy {
  none,
  name,
  genres,
  dateAdded,
  tags,
  releaseDate,
  rating,
  type;

  String value(BuildContext context) => switch (this) {
        GroupBy.none => context.localized.none,
        GroupBy.name => context.localized.name,
        GroupBy.genres => context.localized.genre(1),
        GroupBy.dateAdded => context.localized.dateAdded,
        GroupBy.tags => context.localized.tag(1),
        GroupBy.releaseDate => context.localized.releaseDate,
        GroupBy.rating => context.localized.rating(1),
        GroupBy.type => context.localized.type(1),
      };
}

enum SortingOrder {
  ascending,
  descending;

  SortOrder get sortOrder => switch (this) {
        ascending => SortOrder.ascending,
        descending => SortOrder.descending,
      };

  String label(BuildContext context) => switch (this) {
        ascending => context.localized.ascending,
        descending => context.localized.descending,
      };
}

extension ItemFilterExtension on ItemFilter {
  String label(BuildContext context) {
    return switch (this) {
      ItemFilter.isplayed => context.localized.played,
      ItemFilter.isunplayed => context.localized.unPlayed,
      ItemFilter.isresumable => context.localized.resumable,
      _ => "",
    };
  }
}

/// The key an item sorts under by name, as the server has it: its sort name
/// where the server sent one (films and shows), otherwise the name as
/// Jellyfin makes a sort name of it - lower case, without a leading "the",
/// "a" or "an". Compared by raw name, "A Doll's House" sorted at A while the
/// server put it at D, and pages joined from several libraries crossed.
String sortKeyOf(ItemBaseModel item) {
  final server = switch (item) {
    MovieModel(:final sortName) => sortName,
    SeriesModel(:final sortName) => sortName,
    _ => '',
  };
  if (server.isNotEmpty) return server.toLowerCase();
  final name = item.name.toLowerCase().trimLeft();
  for (final article in const ['the ', 'a ', 'an ']) {
    if (name.startsWith(article)) return name.substring(article.length).trimLeft();
  }
  return name;
}

int sortItems(ItemBaseModel a, ItemBaseModel b, SortingOptions sortingOption, SortingOrder sortingOrder) {
  for (var sortBy in sortingOption.toSortBy) {
    int comparison = 0;
    switch (sortBy) {
      case ItemSortBy.communityrating:
        comparison = (a.overview.communityRating ?? 0).compareTo(b.overview.communityRating ?? 0);
        break;
      case ItemSortBy.isfavoriteorliked:
        comparison = a.userData.isFavourite == b.userData.isFavourite
            ? 0
            : a.userData.isFavourite
                ? 1
                : -1;
        break;
      case ItemSortBy.dateplayed:
        comparison = (a.userData.lastPlayed ?? DateTime(0)).compareTo(b.userData.lastPlayed ?? DateTime(0));
        break;
      case ItemSortBy.playcount:
        comparison = a.userData.playCount.compareTo(b.userData.playCount);
        break;
      case ItemSortBy.premieredate:
      case ItemSortBy.productionyear:
        comparison = (a.overview.productionYear ?? 0).compareTo(b.overview.productionYear ?? 0);
        break;
      case ItemSortBy.runtime:
        comparison = (a.overview.runTime ?? Duration.zero).compareTo(b.overview.runTime ?? Duration.zero);
        break;
      case ItemSortBy.datecreated:
      case ItemSortBy.datelastcontentadded:
        comparison = (a.overview.dateAdded ?? DateTime(0)).compareTo(b.overview.dateAdded ?? DateTime(0));
        break;
      case ItemSortBy.officialrating:
        comparison = (a.overview.parentalRating ?? '').compareTo(b.overview.parentalRating ?? '');
        break;
      case ItemSortBy.isfolder:
        comparison = 0;
        break;
      case ItemSortBy.sortname:
        comparison = sortKeyOf(a).compareTo(sortKeyOf(b));
        break;
      default:
        comparison = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    }
    if (comparison != 0) {
      return sortingOrder == SortingOrder.ascending ? comparison : -comparison;
    }
  }
  return 0;
}
