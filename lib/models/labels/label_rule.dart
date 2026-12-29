import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/providers/library_cache/library_entry.dart' show cleanSearchText;

/// What a rule asks of what has been watched.
enum LabelRuleWatched { unwatched, started, watched }

/// Whether a show is still being made.
enum LabelRuleStatus { continuing, ended }

/// The filters a label fills itself by: a title is in when all of them fit,
/// and of the genres, years, studios, tags, age ratings and labels one is
/// enough.
///
/// Kept as it is stored, so what a later version adds to a rule survives a
/// change made in this one. Two rules that say the same are equal.
@immutable
class LabelRule {
  LabelRule([Map<String, Object?> json = const {}])
    : json = Map.unmodifiable({
        for (final key in json.keys.toList()..sort())
          if (!_blank(json[key])) key: json[key],
      });

  /// The rule stored as [value]; null for none, or one that asks nothing.
  static LabelRule? read(Object? value) {
    if (value is! Map) return null;
    final rule = LabelRule({for (final entry in value.entries) '${entry.key}': entry.value});
    return rule.isEmpty ? null : rule;
  }

  final Map<String, Object?> json;

  static const _kind = 'k';
  static const _libraries = 'b';
  static const _genres = 'g';
  static const _tags = 't';
  static const _studios = 's';
  static const _ages = 'o';
  static const _from = 'y';
  static const _to = 'z';
  static const _score = 'r';
  static const _critics = 'c';
  static const _minutes = 'l';
  static const _watched = 'w';
  static const _favourite = 'f';
  static const _text = 'q';
  static const _notGenres = 'x';
  static const _spans = 'd';
  static const _longer = 'm';
  static const _days = 'a';
  static const _status = 'e';
  static const _labels = 'i';
  static const _notLabels = 'n';

  /// What narrows. Only films, or only one library, is no choice yet.
  static const _narrowing = {
    _genres, _tags, _studios, _ages, _from, _to, _score, _critics, _minutes, _watched, _favourite, _text, //
    _notGenres, _spans, _longer, _days, _status, _labels, _notLabels, //
  };

  static bool _blank(Object? value) =>
      value == null || value == false || value == '' || (value is List && value.isEmpty);

  /// Whether it asks nothing, and so would let everything in.
  bool get isEmpty => json.keys.every((key) => key == _kind || key == _libraries);

  /// Whether there is something in it this version knows. A rule only a later
  /// version understands lets nothing in here, rather than everything.
  bool get understood => json.keys.any(_narrowing.contains);

  /// Shows alone, films alone, or null for both.
  bool? get series => switch (json[_kind]) {
    'series' => true,
    'movie' => false,
    _ => null,
  };

  /// The libraries it looks in, by id; none for all of them.
  List<String> get libraries => _strings(_libraries);
  List<String> get genres => _strings(_genres);
  List<String> get tags => _strings(_tags);
  List<String> get studios => _strings(_studios);
  List<String> get ages => _strings(_ages);

  /// None of these may be among a title's own.
  List<String> get notGenres => _strings(_notGenres);

  /// The years it asks for, each from and up to and including; open at an end
  /// that is null.
  List<(int?, int?)> get years => switch (json[_spans]) {
    final List<Object?> spans => [
      for (final span in spans)
        if (span case [final int? from, final int? to] when from != null || to != null) (from, to),
    ],
    _ => [if (_int(_from) != null || _int(_to) != null) (_int(_from), _int(_to))],
  };

  /// Of labels, by id, what was put in them by hand: in one of [labels], and
  /// in none of [notLabels].
  List<String> get labels => _strings(_labels);
  List<String> get notLabels => _strings(_notLabels);

  /// Added to the server in the last so many days.
  int? get days => _int(_days);
  LabelRuleStatus? get status => LabelRuleStatus.values.asNameMap()[json[_status]];

  /// Longer than so many minutes.
  int? get longer => _int(_longer);

  /// The least the audience gives it, out of ten.
  double? get score => _double(_score);

  /// The least Rotten Tomatoes gives it, in percent.
  double? get critics => _double(_critics);
  int? get minutes => _int(_minutes);
  LabelRuleWatched? get watched => LabelRuleWatched.values.asNameMap()[json[_watched]];
  bool get favourite => json[_favourite] == true;
  String get text => json[_text] is String ? json[_text]! as String : '';

  List<String> _strings(String key) => switch (json[key]) {
    final List<Object?> list => list.whereType<String>().toList(),
    _ => const [],
  };
  int? _int(String key) => json[key] is num ? (json[key]! as num).round() : null;
  double? _double(String key) => json[key] is num ? (json[key]! as num).toDouble() : null;

  /// 8 and 8.0 are one number, also where they are written out.
  static num? _whole(num? value) => value != null && value == value.roundToDouble() ? value.toInt() : value;

  LabelRule _with(Map<String, Object?> changes) => LabelRule({...json, ...changes});

  LabelRule withSeries(bool? series) => _with({_kind: series == null ? null : (series ? 'series' : 'movie')});
  LabelRule withLibraries(Iterable<String> ids) => _with({_libraries: ids.toList()});
  LabelRule withGenres(Iterable<String> genres) => _with({_genres: genres.toList()});
  LabelRule withTags(Iterable<String> tags) => _with({_tags: tags.toList()});
  LabelRule withStudios(Iterable<String> studios) => _with({_studios: studios.toList()});
  LabelRule withAges(Iterable<String> ages) => _with({_ages: ages.toList()});
  LabelRule withNotGenres(Iterable<String> genres) => _with({_notGenres: genres.toList()});
  LabelRule withLabels(Iterable<String> ids) => _with({_labels: ids.toList()});
  LabelRule withNotLabels(Iterable<String> ids) => _with({_notLabels: ids.toList()});
  LabelRule withDays(int? days) => _with({_days: days});
  LabelRule withStatus(LabelRuleStatus? status) => _with({_status: status?.name});
  LabelRule withLonger(int? minutes) => _with({_longer: minutes});

  /// One span is kept as it always was, several as a list.
  LabelRule withYears(Iterable<(int?, int?)> spans) {
    final all = spans.toSet().toList()..sort((a, b) => (a.$1 ?? 0).compareTo(b.$1 ?? 0));
    final one = all.length == 1 ? all.single : null;
    return _with({
      _from: one?.$1,
      _to: one?.$2,
      _spans: all.length > 1 ? [for (final (from, to) in all) [from, to]] : null,
    });
  }

  /// What of this the server cannot be asked, to be seen to here; null when it
  /// can be asked everything. [labelsAsked] when it was given the titles of
  /// [labels].
  LabelRule? unasked({bool labelsAsked = false}) {
    final rest = LabelRule({
      for (final key in [_minutes, _longer, _notGenres, _days, _notLabels, if (!labelsAsked) _labels]) key: json[key],
    });
    return rest.isEmpty ? null : rest;
  }
  LabelRule withScore(num? score) => _with({_score: _whole(score)});
  LabelRule withCritics(num? percent) => _with({_critics: _whole(percent)});
  LabelRule withMinutes(int? minutes) => _with({_minutes: minutes});
  LabelRule withWatched(LabelRuleWatched? watched) => _with({_watched: watched?.name});
  LabelRule withFavourite(bool favourite) => _with({_favourite: favourite});
  LabelRule withText(String text) => _with({_text: text.trim()});

  /// Says of each title whether it is in. To be used for many: what the rule
  /// asks is read once.
  bool Function(LabelFact title) get matcher => matcherWith();

  /// [matcher], with what was put in a label by hand from [inLabel] and the
  /// days counted back from [now].
  bool Function(LabelFact title) matcherWith({Set<String> Function(String label)? inLabel, DateTime? now}) {
    if (!understood) return (_) => false;
    Set<String> titlesOf(List<String> labels) => {
      if (inLabel != null)
        for (final label in labels) ...inLabel(label),
    };
    final asksLabels = labels.isNotEmpty, inside = titlesOf(labels), outside = titlesOf(notLabels);
    final status = this.status, longer = this.longer, years = this.years, days = this.days;
    final since = days == null ? null : (now ?? DateTime.now()).subtract(Duration(days: days));
    final cleaned = <String, String>{};
    String clean(String name) => cleaned[name] ??= cleanSearchText(name);
    final series = this.series, score = this.score, critics = this.critics;
    final minutes = this.minutes, watched = this.watched, favourite = this.favourite;
    final genres = this.genres.map(clean).toSet();
    final notGenres = this.notGenres.map(clean).toSet();
    final tags = this.tags.map(clean).toSet();
    final studios = this.studios.map((studio) => studio.toLowerCase()).toSet();
    final ages = this.ages.toSet();
    final text = clean(this.text);

    bool matches(LabelFact title) {
      if (series != null && title.series != series) return false;
      if (favourite && !title.favourite) return false;
      if (switch (watched) {
        LabelRuleWatched.unwatched => title.played,
        LabelRuleWatched.started => title.played || !title.started,
        LabelRuleWatched.watched => !title.played,
        null => false,
      }) {
        return false;
      }
      if (score != null && (title.score ?? -1) < score) return false;
      if (critics != null && (title.critics ?? -1) < critics) return false;
      if (asksLabels && !inside.contains(title.id)) return false;
      if (outside.contains(title.id)) return false;
      if (status != null && title.status != status) return false;
      if (since != null && !(title.added?.isAfter(since) ?? false)) return false;
      if (years.isNotEmpty) {
        final year = title.year;
        if (year == null || !years.any((span) => year >= (span.$1 ?? year) && year <= (span.$2 ?? year))) return false;
      }
      if (minutes != null || longer != null) {
        final length = title.runTime;
        if (length == null || length <= Duration.zero) return false;
        if (minutes != null && length > Duration(minutes: minutes, seconds: 59)) return false;
        if (longer != null && length <= Duration(minutes: longer, seconds: 59)) return false;
      }
      if (notGenres.isNotEmpty && title.genres.any((genre) => notGenres.contains(clean(genre)))) return false;
      if (ages.isNotEmpty && !ages.contains(title.age)) return false;
      if (genres.isNotEmpty && !title.genres.any((genre) => genres.contains(clean(genre)))) return false;
      if (studios.isNotEmpty && !title.studios.any((studio) => studios.contains(studio.toLowerCase()))) return false;
      if (tags.isNotEmpty && !title.tags.any((tag) => tags.contains(clean(tag)))) return false;
      if (text.isNotEmpty && !cleanSearchText(title.name).contains(text)) return false;
      return true;
    }

    return matches;
  }

  late final String _key = jsonEncode(json);

  @override
  bool operator ==(Object other) => other is LabelRule && other._key == _key;

  @override
  int get hashCode => _key.hashCode;
}

/// A title as far as a label goes by it. The card it is shown as is made only
/// once it is on screen: a rule can match thousands.
@immutable
class LabelFact {
  LabelFact({
    required this.id,
    required this.source,
    required this.model,
    required this.name,
    required this.sortName,
    this.series = false,
    this.status,
    this.year,
    this.runTime,
    this.score,
    this.critics,
    this.age,
    this.genres = const [],
    this.studios = const [],
    this.tags = const [],
    this.favourite = false,
    this.played = false,
    this.started = false,
    this.lastPlayed,
    this.added,
  });

  /// [id] in a number, that days are added to: see [labelDayPlace].
  late final int seed = labelSeed(id);

  factory LabelFact.of(ItemBaseModel item) {
    final overview = item.overview, user = item.userData;
    return LabelFact(
      id: item.id,
      source: item,
      model: () => item,
      name: item.name,
      sortName: (overview.sortName ?? item.name).toLowerCase(),
      series: item.type == FladderItemType.series,
      status: item is SeriesModel ? statusOf(item.status) : null,
      year: overview.productionYear ?? overview.yearAired,
      runTime: overview.runTime,
      score: overview.communityRating,
      critics: overview.criticRating,
      age: overview.parentalRating,
      genres: overview.genres,
      studios: [for (final studio in overview.studios) studio.name],
      tags: overview.tags,
      favourite: user.isFavourite,
      played: user.played,
      started: user.progress > 0 || user.playbackPositionTicks > 0,
      lastPlayed: user.lastPlayed,
      added: overview.dateAdded,
    );
  }

  /// The server's word for whether a show is still being made.
  static LabelRuleStatus? statusOf(String? status) => switch (status) {
    'Continuing' => LabelRuleStatus.continuing,
    'Ended' => LabelRuleStatus.ended,
    _ => null,
  };

  final String id;

  /// What it was read from: the same source is the same title, unchanged.
  final Object source;
  final ItemBaseModel Function() model;
  final String name;
  final String sortName;
  final bool series;
  final LabelRuleStatus? status;
  final int? year;
  final Duration? runTime;
  final double? score;
  final double? critics;
  final String? age;
  final List<String> genres;
  final List<String> studios;
  final List<String> tags;
  final bool favourite;
  final bool played;
  final bool started;
  final DateTime? lastPlayed;
  final DateTime? added;
}

/// [text] added to [from], in a number of 32 bits.
int labelSeed(String text, [int from = 0x811c9dc5]) {
  var hash = from;
  for (final unit in text.codeUnits) {
    // Times 0x01000193 in two parts: whole it is more than a number in a
    // browser holds.
    hash ^= unit;
    hash = (hash * 0x193 + (hash & 0xff) * 0x1000000) & 0xffffffff;
  }
  return hash;
}

/// Where the title of [seed] comes on the day of [now], the same on every
/// device.
int labelDayPlace(int seed, DateTime now) => labelSeed(labelDay(now), seed);

/// The day of [now], here.
String labelDay(DateTime now) {
  final local = now.toLocal();
  return '${local.year}-${local.month}-${local.day}';
}
