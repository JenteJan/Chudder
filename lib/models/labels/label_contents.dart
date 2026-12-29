import 'dart:collection';

import 'package:flutter/foundation.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/season_model.dart';
import 'package:chudder/models/labels/label_book.dart';
import 'package:chudder/models/labels/label_rule.dart';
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

/// The titles a label's filters let in, as far as they are known.
@immutable
class LabelMatches {
  const LabelMatches({
    this.titles = const [],
    this.loading = false,
    this.failed = false,
    this.more = false,
    this.total = 0,
  });

  final List<LabelFact> titles;
  final bool loading;
  final bool failed;

  /// There are more on the server than [titles].
  final bool more;

  /// How many there are, here or not.
  final int total;

  @override
  bool operator ==(Object other) =>
      other is LabelMatches &&
      other.loading == loading &&
      other.failed == failed &&
      other.more == more &&
      other.total == total &&
      LabelTitles.same(other.titles, titles);

  @override
  int get hashCode => Object.hash(loading, failed, more, total, titles.length);
}

/// Titles as a list of cards to show, each card made when it is asked for.
class LabelTitles extends ListBase<ItemBaseModel> {
  LabelTitles(this.facts);

  final List<LabelFact> facts;

  @override
  int get length => facts.length;
  @override
  set length(int value) => throw UnsupportedError('read only');
  @override
  ItemBaseModel operator [](int index) => facts[index].model();
  @override
  void operator []=(int index, ItemBaseModel value) => throw UnsupportedError('read only');

  /// Whether [a] and [b] are the same titles, none of them changed.
  static bool same(List<LabelFact> a, List<LabelFact> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i].source, b[i].source)) return false;
    }
    return true;
  }

  static List<String> idsOf(List<ItemBaseModel> items) =>
      items is LabelTitles ? [for (final fact in items.facts) fact.id] : [for (final item in items) item.id];

  /// The shows of [items], or the films.
  static List<ItemBaseModel> ofKind(List<ItemBaseModel> items, {required bool series}) => items is LabelTitles
      ? LabelTitles([
          for (final fact in items.facts)
            if (fact.series == series) fact,
        ])
      : [
          for (final item in items)
            if ((item.type == FladderItemType.series) == series) item,
        ];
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
    this.matching = false,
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

  /// What its filters let in is still being looked up.
  final bool matching;

  bool get complete => !loading && !failed;
  bool get loading => wanted.isNotEmpty || matching;

  /// Whether there are both films and shows in it.
  bool get mixed {
    final items = this.items;
    bool some(bool series) => items is LabelTitles
        ? items.facts.any((fact) => fact.series == series)
        : items.any((item) => (item.type == FladderItemType.series) == series);
    return some(true) && some(false);
  }

  /// The contents of a [label] with filters: what those let in, but for what
  /// was taken out by hand, and what was put in by hand.
  ///
  /// Everything is put in order from what is known of each title; the cards
  /// themselves are made as they are shown.
  factory LabelContents.filtered(
    LabelBook book,
    MediaLabel label,
    LabelItemsState known,
    LabelMatches matches,
    DateTime now, {
    int? limit,
    bool Function(String id)? only,
  }) {
    final sort = limit == null ? label.sort : label.homeSort;
    final marks = book.marks[label.id] ?? const <String, LabelMark>{};
    const matched = LabelMark(0, LabelMark.inside);
    final shown = <(LabelFact, int)>[], watched = <(LabelFact, int)>[];
    var out = 0;
    final hiding = label.watched == LabelWatched.hide;
    void put(LabelFact fact, LabelMark mark, int at) {
      final hidden =
          hiding && fact.played && hides(label, mark, UserData(played: true, lastPlayed: fact.lastPlayed));
      (hidden ? watched : shown).add((fact, at));
    }

    final byHand = <String, LabelFact>{};
    for (final fact in matches.titles) {
      final mark = marks[fact.id];
      if (mark == null || mark.state == LabelMark.cleared || mark.state == LabelMark.kept) {
        put(fact, matched, fact.added?.millisecondsSinceEpoch ?? 0);
      } else if (mark.isIn) {
        byHand[fact.id] = fact;
      } else {
        out++;
      }
    }
    final wanted = <String>[];
    var failed = matches.failed, more = matches.more;
    // A row looks at no more of what was put in by hand than it can show.
    final all = _put(book, label, only);
    final (entries, cut) = _forRow(all, sort, now, limit);
    if (entries.length < all.length) more = true;
    final before = shown.length;
    var missing = 0;
    for (final MapEntry(key: id, value: mark) in entries) {
      final enough = missing >= kLabelRowRequest ? kLabelRowRequestMost : kLabelRowRequest;
      if (cut != null && (shown.length - before >= cut || wanted.length >= enough)) {
        more = true;
        break;
      }
      final item = known.items[id];
      final fact = item == null ? byHand[id] : LabelFact.of(item);
      if (fact != null) {
        put(fact, mark, mark.at);
      } else if (known.failed.contains(id)) {
        failed = true;
      } else if (known.missing.contains(id)) {
        missing++;
      } else {
        wanted.add(id);
      }
    }
    final long = limit != null && shown.length > limit;
    final items = _inOrder(shown, sort, now, limit: limit);
    return LabelContents(
      label: label,
      items: LabelTitles(items),
      watched: LabelTitles(_inOrder(watched, sort, now)),
      wanted: wanted,
      failed: failed,
      more: more || long,
      marked: matches.total - out + all.length - byHand.length,
      matching: matches.loading,
    );
  }

  /// With a [limit] only the first ones: a row of thousands is not put in
  /// order for the twelve it shows.
  static List<LabelFact> _inOrder(List<(LabelFact, int)> titles, LabelSort sort, DateTime now, {int? limit}) {
    int byName(LabelFact a, LabelFact b) => a.sortName.compareTo(b.sortName);
    int Function(LabelFact a, LabelFact b) then(int Function(LabelFact a, LabelFact b) first) => (a, b) {
      final order = first(a, b);
      return order != 0 ? order : byName(a, b);
    };
    if (sort == LabelSort.added) {
      final newest = _first(titles, limit, (a, b) {
        final newest = b.$2.compareTo(a.$2);
        return newest != 0 ? newest : byName(a.$1, b.$1);
      });
      return [for (final (fact, _) in newest) fact];
    }
    final facts = [for (final (fact, _) in titles) fact];
    if (sort == LabelSort.daily) {
      return _firstToday(facts, now, limit);
    }
    Duration length(LabelFact fact) => switch (fact.runTime) {
      final runTime? when runTime > Duration.zero => runTime,
      _ => const Duration(days: 999),
    };
    // What a title does not say goes last.
    return _first(facts, limit, switch (sort) {
      LabelSort.newest => then((a, b) => (b.year ?? 0).compareTo(a.year ?? 0)),
      LabelSort.shortest => then((a, b) => length(a).compareTo(length(b))),
      LabelSort.rating => then((a, b) => (b.score ?? -1).compareTo(a.score ?? -1)),
      _ => byName,
    });
  }

  /// [all] in order, or the first [limit] of them, for which the rest is
  /// looked at once and not put in order.
  static List<T> _first<T>(List<T> all, int? limit, int Function(T a, T b) compare) {
    if (limit == null || all.length <= limit) return all..sort(compare);
    final first = <T>[];
    for (final one in all) {
      if (first.length == limit && compare(one, first.last) >= 0) continue;
      var at = first.length;
      while (at > 0 && compare(first[at - 1], one) > 0) {
        at--;
      }
      first.insert(at, one);
      if (first.length > limit) first.removeLast();
    }
    return first;
  }

  /// [facts] in the order of today, or the first [limit] of them.
  static List<LabelFact> _firstToday(List<LabelFact> facts, DateTime now, int? limit) {
    if (limit == null || facts.length <= limit) {
      final place = {for (final fact in facts) fact.id: labelDayPlace(fact.seed, now)};
      return facts..sort((a, b) => place[a.id]!.compareTo(place[b.id]!));
    }
    final day = labelDay(now);
    final first = <(int, LabelFact)>[];
    for (final fact in facts) {
      final place = labelSeed(day, fact.seed);
      if (first.length == limit && place >= first.last.$1) continue;
      var at = first.length;
      while (at > 0 && first[at - 1].$1 > place) {
        at--;
      }
      first.insert(at, (place, fact));
      if (first.length > limit) first.removeLast();
    }
    return [for (final (_, fact) in first) fact];
  }

  /// The contents of [label] in [book], as far as [known] has them. With a
  /// [limit] only as much is looked at, and asked for, as a row needs; and
  /// with [only] nothing but the titles that lets through.
  factory LabelContents.of(
    LabelBook book,
    MediaLabel label,
    LabelItemsState known,
    DateTime now, {
    int? limit,
    bool Function(String id)? only,
  }) {
    final sort = limit == null ? label.sort : label.homeSort;
    final all = _put(book, label, only);
    final (entries, cut) = _forRow(all, sort, now, limit);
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
    _order(shown, sort, now);
    _order(watched, sort, now);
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

  static List<MapEntry<String, LabelMark>> _put(LabelBook book, MediaLabel label, bool Function(String id)? only) {
    final all = book.contents(label.id);
    return only == null
        ? all
        : [
            for (final entry in all)
              if (only(entry.key)) entry,
          ];
  }

  /// What of [all] a row of [limit] titles is worked out from, and after how
  /// many shown it has enough.
  static (List<MapEntry<String, LabelMark>>, int?) _forRow(
    List<MapEntry<String, LabelMark>> all,
    LabelSort sort,
    DateTime now,
    int? limit,
  ) {
    if (limit == null) return (all, null);
    // By when it was put in, and by the day, is known beforehand what comes
    // first.
    if (sort == LabelSort.added) return (all, limit);
    if (sort == LabelSort.daily) {
      final place = {for (final entry in all) entry.key: _dailyPlace(entry.key, now)};
      return ([...all]..sort((a, b) => place[a.key]!.compareTo(place[b.key]!)), limit);
    }
    return (all.length > kLabelRowSorted ? all.sublist(0, kLabelRowSorted) : all, null);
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

  static const _picks = 10;

  /// The titles to turn through at the top, mixed by [seed]: those not
  /// watched yet, with a picture.
  List<ItemBaseModel> picks(int seed) {
    final items = this.items;
    if (items is LabelTitles) {
      // Of thousands only as many as anybody asks for are looked at.
      final fresh = items.facts.where((fact) => !fact.played).toList();
      final from = fresh.isNotEmpty ? fresh : [...items.facts];
      final place = {for (final fact in from) fact.id: labelSeed('$seed', fact.seed)};
      from.sort((a, b) => place[a.id]!.compareTo(place[b.id]!));
      return from
          // Some have no picture.
          .take(_picks * 3)
          .map((fact) => fact.model())
          .where((item) => item.images?.backDrop?.isNotEmpty ?? false)
          .take(_picks)
          .toList();
    }
    final fit = [
      for (final item in items)
        if (item.images?.backDrop?.isNotEmpty ?? false) item,
    ];
    final fresh = fit.where((item) => !item.userData.played).toList();
    final from = fresh.isNotEmpty ? fresh : fit;
    final place = {for (final item in from) item.id: labelSeed('$seed', labelSeed(item.id))};
    from.sort((a, b) => place[a.id]!.compareTo(place[b.id]!));
    return from.take(_picks).toList();
  }

  static int _dailyPlace(String id, DateTime now) => labelDayPlace(labelSeed(id), now);

  @override
  bool operator ==(Object other) =>
      other is LabelContents &&
      other.label == label &&
      other.failed == failed &&
      other.more == more &&
      other.marked == marked &&
      other.matching == matching &&
      _identical(other.items, items) &&
      _identical(other.watched, watched) &&
      listEquals(other.wanted, wanted);

  /// Two of one title are equal, also when one of them has been watched since.
  static bool _identical(List<ItemBaseModel> a, List<ItemBaseModel> b) {
    if (a is LabelTitles && b is LabelTitles) return LabelTitles.same(a.facts, b.facts);
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(label, failed, more, marked, matching, items.length, watched.length, wanted.length);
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
