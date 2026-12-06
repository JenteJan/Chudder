import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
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

  // A matching pair of plain arrows. Iconsax's names don't pair up: its
  // arrow_up_3 is a rounded triangle and arrow_down a chevron.
  IconData get icon => switch (this) {
        ascending => IconsaxPlusLinear.arrow_up,
        descending => IconsaxPlusLinear.arrow_down_1,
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
