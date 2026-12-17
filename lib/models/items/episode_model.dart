import 'dart:collection';

import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:dart_mappable/dart_mappable.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/settings/language_preferences_provider.dart';
import 'package:chudder/jellyfin/enum_models.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/items/chapters_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/item_stream_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/util/humanize_duration.dart';
import 'package:chudder/util/string_extensions.dart';

part 'episode_model.mapper.dart';

enum EpisodeStatus {
  available,
  unaired,
  missing;

  const EpisodeStatus();

  Color get color => switch (this) {
        EpisodeStatus.available => Colors.lightGreenAccent,
        EpisodeStatus.unaired => Colors.indigoAccent,
        EpisodeStatus.missing => Colors.redAccent,
      };

  String label(AppLocalizations l10n, DateTime? airDate) => switch (this) {
        EpisodeStatus.available => l10n.episodeAvailable,
        EpisodeStatus.unaired => airDate.dateInDays(l10n) ?? l10n.episodeUnaired,
        EpisodeStatus.missing => l10n.episodeMissing,
      };
}

@MappableClass()
class EpisodeModel extends ItemStreamModel with EpisodeModelMappable {
  final String? seriesName;
  final int season;
  final int episode;
  final int? episodeEnd;
  final List<Chapter> chapters;
  final ItemLocation? location;
  final DateTime? dateAired;
  const EpisodeModel({
    required this.seriesName,
    required this.season,
    required this.episode,
    required this.episodeEnd,
    this.chapters = const [],
    this.location,
    this.dateAired,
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
  EpisodeStatus get status {
    return switch (location) {
      ItemLocation.filesystem => EpisodeStatus.available,
      ItemLocation.virtual =>
        (dateAired?.isBefore(DateTime.now()) == true) ? EpisodeStatus.missing : EpisodeStatus.unaired,
      _ => EpisodeStatus.missing
    };
  }

  @override
  String windowTitle(AppLocalizations l10n) {
    final s = season.toString().padLeft(2, '0');
    final e = episodeRange.padLeft(2, '0');
    final prefix = seriesName != null ? '$seriesName • ' : '';
    return '$prefix${l10n.season(1)[0]}$s${l10n.episode(1)[0]}$e $name';
  }

  @override
  String? detailedName(AppLocalizations l10n) => "${subTextShort(l10n)} - $name";

  @override
  SeriesModel get parentBaseModel => SeriesModel(
        originalTitle: '',
        sortName: '',
        status: "",
        name: seriesName ?? "",
        id: parentId ?? "",
        playlistId: playlistId,
        overview: overview,
        parentId: parentId,
        images: images,
        childCount: childCount,
        primaryRatio: primaryRatio,
        userData: const UserData(),
      );

  @override
  String get streamId => parentId ?? "";

  @override
  String get title => seriesName ?? name;

  @override
  MediaStreamsModel? get streamModel => mediaStreams;

  @override
  ImagesData? get getPosters => parentImages;

  @override
  String? get subText => name.isEmpty ? "TBA" : name;

  @override
  String? subTextShort(AppLocalizations l10n) => seasonEpisodeLabel(l10n);

  @override
  String? label(AppLocalizations l10n) => "${subTextShort(l10n)} · $name";

  /// `S1 E1 · The episode's name`, on the one line a card keeps for it: the
  /// app's one separator, as [label] and [episodeLabel] have it. Too long for
  /// the card slides along to show the rest - see [MarqueeText] - which is
  /// what the second line used to be for.
  @override
  String? subTextCombined(AppLocalizations l10n) => "${seasonEpisodeLabel(l10n)} · $subText";

  /// A special the server knows of but the library does not have - the kind
  /// a show's page leaves out unless asked for (see
  /// [ClientSettingsModel.showMissingSpecials]).
  bool get isMissingSpecial => season == 0 && status == EpisodeStatus.missing;

  @override
  bool get playAble => switch (status) {
        EpisodeStatus.available => true,
        _ => false,
      };

  @override
  String actionButtonLabel(AppLocalizations l10n) => playButtonLabel(l10n);

  @override
  String playButtonLabel(AppLocalizations l10n) {
    final string = seasonEpisodeLabel(l10n).maxLength();
    return progress != 0 ? l10n.resume(string) : l10n.play(string);
  }

  String seasonAnnotation(AppLocalizations l10n) => l10n.season(1)[0];
  String episodeAnnotation(AppLocalizations l10n) => l10n.episode(1)[0];

  String seasonEpisodeLabel(AppLocalizations l10n) {
    final seasonStr = season.toString();
    final episodeRangeStr = episodeRange;
    // "S1 E3": the two held apart by a space, the one separator (" · ")
    // left for what follows.
    return "${seasonAnnotation(l10n)}$seasonStr ${episodeAnnotation(l10n)}$episodeRangeStr";
  }

  int get episodeCount {
    if (episodeEnd != null && episodeEnd! > episode) {
      return episodeEnd! - episode + 1;
    }
    return 1;
  }

  String get episodeRange {
    if (episodeEnd != null && episodeEnd! > episode) {
      return "$episode-${episodeEnd!}";
    }
    return episode.toString();
  }

  String seasonEpisodeLabelFull(AppLocalizations l10n) {
    return "${l10n.season(1)} $season - ${l10n.episode(episodeCount)} $episodeRange";
  }

  String episodeLabel(AppLocalizations l10n) {
    return "${seasonEpisodeLabel(l10n)} · $subText";
  }

  /// "E3 · Name".
  String fullName(AppLocalizations l10n) => "${episodeAnnotation(l10n)}$episodeRange · $subText";

  @override
  bool get syncAble => playAble;

  factory EpisodeModel.fromBaseDto(dto.BaseItemDto item, Ref? ref) {
    if (ref == null) {
      return EpisodeModel(
        seriesName: item.seriesName,
        season: item.parentIndexNumber ?? 0,
        episode: item.indexNumber ?? 0,
        episodeEnd: item.indexNumberEnd,
        chapters: const [],
        location: ItemLocation.fromDto(item.locationType),
        dateAired: item.premiereDate,
        name: item.name ?? "",
        id: item.id ?? "",
        // The same overview as with a ref: one built by hand here left out
        // the ratings, run time and dates a library is sorted by.
        overview: OverviewModel.fromBaseItemDto(item, null),
        parentId: item.seriesId,
        playlistId: item.playlistItemId,
        images: null,
        childCount: item.childCount,
        primaryRatio: item.primaryImageAspectRatio,
        userData: UserData.fromDto(item.userData),
        parentImages: null,
        mediaStreams: MediaStreamsModel(versionStreams: []),
        canDelete: item.canDelete,
        canDownload: item.canDownload,
        jellyType: item.type,
      );
    }

    final chapters = Chapter.chaptersFromInfo(item.id ?? "", item.chapters ?? [], ref);
    return EpisodeModel(
      seriesName: item.seriesName,
      name: item.name ?? "",
      id: item.id ?? "",
      childCount: item.childCount,
      overview: OverviewModel.fromBaseItemDto(item, ref, chapters: chapters),
      userData: UserData.fromDto(item.userData),
      parentId: item.seriesId,
      playlistId: item.playlistItemId,
      dateAired: item.premiereDate,
      chapters: chapters,
      images: ImagesData.fromBaseItem(item, ref),
      primaryRatio: item.primaryImageAspectRatio,
      season: item.parentIndexNumber ?? 0,
      episode: item.indexNumber ?? 0,
      episodeEnd: item.indexNumberEnd,
      location: ItemLocation.fromDto(item.locationType),
      parentImages: ImagesData.fromBaseItemParent(item, ref),
      canDelete: item.canDelete,
      canDownload: item.canDownload,
      mediaStreams: applyLanguagePreferences(
        ref,
        MediaStreamsModel.fromMediaStreamsList(item.mediaSources, ref),
        scopeId: item.seriesId,
      ),
      jellyType: item.type,
    );
  }

  static List<EpisodeModel> episodesFromDto(List<dto.BaseItemDto>? dto, Ref ref) {
    return dto?.map((e) => EpisodeModel.fromBaseDto(e, ref)).toList() ?? [];
  }
}

extension EpisodeListExtensions on List<EpisodeModel> {
  Map<int, List<EpisodeModel>> get episodesBySeason {
    final Map<int, List<EpisodeModel>> groupedItems = {};
    for (int i = 0; i < length; i++) {
      final int seasonIndex = this[i].season;
      groupedItems.putIfAbsent(seasonIndex, () => []).add(this[i]);
    }

    String addPadding(int value) => value.toString().padLeft(6, '0');

    return SplayTreeMap<int, List<EpisodeModel>>.from(
      groupedItems,
      (a, b) => addPadding(a).compareTo(addPadding(b)),
    );
  }

  /// Where you left off: the episode watched last, by when, not by its
  /// number. Half watched, that one; finished, the one after it. A season
  /// finished just now goes on to its next episode, though an earlier season
  /// was left half watched yesterday; a comedy watched on shuffle today opens
  /// on today's episode, though a later one was watched yesterday. It went by
  /// the highest number watched, and with it to whatever was watched out of
  /// order once.
  EpisodeModel? get nextUp {
    final episodes = where((e) => e.season > 0 && e.status == EpisodeStatus.available).toList();
    if (episodes.isEmpty) return null;

    final last = episodes
        .where((e) => e.userData.lastPlayed != null && (e.userData.played || e.userData.progress > 0))
        .sorted((a, b) => a.userData.lastPlayed!.compareTo(b.userData.lastPlayed!))
        .lastOrNull;
    if (last != null) {
      if (!last.userData.played) return last;
      // The one after it, seen before or not - a rewatch goes on where it
      // is; after the very last episode, the first not seen anywhere.
      final next = episodes.indexOf(last) + 1;
      if (next < episodes.length) return episodes[next];
      return episodes.firstWhereOrNull((e) => !e.userData.played) ?? episodes.first;
    }

    // Without dates to go by (an older server, or marked by hand without
    // one): the highest number watched.

    final lastProgressIndex = episodes.lastIndexWhere((e) => e.userData.progress != 0);
    final lastPlayedIndex = episodes.lastIndexWhere((e) => e.userData.played);
    final lastWatchedIndex = [lastProgressIndex, lastPlayedIndex].reduce((a, b) => a > b ? a : b);

    if (lastWatchedIndex >= 0) {
      final current = episodes[lastWatchedIndex];
      if (!current.userData.played && current.userData.progress != 0) {
        return current;
      }

      final nextIndex = lastWatchedIndex + 1;
      if (nextIndex < episodes.length) {
        final next = episodes[nextIndex];
        if (!next.userData.played && next.userData.progress != 0) {
          return next;
        }

        final nextUnplayed = episodes.sublist(nextIndex).firstWhereOrNull(
              (e) => e.status == EpisodeStatus.available && !e.userData.played,
            );
        if (nextUnplayed != null) return nextUnplayed;
      }
    }

    return episodes.firstOrNull;
  }

  bool get allPlayed {
    for (var element in this) {
      if (!element.userData.played) {
        return false;
      }
    }
    return true;
  }
}
