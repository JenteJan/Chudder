import 'package:flutter/foundation.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/season_model.dart';
import 'package:chudder/models/labels/label_book.dart';
import 'package:chudder/models/labels/media_label.dart';

/// How many titles a label's row on Home shows; the rest is on its page.
const kLabelRowItems = 12;

/// How many titles a row asks the server for at first: some of them may have
/// been watched, and are not shown.
const kLabelRowRequest = 24;

/// And how many at a time once most of those turned out to be watched.
const kLabelRowRequestMore = 100;

/// What is known of the titles in labels, by id.
@immutable
class LabelItemsState {
  const LabelItemsState({this.items = const {}, this.missing = const {}, this.failed = const {}});

  final Map<String, ItemBaseModel> items;

  /// Not on the server any more, or - offline - not on this device.
  final Set<String> missing;

  /// Asked for, without an answer.
  final Set<String> failed;

  bool knows(String id) => items.containsKey(id) || missing.contains(id);
}

/// A label as it is shown: its titles in its own order, without the watched
/// ones when it hides those.
@immutable
class LabelContents {
  const LabelContents({
    required this.label,
    this.items = const [],
    this.watched = const [],
    this.wanted = const [],
    this.failed = false,
    this.more = false,
    this.marked = 0,
  });

  final MediaLabel label;
  final List<ItemBaseModel> items;

  /// In it, and out of view because they have been watched.
  final List<ItemBaseModel> watched;

  /// What has to be asked for before this is complete.
  final List<String> wanted;

  /// Some of it was asked for in vain.
  final bool failed;

  /// There is more in it than [items], left out of a row.
  final bool more;

  /// How many titles it was given, in view or not.
  final int marked;

  bool get complete => wanted.isEmpty && !failed;
  bool get loading => wanted.isNotEmpty;

  /// The contents of [label] in [book], as far as [known] has them. With a
  /// [limit] only as much is looked at, and asked for, as a row needs.
  factory LabelContents.of(LabelBook book, MediaLabel label, LabelItemsState known, DateTime now, {int? limit}) {
    final entries = book.contents(label.id);
    // Only by when it was put in is known beforehand what comes first.
    final cut = label.sort == LabelSort.added ? limit : null;
    final shown = <ItemBaseModel>[], watched = <ItemBaseModel>[], wanted = <String>[];
    var failed = false, more = false;
    for (final MapEntry(key: id, value: mark) in entries) {
      if (cut != null &&
          (shown.length >= cut ||
              wanted.length >= (watched.length < kLabelRowItems ? kLabelRowRequest : kLabelRowRequestMore))) {
        more = true;
        break;
      }
      final item = known.items[id];
      if (item != null) {
        (hides(label, mark, item.userData) ? watched : shown).add(item);
      } else if (known.failed.contains(id)) {
        failed = true;
      } else if (!known.missing.contains(id)) {
        wanted.add(id);
      }
    }
    _order(shown, label.sort, now);
    _order(watched, label.sort, now);
    final long = limit != null && shown.length > limit;
    return LabelContents(
      label: label,
      items: long ? shown.sublist(0, limit) : shown,
      watched: watched,
      wanted: wanted,
      failed: failed,
      more: more || long,
      marked: entries.length,
    );
  }

  /// Whether something watched is out of view in [label]. Put in after it had
  /// been watched it stays, until it is watched once more.
  static bool hides(MediaLabel label, LabelMark mark, UserData data) {
    if (label.watched != LabelWatched.hide || !data.played) return false;
    if (mark.state != LabelMark.insideAgain) return true;
    final last = data.lastPlayed;
    return last != null && last.millisecondsSinceEpoch > mark.at;
  }

  static void _order(List<ItemBaseModel> items, LabelSort sort, DateTime now) {
    if (sort == LabelSort.added || items.length < 2) return;
    int byName(ItemBaseModel a, ItemBaseModel b) => _sortName(a).compareTo(_sortName(b));
    int Function(ItemBaseModel a, ItemBaseModel b) then(int Function(ItemBaseModel a, ItemBaseModel b) first) =>
        (a, b) {
          final order = first(a, b);
          return order != 0 ? order : byName(a, b);
        };
    if (sort == LabelSort.daily) {
      final place = {for (final item in items) item.id: _dailyPlace(item.id, now)};
      items.sort((a, b) => place[a.id]!.compareTo(place[b.id]!));
      return;
    }
    // What a title does not say goes last.
    items.sort(switch (sort) {
      LabelSort.newest => then((a, b) => _year(b).compareTo(_year(a))),
      LabelSort.shortest => then((a, b) => _length(a).compareTo(_length(b))),
      LabelSort.rating => then(
        (a, b) => (b.overview.communityRating ?? -1).compareTo(a.overview.communityRating ?? -1),
      ),
      _ => byName,
    });
  }

  static String _sortName(ItemBaseModel item) => (item.overview.sortName ?? item.name).toLowerCase();
  static int _year(ItemBaseModel item) => item.overview.productionYear ?? item.overview.yearAired ?? 0;
  static Duration _length(ItemBaseModel item) => switch (item.overview.runTime) {
    final runTime? when runTime > Duration.zero => runTime,
    _ => const Duration(days: 999),
  };

  /// The title to put at the top today: one of those not watched yet, with a
  /// picture. Another one every day, the same one on every device.
  ItemBaseModel? pick(DateTime now, {bool Function(ItemBaseModel item)? where}) {
    final fit = [
      for (final item in items)
        if ((item.images?.backDrop?.isNotEmpty ?? false) && (where?.call(item) ?? true)) item,
    ];
    final fresh = fit.where((item) => !item.userData.played).toList();
    final from = fresh.isNotEmpty ? fresh : fit;
    if (from.isEmpty) return null;
    return from.reduce((a, b) => _dailyPlace(a.id, now) <= _dailyPlace(b.id, now) ? a : b);
  }

  /// Where [id] comes on the day of [now], the same on every device.
  static int _dailyPlace(String id, DateTime now) {
    final local = now.toLocal();
    var hash = 0x811c9dc5;
    for (final unit in '$id${local.year}-${local.month}-${local.day}'.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return hash;
  }

  @override
  bool operator ==(Object other) =>
      other is LabelContents &&
      other.label == label &&
      other.failed == failed &&
      other.more == more &&
      other.marked == marked &&
      listEquals(other.items, items) &&
      listEquals(other.watched, watched) &&
      listEquals(other.wanted, wanted);

  @override
  int get hashCode => Object.hash(label, failed, more, marked, items.length, watched.length, wanted.length);
}

/// What gets the label when something is given one: an episode's or a
/// season's show, anything else itself. A label full of loose episodes is of
/// no use to anybody.
@immutable
class LabelTarget {
  const LabelTarget({required this.id, required this.name, this.item, this.ofShow = false});

  final String id;
  final String name;

  /// The thing itself, where that is what was given.
  final ItemBaseModel? item;

  /// Whether it is the show of what was asked about.
  final bool ofShow;

  /// Null for what takes no labels: music, books, people, channels.
  static LabelTarget? of(ItemBaseModel item) => switch (item) {
    EpisodeModel(:final parentId?, :final seriesName) => LabelTarget(
      id: parentId,
      name: seriesName ?? item.name,
      ofShow: true,
    ),
    SeasonModel(:final showId, :final seriesName) when showId.isNotEmpty => LabelTarget(
      id: showId,
      name: seriesName,
      ofShow: true,
    ),
    _
        when item.type == FladderItemType.movie ||
            item.type == FladderItemType.series ||
            item.type == FladderItemType.video =>
      LabelTarget(id: item.id, name: item.name, item: item),
    _ => null,
  };
}
