import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/season_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/models/items/special_feature_model.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';

extension on Iterable<EpisodeModel> {
  /// How many are there to watch and have not been.
  int get unwatched =>
      where((episode) => episode.status == EpisodeStatus.available && episode.userData.played == false).length;
}

extension SeasonWatched on SeasonModel {
  /// This season with its own out of [all] the show's episodes, and what they
  /// say of it: Jellyfin 12 sends no word of a season's count.
  SeasonModel withEpisodes(List<EpisodeModel> all) {
    final own = all.where((episode) => episode.season == season).toList();
    final unwatched = own.unwatched;
    return copyWith(
      episodes: own,
      userData: UserData(
        unPlayedItemCount: unwatched,
        played: unwatched == 0,
      ),
    );
  }
}

extension SeriesWatched on SeriesModel {
  /// This show's page with [update] folded in: into the show, its episodes,
  /// its extras and what is like it, and through the episodes into the counts
  /// of the seasons and of the show. The show itself when it is about none of
  /// them.
  SeriesModel withUserData(UserDataUpdate update) {
    final before = availableEpisodes ?? const <EpisodeModel>[];
    final episodes = update.over(before);
    final moved = !identical(episodes, before);
    final shownRelated = update.over(related);
    final extras = specialFeatures ?? const <SpecialFeatureModel>[];
    final features = update.over(extras);
    final early = selectedEpisode;
    final earlyData = early == null ? null : update[early.id];
    final own = update[id];
    if (!moved &&
        own == null &&
        earlyData == null &&
        identical(shownRelated, related) &&
        identical(features, extras)) {
      return this;
    }

    var watched = own ?? userData;
    // Not watched, and nothing left to watch: an answer that leaves the count
    // out, as one to a favourite may.
    if (!watched.played && (watched.unPlayedItemCount ?? 0) == 0) {
      watched = watched.copyWith(unPlayedItemCount: userData.unPlayedItemCount);
    }
    if (moved && episodes.any((episode) => episode.status == EpisodeStatus.available)) {
      final unwatched = episodes.unwatched;
      watched = watched.copyWith(unPlayedItemCount: unwatched, played: unwatched == 0);
    }

    return copyWith(
      userData: watched,
      availableEpisodes: moved ? episodes : availableEpisodes,
      seasons: moved ? seasons?.map((season) => season.withEpisodes(episodes)).toList() : seasons,
      selectedEpisode: earlyData == null ? early : early?.copyWith(userData: earlyData),
      specialFeatures: specialFeatures == null ? null : features,
      related: shownRelated,
    );
  }
}
