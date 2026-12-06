import 'package:dart_mappable/dart_mappable.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/chapters_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/trick_play_model.dart';
import 'package:chudder/util/duration_extensions.dart';

part 'overview_model.mapper.dart';

@MappableClass()
class OverviewModel with OverviewModelMappable {
  final Duration? runTime;
  final String summary;
  final int? yearAired;
  final DateTime? dateAdded;
  final String? parentalRating;
  final int? productionYear;
  final double? criticRating;
  final double? communityRating;

  /// What the server sorts by and the app compares on when it merges the
  /// pages of several libraries into one order: the server's sort name, the
  /// premiere date a release date sort breaks a year's ties with, and the
  /// last time something was added below a folder or show.
  final String? sortName;
  final DateTime? premiereDate;
  final DateTime? dateLastContentAdded;
  final Map<String, TrickPlayModel>? trickPlayInfo;
  final List<Chapter>? chapters;
  final List<ExternalUrls>? externalUrls;
  final List<Studio> studios;
  final List<String> genres;
  final List<GenreItems> genreItems;
  final List<String> tags;
  final List<Person> people;
  final String? seerrUrl;
  const OverviewModel({
    this.runTime,
    this.summary = "",
    this.yearAired,
    this.dateAdded,
    this.parentalRating,
    this.productionYear,
    this.criticRating,
    this.communityRating,
    this.sortName,
    this.premiereDate,
    this.dateLastContentAdded,
    this.trickPlayInfo,
    this.chapters,
    this.externalUrls,
    this.studios = const [],
    this.genres = const [],
    this.genreItems = const [],
    this.tags = const [],
    this.people = const [],
    this.seerrUrl,
  });

  List<Person> get directors {
    return people.where((element) => element.type == PersonKind.director).toList();
  }

  List<Person> get writers {
    return people.where((element) => element.type == PersonKind.writer).toList();
  }

  /// [chapters] may be handed in by a model that has already built them for
  /// itself, so they are not built - one image URL each - a second time.
  factory OverviewModel.fromBaseItemDto(BaseItemDto item, Ref? ref, {List<Chapter>? chapters}) {
    final trickPlayItem = item.trickplay;
    return OverviewModel(
      runTime: item.runTimeDuration,
      yearAired: item.productionYear,
      productionYear: item.productionYear,
      sortName: item.sortName,
      premiereDate: item.premiereDate,
      dateLastContentAdded: item.dateLastMediaAdded,
      parentalRating: item.officialRating,
      summary: item.overview ?? "",
      genres: item.genres ?? [],
      criticRating: item.criticRating,
      communityRating: item.communityRating,
      tags: item.tags ?? [],
      dateAdded: item.dateCreated,
      trickPlayInfo:
          trickPlayItem != null && trickPlayItem.isNotEmpty ? TrickPlayModel.toTrickPlayMap(trickPlayItem) : null,
      chapters: chapters ??
          ((ref != null && item.id != null) ? Chapter.chaptersFromInfo(item.id ?? "", item.chapters ?? [], ref) : null),
      studios: item.studios?.map((e) => Studio(id: e.id ?? "", name: e.name ?? "")).toList() ?? [],
      genreItems: item.genreItems?.map((e) => GenreItems(id: e.id ?? "", name: e.name ?? "")).toList() ?? [],
      externalUrls: ExternalUrls.fromDto(item.externalUrls ?? []),
      people: ref != null ? Person.peopleFromDto(item.people ?? [], ref) : <Person>[],
    );
  }
}
