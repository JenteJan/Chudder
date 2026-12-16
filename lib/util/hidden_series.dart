import 'package:chudder/models/home_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/util/synced_memory.dart';

/// A show someone took out of Next up and Continue watching - or put back.
///
/// Put back is kept too (as [hidden] false), so that the choice travels: the
/// account's list is merged per show, the latest choice winning, and a show
/// simply left off one device's list would come back from the others'.
class HiddenSeries implements SyncedMemoryEntry {
  const HiddenSeries({
    required this.userId,
    required this.id,
    required this.name,
    required this.at,
    this.hidden = true,
  });

  final String userId;

  /// The show's id.
  final String id;
  final String name;

  /// When it was hidden or put back. A show hidden comes back by itself once
  /// an episode is added after this.
  @override
  final DateTime at;
  final bool hidden;

  @override
  String get key => '$userId:$id';

  @override
  Map<String, Object?> toMap() => {
    'userId': userId,
    'id': id,
    'name': name,
    'savedAt': at.toUtc().toIso8601String(),
    'hidden': hidden,
  };

  static HiddenSeries? fromMap(Object? map) {
    if (map is! Map || map['id'] is! String) return null;
    final at = DateTime.tryParse('${map['savedAt']}');
    if (at == null) return null;
    return HiddenSeries(
      userId: '${map['userId'] ?? ''}',
      id: map['id'] as String,
      name: '${map['name'] ?? ''}',
      at: at,
      hidden: map['hidden'] != false,
    );
  }

  /// Both lists together, per show the latest choice; at most [keep], the
  /// latest.
  static List<HiddenSeries> merge(Iterable<HiddenSeries> a, Iterable<HiddenSeries> b, {int keep = 500}) =>
      mergeLatest(a, b, keep: keep);
}

/// The show [item] belongs to, as a hidden-show list knows it: an episode's
/// show, or the show itself.
String? seriesIdOf(ItemBaseModel item) => switch (item) {
  EpisodeModel episode => episode.parentId,
  SeriesModel series => series.id,
  _ => null,
};

/// Whether [item] is kept out of Next up and Continue watching: it is (an
/// episode of) a show in [hiddenSeries].
bool hiddenFromContinue(ItemBaseModel item, Set<String> hiddenSeries) {
  if (hiddenSeries.isEmpty) return false;
  final series = seriesIdOf(item);
  return series != null && hiddenSeries.contains(series);
}

/// [items] without the hidden shows' episodes: the one filter every Next up
/// and Continue watching row goes through - the home page, its snapshot, the
/// library tabs. The same list back when nothing in it is hidden.
List<T> withoutHiddenSeries<T extends ItemBaseModel>(List<T> items, Set<String> hiddenSeries) {
  if (hiddenSeries.isEmpty || !items.any((item) => hiddenFromContinue(item, hiddenSeries))) return items;
  return items.where((item) => !hiddenFromContinue(item, hiddenSeries)).toList();
}

extension HomeWithoutHiddenSeries on HomeModel {
  /// The home rows to carry on with, without the hidden shows; the same
  /// model back when nothing in them is hidden.
  HomeModel withoutHidden(Set<String> hiddenSeries) {
    if (hiddenSeries.isEmpty) return this;
    final resume = withoutHiddenSeries(resumeVideo, hiddenSeries);
    final next = withoutHiddenSeries(nextUp, hiddenSeries);
    final combined = withoutHiddenSeries(continueWatching, hiddenSeries);
    if (identical(resume, resumeVideo) && identical(next, nextUp) && identical(combined, continueWatching)) {
      return this;
    }
    return copyWith(resumeVideo: resume, nextUp: next, continueWatching: combined);
  }
}
