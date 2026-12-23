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
/// [episodes] picks what stands for a show with half-watched episodes: one
/// card, where you left off or the first unfinished, or everything under way.
List<ItemBaseModel> combineContinueRow(
  List<ItemBaseModel> nextUp,
  List<ItemBaseModel> resume, {
  ContinueEpisodes episodes = ContinueEpisodes.last,
  Map<String, DateTime> showsPlayedAt = const {},
}) {
  // A show's half-watched episodes: Resume's, and one only Next up knows of
  // yet - started a moment ago, or past the end of Resume's list.
  final unfinished = <String, List<EpisodeModel>>{};
  final resumed = resume.map((item) => item.id).toSet();
  final started = nextUp.where((item) => item.userData.progress > 0 && !resumed.contains(item.id));
  for (final episode in [...resume, ...started].whereType<EpisodeModel>()) {
    final show = episode.parentId;
    if (show != null) (unfinished[show] ??= []).add(episode);
  }

  // Which of them stand in the row, as the setting asks. The last watched
  // goes by its date, not its place: Resume sends that one first, but one
  // watched since keeps its old place until the rows are fetched again.
  final kept = <String>{};
  final lastOf = <String, String>{};
  for (final list in unfinished.values) {
    switch (episodes) {
      case ContinueEpisodes.last:
        final last = _lastWatched(list);
        kept.add(last.id);
        lastOf[last.parentId!] = last.id;
      case ContinueEpisodes.first:
        kept.add(list.reduce((a, b) => _order(b, a) < 0 ? b : a).id);
      case ContinueEpisodes.all:
        kept.addAll(list.map((episode) => episode.id));
    }
  }

  // Next Up's episode for a show with half-watched ones is either one of them
  // or an episode never started. A never-started one joins them when
  // finishing the one before it was the last thing you did there: when the
  // show was watched after the last of its half-watched ones. Without dates
  // to tell, when it comes after all of them; one before them is then an
  // episode that was skipped or left behind. Where a show has one card, it
  // is then where you left off, in place of the half-watched one; or never,
  // for who takes the unfinished ones first.
  final next = nextUp.where((item) {
    if (item is! EpisodeModel) return true;
    final halfway = unfinished[item.parentId];
    if (halfway == null) return true;
    if (halfway.any((episode) => episode.id == item.id)) return kept.contains(item.id);
    if (episodes == ContinueEpisodes.first) return false;
    final leftAt = _lastWatched(halfway).userData.lastPlayed;
    final watchedAt = showsPlayedAt[item.parentId];
    final joins = leftAt != null && watchedAt != null
        ? watchedAt.isAfter(leftAt)
        : halfway.every((episode) => _order(episode, item) < 0);
    if (joins) kept.remove(lastOf[item.parentId]);
    return joins;
  }).toList();

  // Each thing once: two cards for one item, and a refresh could lose the
  // selection between them.
  final taken = next.map((item) => item.id).toSet();
  final rest = resume
      .where((item) => item is! EpisodeModel || item.parentId == null || kept.contains(item.id))
      .where((item) => taken.add(item.id))
      .toList();

  final played = {..._playedAt(next, showsPlayedAt), ..._playedAt(rest, showsPlayedAt)};
  return [...next, ...rest]..sort((a, b) => (played[b.id] ?? DateTime(0)).compareTo(played[a.id] ?? DateTime(0)));
}

/// The one of [episodes] watched last; the first of them where dates do not
/// say.
EpisodeModel _lastWatched(List<EpisodeModel> episodes) => episodes.reduce((a, b) {
      final (first, second) = (a.userData.lastPlayed, b.userData.lastPlayed);
      return second != null && (first == null || second.isAfter(first)) ? b : a;
    });

/// What to start next out of [videos] that are all on the device: every film
/// not seen or begun, and one episode a show - the one its own page would go
/// on with. All of a show's unseen episodes used to be there, a card each.
List<ItemBaseModel> downloadedNextUp(List<ItemBaseModel> videos) {
  final shows = <String, List<EpisodeModel>>{};
  for (final episode in videos.whereType<EpisodeModel>()) {
    final show = episode.parentId;
    if (show != null) (shows[show] ??= []).add(episode);
  }
  EpisodeModel? nextOf(List<EpisodeModel> episodes) {
    episodes.sort(_order);
    final next = episodes.nextUp;
    if (next != null && !next.userData.played) return next;
    return episodes.where((episode) => !episode.userData.played).firstOrNull;
  }

  final next = {for (final show in shows.entries) show.key: nextOf(show.value)?.id};
  return videos.where((item) {
    if (item.userData.played || item.userData.progress > 0) return false;
    return item is! EpisodeModel || item.parentId == null || next[item.parentId] == item.id;
  }).toList();
}

/// When each show among [items] was last watched, by its episodes' dates.
Map<String, DateTime> showsPlayedAtOf(Iterable<ItemBaseModel> items) {
  final dates = <String, DateTime>{};
  for (final episode in items.whereType<EpisodeModel>()) {
    final show = episode.parentId;
    final played = episode.userData.lastPlayed;
    if (show == null || played == null) continue;
    final known = dates[show];
    if (known == null || played.isAfter(known)) dates[show] = played;
  }
  return dates;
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
/// Best of all, an episode not begun takes the moment its show was last
/// watched ([showsPlayedAt]: when the episode before it was finished) - over
/// an older date of its own too, from when it was seen before. A show not
/// among those dates was watched before the oldest of them. Only
/// without that does it borrow from above, and one with nothing dated above it
/// is at the head of its list and goes to the front - which put every show at
/// the top of Next up ahead of a film watched since, as Next up does not come
/// in the order the shows were watched.
Map<String, DateTime> _playedAt(List<ItemBaseModel> items, Map<String, DateTime> showsPlayedAt) {
  final dates = <String, DateTime>{};
  var above = DateTime(9999);
  final oldest = showsPlayedAt.values.fold<DateTime?>(
      null, (oldest, date) => oldest == null || date.isBefore(oldest) ? date : oldest);
  for (final item in items) {
    final own = item.userData.lastPlayed;
    final show = item is EpisodeModel && item.userData.progress == 0 ? showsPlayedAt[item.parentId] : null;
    if (own != null || show != null) {
      above = own == null || (show != null && show.isAfter(own)) ? show! : own;
    } else {
      if (item is EpisodeModel && oldest != null && above.isAfter(oldest)) above = oldest;
      above = above.subtract(const Duration(microseconds: 1));
    }
    dates[item.id] = above;
  }
  return dates;
}

/// Continue watching and Next up as rows of their own, beside one another: what
/// the combined row would hold, in the row it belongs to - so a show has one
/// card over the two of them, where the setting gives it one.
///
/// Next up is asked for with `enableResumable` so the combined row can be built
/// out of it, which also puts the episodes you are part-way through in it. Next
/// to their own row those would be there twice.
///
/// Without a Next up row on screen, hand over none: a show whose next episode
/// is in no row must keep its half-watched one.
({List<ItemBaseModel> resume, List<ItemBaseModel> nextUp}) splitContinueRows(
  List<ItemBaseModel> nextUp,
  List<ItemBaseModel> resume, {
  ContinueEpisodes episodes = ContinueEpisodes.last,
  Map<String, DateTime> showsPlayedAt = const {},
}) {
  final shown = combineContinueRow(nextUp, resume, episodes: episodes, showsPlayedAt: showsPlayedAt)
      .map((item) => item.id)
      .toSet();
  final resumed = resume.map((item) => item.id).toSet();
  return (
    resume: resume.where((item) => shown.contains(item.id)).toList(),
    nextUp: nextUp.where((item) => shown.contains(item.id) && !resumed.contains(item.id)).toList(),
  );
}

/// A library's recommendation rows with its Continue and Next up rows as the
/// settings ask: one row in place of the first of them when [combine], or the
/// two beside one another (see [splitContinueRows]).
List<RecommendedModel> libraryContinueRows(
  List<RecommendedModel> rows, {
  required bool combine,
  ContinueEpisodes episodes = ContinueEpisodes.last,
  Map<String, DateTime> showsPlayedAt = const {},
}) {
  final resume = rows.where((row) => row.name is Continue).expand((row) => row.posters).toList();
  final nextUp = rows.where((row) => row.name is NextUp).expand((row) => row.posters).toList();
  final apart = combine
      ? null
      : splitContinueRows(nextUp, resume, episodes: episodes, showsPlayedAt: showsPlayedAt);
  final result = <RecommendedModel>[];
  var placed = false;
  for (final row in rows) {
    final isContinue = row.name is Continue || row.name is NextUp;
    if (!isContinue) {
      result.add(row);
    } else if (apart != null) {
      result.add(row.copyWith(posters: row.name is NextUp ? apart.nextUp : apart.resume));
    } else if (!placed) {
      placed = true;
      result.add(RecommendedModel(
        name: const Continue(),
        posters: combineContinueRow(nextUp, resume, episodes: episodes, showsPlayedAt: showsPlayedAt),
      ));
    }
  }
  return result..removeWhere((row) => row.posters.isEmpty);
}
