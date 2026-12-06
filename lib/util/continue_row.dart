import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/recommended_model.dart';
import 'package:chudder/models/settings/home_settings_model.dart';

/// The one row of things to carry on with, newest first: what you are in the
/// middle of and what you would start next, whether or not you finished the
/// last of it.
///
/// The server does the harder half. Asked with `enableResumable`, Next Up
/// answers with one episode per show - the one you are part-way through, or
/// the one after the last you finished - so a show is answered for once and
/// only once. What is left is everything Next Up knows nothing about, films
/// above all, which Resume carries.
///
/// [episodes] picks which of a show's half-watched episodes stay; the next
/// episode joins them when you finished the last one you watched.
List<ItemBaseModel> combineContinueRow(
  List<ItemBaseModel> nextUp,
  List<ItemBaseModel> resume, {
  ContinueEpisodes episodes = ContinueEpisodes.last,
  Map<String, DateTime> showsPlayedAt = const {},
}) {
  // A show's half-watched episodes, newest first as Resume sends them.
  final unfinished = <String, List<EpisodeModel>>{};
  for (final episode in resume.whereType<EpisodeModel>()) {
    final show = episode.parentId;
    if (show != null) (unfinished[show] ??= []).add(episode);
  }

  // Which of them stand in the row, as the setting asks. The last watched is
  // the one Resume sends first.
  final kept = <String>{};
  for (final list in unfinished.values) {
    switch (episodes) {
      case ContinueEpisodes.last:
        kept.add(list.first.id);
      case ContinueEpisodes.first:
        kept.add(list.reduce((a, b) => _order(b, a) < 0 ? b : a).id);
      case ContinueEpisodes.all:
        kept.addAll(list.map((episode) => episode.id));
    }
  }

  // Next Up's episode for a show with half-watched ones is either one of them
  // or an episode never started. A never-started one after all of them is
  // the one after the episode you finished last - finishing was the last
  // thing you did there - and joins them. One before them is an episode that
  // was skipped or left behind, and showing it hid the one with the progress
  // on it.
  final next = nextUp.where((item) {
    if (item is! EpisodeModel) return true;
    final started = unfinished[item.parentId];
    if (started == null) return true;
    if (started.any((episode) => episode.id == item.id)) return kept.contains(item.id);
    return started.every((episode) => _order(episode, item) < 0);
  }).toList();

  final taken = next.map((item) => item.id).toSet();
  final rest = resume
      .where((item) => !taken.contains(item.id) && (item is! EpisodeModel || item.parentId == null || kept.contains(item.id)))
      .toList();

  final played = {..._playedAt(next, showsPlayedAt), ..._playedAt(rest, showsPlayedAt)};
  return [...next, ...rest]..sort((a, b) => (played[b.id] ?? DateTime(0)).compareTo(played[a.id] ?? DateTime(0)));
}

/// Where two episodes of one show stand in its order: season, then episode.
int _order(EpisodeModel a, EpisodeModel b) =>
    a.season != b.season ? a.season.compareTo(b.season) : a.episode.compareTo(b.episode);

/// When each item of one server-ordered list was last played, filled in for
/// the ones the server leaves blank.
///
/// Both lists arrive newest first, but a date only comes with an item that has
/// actually been played: the episode after the one you finished has none at
/// all. Each of those takes the date of the dated item above it and a moment
/// less, which leaves it exactly where the server put it and still lets the
/// other list slot in around it.
///
/// Best of all, an episode never started takes the moment its show was last
/// watched ([showsPlayedAt]: when the episode before it was finished). Only
/// without that does it borrow from above, and one with nothing dated above it
/// is at the head of its list and goes to the front - which put every show at
/// the top of Next up ahead of a film watched since, as Next up does not come
/// in the order the shows were watched.
Map<String, DateTime> _playedAt(List<ItemBaseModel> items, Map<String, DateTime> showsPlayedAt) {
  final dates = <String, DateTime>{};
  var above = DateTime(9999);
  for (final item in items) {
    final show = item is EpisodeModel ? showsPlayedAt[item.parentId] : null;
    above = item.userData.lastPlayed ?? show ?? above.subtract(const Duration(microseconds: 1));
    dates[item.id] = above;
  }
  return dates;
}

/// Next up as its own row, beside a Continue watching row.
///
/// Next up is asked for with `enableResumable` so the combined row can be built
/// out of it, which also puts the episodes you are part-way through in it. Next
/// to their own row those are there twice.
List<ItemBaseModel> nextUpBesideResume(List<ItemBaseModel> nextUp, List<ItemBaseModel> resume) {
  final resumed = resume.map((item) => item.id).toSet();
  return nextUp.where((item) => !resumed.contains(item.id)).toList();
}

/// A library's recommendation rows with its Continue and Next up rows as the
/// settings ask: one row in place of the first of them when [combine], or Next
/// up without what Continue already has.
List<RecommendedModel> libraryContinueRows(
  List<RecommendedModel> rows, {
  required bool combine,
  ContinueEpisodes episodes = ContinueEpisodes.last,
}) {
  final resume = rows.where((row) => row.name is Continue).expand((row) => row.posters).toList();
  final nextUp = rows.where((row) => row.name is NextUp).expand((row) => row.posters).toList();
  final result = <RecommendedModel>[];
  var placed = false;
  for (final row in rows) {
    final isContinue = row.name is Continue || row.name is NextUp;
    if (!isContinue) {
      result.add(row);
    } else if (!combine) {
      result.add(row.name is NextUp ? row.copyWith(posters: nextUpBesideResume(row.posters, resume)) : row);
    } else if (!placed) {
      placed = true;
      result.add(RecommendedModel(name: const Continue(), posters: combineContinueRow(nextUp, resume, episodes: episodes)));
    }
  }
  return result..removeWhere((row) => row.posters.isEmpty);
}
