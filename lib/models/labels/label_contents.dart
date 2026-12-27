import 'package:flutter/foundation.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/season_model.dart';
import 'package:chudder/models/labels/label_book.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/models/local_media/local_media_entry.dart';

/// How many titles a label's row on Home shows; the rest is on its page.
const kLabelRowItems = 12;

/// How many titles a row asks the server for at first: some of them may have
/// been watched, and are not shown.
const kLabelRowRequest = 24;

/// And how many at a time once most of those turned out to be watched.
const kLabelRowRequestMore = 100;

/// And once most turned out not to be there at all: offline, with a few of a
/// large label's titles on the device.
const kLabelRowRequestMost = 1000;

/// How many titles a row on Home in an order of their own - by name, by year -
/// is worked out from, the last ones put in: each has to be here before the
/// first one is known. The page goes by all of them.
const kLabelRowSorted = 500;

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
    final all = book.contents(label.id);
    var entries = all;
    // By when it was put in, and by the day, is known beforehand what comes
    // first.
    final cut = label.sort == LabelSort.added || label.sort == LabelSort.daily ? limit : null;
    if (cut != null && label.sort == LabelSort.daily) {
      final place = {for (final entry in all) entry.key: _dailyPlace(entry.key, now)};
      entries = [...all]..sort((a, b) => place[a.key]!.compareTo(place[b.key]!));
    } else if (limit != null && cut == null && all.length > kLabelRowSorted) {
      entries = all.sublist(0, kLabelRowSorted);
    }
    final shown = <ItemBaseModel>[], watched = <ItemBaseModel>[], wanted = <String>[];
    var failed = false, more = entries.length < all.length, missing = 0;
    for (final MapEntry(key: id, value: mark) in entries) {
      final enough = missing >= kLabelRowRequest
          ? kLabelRowRequestMost
          : watched.length < kLabelRowItems
          ? kLabelRowRequest
          : kLabelRowRequestMore;
      if (cut != null && (shown.length >= cut || wanted.length >= enough)) {
        more = true;
        break;
      }
      final item = known.items[id];
      if (item != null) {
        (hides(label, mark, item.userData) ? watched : shown).add(item);
      } else if (known.failed.contains(id)) {
        failed = true;
      } else if (known.missing.contains(id)) {
        missing++;
      } else if (cut == null || !failed) {
        // With no answer to the first ones a row does not go on to the next.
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
      marked: all.length,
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

  /// The titles to put at the top today, the first one first: those not
  /// watched yet, with a picture. Another order every day, the same one on
  /// every device.
  List<ItemBaseModel> picks(DateTime now) {
    final fit = [
      for (final item in items)
        if (item.images?.backDrop?.isNotEmpty ?? false) item,
    ];
    final fresh = fit.where((item) => !item.userData.played).toList();
    final from = fresh.isNotEmpty ? fresh : fit;
    final place = {for (final item in from) item.id: _dailyPlace(item.id, now)};
    return from..sort((a, b) => place[a.id]!.compareTo(place[b.id]!));
  }

  /// Where [id] comes on the day of [now], the same on every device.
  static int _dailyPlace(String id, DateTime now) {
    final local = now.toLocal();
    var hash = 0x811c9dc5;
    for (final unit in '$id${local.year}-${local.month}-${local.day}'.codeUnits) {
      // Times 0x01000193 in two parts: whole it is more than a number in a
      // browser holds.
      hash ^= unit;
      hash = (hash * 0x193 + (hash & 0xff) * 0x1000000) & 0xffffffff;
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
      _identical(other.items, items) &&
      _identical(other.watched, watched) &&
      listEquals(other.wanted, wanted);

  /// Two of one title are equal, also when one of them has been watched since.
  static bool _identical(List<ItemBaseModel> a, List<ItemBaseModel> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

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

  /// Null for what takes no labels: music, books, people, channels, and files
  /// of this device that the server does not know.
  static LabelTarget? of(ItemBaseModel item) => switch (item) {
    _ when isLocalMediaId(item.id) => null,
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
