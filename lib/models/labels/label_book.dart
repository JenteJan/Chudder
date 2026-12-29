import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:collection/collection.dart';

import 'package:chudder/models/labels/label_rule.dart';
import 'package:chudder/models/labels/media_label.dart';

/// How long a deleted label can be put back.
const kLabelRestorePeriod = Duration(days: 30);

/// How long is remembered that something was removed, for a device that has
/// not been on since: without it, that device would put it back.
const kLabelMemory = Duration(days: 365);

/// The version of what [LabelBook.encode] writes. A record of a later one is
/// not touched: see [LabelBook.decode].
const kLabelBookVersion = 1;

const _versionKey = 'labels.v';
const _recordsKey = 'labels.list';
const _titlesKey = 'labels.titles';
const _marksPrefix = 'labels.in.';

/// Whether [key] of a stored document is one of a [LabelBook]'s.
bool isLabelBookKey(String key) =>
    key == _versionKey || key == _recordsKey || key == _titlesKey || key.startsWith(_marksPrefix);

/// Labels written by a later version of the app than this one.
class LaterLabelsException implements FormatException {
  const LaterLabelsException(this.version);

  final String version;

  @override
  String get message => 'labels of version $version';
  @override
  int? get offset => null;
  @override
  Object? get source => null;
  @override
  String toString() => message;
}

/// A value and when it was given, in milliseconds. The latest wins, on every
/// device alike, in whatever order they hear of it.
class LabelField {
  const LabelField(this.value, this.at);

  final Object? value;
  final int at;

  /// Whether this goes over [other]. Given in the same millisecond the value
  /// decides, so two devices never each keep their own.
  bool beats(LabelField? other) {
    if (other == null || at != other.at) return other == null || at > other.at;
    return jsonEncode(value).compareTo(jsonEncode(other.value)) > 0;
  }

  List<Object?> toJson() => [value, at];

  static LabelField? fromJson(Object? json) =>
      json is List && json.length >= 2 && json[1] is int ? LabelField(json[0], json[1] as int) : null;
}

/// Whether a title is in a label, since when.
class LabelMark {
  const LabelMark(this.at, this.state, [this.rest = const []]);

  /// Taken out by hand.
  static const removed = 0;
  static const inside = 1;

  /// Put in when it had been watched already: it stays in view until it is
  /// watched again.
  static const insideAgain = 2;

  /// Neither put in nor taken out any more: the label's filters decide.
  static const cleared = 3;

  /// Left in by the label's filters when those were turned off: gone again
  /// once they are back on and do not let it in.
  static const kept = 4;

  final int at;
  final int state;

  /// What a later version keeps with it, as it came.
  final List<Object?> rest;

  bool get isIn => state == inside || state == insideAgain || state == kept;

  bool beats(LabelMark? other) => other == null || at > other.at || (at == other.at && state > other.state);

  List<Object?> toJson() => [at, state, ...rest];

  static LabelMark? fromJson(Object? json) => json is List && json.length >= 2 && json[0] is int && json[1] is int
      ? LabelMark(json[0] as int, json[1] as int, json.length > 2 ? json.sublist(2) : const [])
      : null;
}

/// What a labelled title is, apart from its id on the server: a film whose
/// file was replaced comes back under another id, and is known again by this.
class LabelTitle {
  const LabelTitle(this.json);

  factory LabelTitle.of({required String name, int? year, bool series = false, Map<String, dynamic>? providerIds}) {
    String? provider(String wanted) {
      for (final entry in (providerIds ?? const <String, dynamic>{}).entries) {
        if (entry.key.toLowerCase() == wanted && '${entry.value}'.isNotEmpty) return '${entry.value}';
      }
      return null;
    }

    return LabelTitle({
      'n': name,
      'y': ?year,
      if (series) 's': 1,
      't': ?provider('tmdb'),
      'i': ?provider('imdb'),
      'd': ?provider('tvdb'),
    });
  }

  final Map<String, Object?> json;

  String get name => json['n'] is String ? json['n']! as String : '';
  int? get year => json['y'] is int ? json['y']! as int : null;
  bool get series => json['s'] == 1;

  /// Whether the catalogues know it: without that nothing says another title
  /// is the same one.
  bool get known => json['t'] != null || json['i'] != null || json['d'] != null;

  bool same(LabelTitle other) =>
      series == other.series &&
      ['t', 'i', 'd'].any((source) => json[source] != null && json[source] == other.json[source]);
}

/// Every label of one account, and what is in each.
///
/// Never changed in place: a change is a new book that shares everything that
/// stayed the same, so whoever watches one label hears nothing of the others.
///
/// Two books of one account - this device's, the server's - are put together
/// with [merge], in any order and any number of times with the same outcome.
class LabelBook {
  const LabelBook({this.records = const {}, this.marks = const {}, this.titles = const {}});

  static const empty = LabelBook();

  /// Each label's fields by label id.
  final Map<String, Map<String, LabelField>> records;

  /// By label id, then by title.
  final Map<String, Map<String, LabelMark>> marks;

  final Map<String, LabelTitle> titles;

  // ---- Reading ----

  static final _views = Expando<List<MediaLabel>>();
  static final _orders = Expando<List<MapEntry<String, LabelMark>>>();
  static final _ordersFilled = Expando<List<MapEntry<String, LabelMark>>>();
  static final _indexes = Expando<(Object, Map<String, Set<String>>)>();

  /// Whether [label] fills itself. What its filters left in it when they were
  /// turned off does not count then, also when two devices, one of which
  /// turned them off and the other of which changed them, came together.
  bool _fills(String label) => records[label]?[LabelFields.rule]?.value != null;
  static bool _in(LabelMark mark, {required bool fills}) => mark.isIn && !(fills && mark.state == LabelMark.kept);

  /// The labels there are, Watch later first and then as they were made.
  List<MediaLabel> get labels => _views[records] ??= [
    MediaLabel.of(kWatchLaterId, records[kWatchLaterId] ?? const {}),
    ...[
      for (final MapEntry(key: id, value: fields) in records.entries)
        if (id != kWatchLaterId && fields[LabelFields.deleted]?.value == null) MediaLabel.of(id, fields),
    ].sorted((a, b) {
      final made = a.created.compareTo(b.created);
      return made != 0 ? made : a.id.compareTo(b.id);
    }),
  ];

  MediaLabel? label(String id) => labels.firstWhereOrNull((label) => label.id == id);

  /// The labels that can still be put back, the last one deleted first.
  List<MediaLabel> deletedLabels(DateTime now) {
    final since = now.subtract(kLabelRestorePeriod).millisecondsSinceEpoch;
    int at(MapEntry<String, Map<String, LabelField>> record) => _int(record.value[LabelFields.deleted]?.value) ?? 0;
    return records.entries
        .where((record) => at(record) > since && record.value[LabelFields.mergedInto]?.value == null)
        .sorted((a, b) => at(b).compareTo(at(a)))
        .map((record) => MediaLabel.of(record.key, record.value))
        .toList();
  }

  /// How many days a deleted label can still be put back.
  int daysLeft(String label, DateTime now) {
    final at = _int(records[label]?[LabelFields.deleted]?.value) ?? 0;
    final until = DateTime.fromMillisecondsSinceEpoch(at).add(kLabelRestorePeriod);
    return (until.difference(now).inMinutes / Duration.minutesPerDay).ceil().clamp(1, kLabelRestorePeriod.inDays);
  }

  /// The label called [name], but for [except]: "kerst" and "Kérst" are one.
  /// [watchLater] is what that one is called in the app's language.
  MediaLabel? named(String name, {required String watchLater, String? except}) {
    final wanted = foldLabelName(name);
    if (wanted.isEmpty) return null;
    return labels.firstWhereOrNull((label) => label.id != except && foldLabelName(label.name ?? watchLater) == wanted);
  }

  /// A name no label has yet for another one like [title]: [copyOf] of it, with
  /// a number once there is one. The title gives way to those, never they to
  /// the longest a name can be.
  String copyName(String title, String Function(String title) copyOf, {required String watchLater}) {
    for (var at = 1; ; at++) {
      final number = at == 1 ? '' : ' $at';
      final room = kLabelNameLength - copyOf('').characters.length - number.length;
      final name = '${copyOf(title.characters.take(math.max(room, 1)).string.trimRight())}$number';
      if (named(name, watchLater: watchLater) == null) return name;
    }
  }

  /// What is in [label], the last one put in first.
  List<MapEntry<String, LabelMark>> contents(String label) {
    final entries = marks[label];
    if (entries == null) return const [];
    final fills = _fills(label);
    return (fills ? _ordersFilled : _orders)[entries] ??=
        entries.entries.where((entry) => _in(entry.value, fills: fills)).toList()
      ..sort((a, b) {
        final newest = b.value.at.compareTo(a.value.at);
        return newest != 0 ? newest : a.key.compareTo(b.key);
      });
  }

  /// The titles put in [label] by hand, also when that has become part of
  /// another one since.
  Set<String> titlesIn(String label) => {for (final entry in contents(_target(label))) entry.key};

  /// What was taken out of [label] by hand, though its filters let it in; the
  /// last one first.
  List<String> takenOut(String label) =>
      ((marks[label] ?? const {}).entries.where((entry) => entry.value.state == LabelMark.removed).toList()
            ..sort((a, b) => b.value.at.compareTo(a.value.at)))
          .map((entry) => entry.key)
          .toList();

  /// What was done by hand with [item] in [label], if anything.
  LabelMark? mark(String label, String item) => switch (marks[label]?[item]) {
    final mark? when mark.state != LabelMark.cleared && (mark.state != LabelMark.kept || !_fills(label)) => mark,
    _ => null,
  };

  bool contains(String label, String item) => mark(label, item)?.isIn ?? false;

  /// The labels [item] has, looked up in one table for all titles together.
  Set<String> labelsOf(String item) {
    var index = _indexes[marks];
    if (index == null || !identical(index.$1, records)) index = _indexes[marks] = (records, _index());
    return index.$2[item] ?? const {};
  }

  Map<String, Set<String>> _index() {
    final index = <String, Set<String>>{};
    marks.forEach((label, entries) {
      final fills = _fills(label);
      entries.forEach((item, mark) {
        if (_in(mark, fills: fills)) (index[item] ??= {}).add(label);
      });
    });
    return index;
  }

  // ---- Changing ----

  /// Gives [id] these [fields] at [now]: over whatever this book has, also
  /// when that came from a device whose clock is ahead.
  LabelBook withFields(String id, Map<String, Object?> fields, DateTime now) {
    final known = records[id] ?? const {};
    return _with(
      records: {
        ...records,
        id: {
          ...known,
          for (final MapEntry(:key, :value) in fields.entries) key: LabelField(value, _after(now, known[key]?.at)),
        },
      },
    );
  }

  /// Gives each title in [states] its state in [label], the first of them on
  /// top.
  LabelBook withMarks(String label, Map<String, int> states, DateTime now) {
    final known = marks[label] ?? const {};
    var behind = 0;
    return _with(
      marks: {
        ...marks,
        label: {
          ...known,
          for (final MapEntry(key: item, value: state) in states.entries)
            item: LabelMark(
              _after(now.subtract(Duration(milliseconds: behind++)), known[item]?.at),
              state,
              known[item]?.rest ?? const [],
            ),
        },
      },
    );
  }

  /// [label] fills itself by [rule] from now on. What its filters had left in
  /// it when they were turned off is theirs to decide again.
  LabelBook filling(String label, LabelRule rule, DateTime now) =>
      withFields(label, {LabelFields.rule: rule.json, LabelFields.keptRule: null}, now).withMarks(label, {
        for (final MapEntry(key: item, value: mark) in (marks[label] ?? const {}).entries)
          if (mark.state == LabelMark.kept) item: LabelMark.cleared,
      }, now);

  /// [label] no longer fills itself by [rule], which is remembered. [titles],
  /// all it let in and the first of them on top, stay in it.
  LabelBook filled(String label, LabelRule rule, Iterable<String> titles, DateTime now) {
    final states = {
      for (final title in titles)
        if (switch (marks[label]?[title]?.state) {
          null || LabelMark.cleared || LabelMark.kept => true,
          _ => false,
        })
          title: LabelMark.kept,
    };
    // Left from an earlier time, and not let in any more.
    (marks[label] ?? const <String, LabelMark>{}).forEach((title, mark) {
      if (mark.state == LabelMark.kept) states.putIfAbsent(title, () => LabelMark.cleared);
    });
    return withFields(label, {
      LabelFields.rule: null,
      LabelFields.keptRule: rule.json,
    }, now).withMarks(label, states, now);
  }

  /// What [more] says of titles, where that is more than was known.
  LabelBook withTitles(Map<String, LabelTitle> more) {
    final fuller = {
      for (final entry in more.entries)
        if (_fuller(entry.value, titles[entry.key])) entry.key: entry.value,
    };
    return fuller.isEmpty ? this : _with(titles: {...titles, ...fuller});
  }

  /// [from] is on the server as [to] now: every label it is in has the new one
  /// at the old one's place.
  LabelBook replacing(String from, String to, DateTime now) {
    final changed = <String, Map<String, LabelMark>>{};
    for (final MapEntry(key: label, value: entries) in marks.entries) {
      final mark = entries[from];
      if (mark == null || !mark.isIn) continue;
      changed[label] = {
        ...entries,
        if (mark.beats(entries[to])) to: mark,
        from: LabelMark(_after(now, mark.at), LabelMark.removed, mark.rest),
      };
    }
    if (changed.isEmpty) return this;
    final title = titles[from];
    return _with(marks: {...marks, ...changed}, titles: title == null ? null : {...titles, to: title});
  }

  LabelBook _with({
    Map<String, Map<String, LabelField>>? records,
    Map<String, Map<String, LabelMark>>? marks,
    Map<String, LabelTitle>? titles,
  }) => LabelBook(records: records ?? this.records, marks: marks ?? this.marks, titles: titles ?? this.titles);

  static int _after(DateTime now, int? before) =>
      before == null ? now.millisecondsSinceEpoch : math.max(now.millisecondsSinceEpoch, before + 1);

  static bool _fuller(LabelTitle a, LabelTitle? b) => b == null || a.json.length > b.json.length;

  // ---- Putting together ----

  /// This book and [other] together. What did not change is this book's own,
  /// so nobody watching it is told of anything.
  LabelBook merge(LabelBook other) {
    if (identical(this, other)) return this;
    final records = _mergeMaps(this.records, other.records, (a, b) => b.beats(a));
    final marks = _mergeMaps(this.marks, other.marks, (a, b) => b.beats(a));
    final titles = {
      for (final entry in other.titles.entries)
        if (_fuller(entry.value, this.titles[entry.key])) entry.key: entry.value,
    };
    if (identical(records, this.records) && identical(marks, this.marks) && titles.isEmpty) return this;
    return LabelBook(
      records: records,
      marks: marks,
      titles: titles.isEmpty ? this.titles : {...this.titles, ...titles},
    );
  }

  static Map<String, Map<String, V>> _mergeMaps<V>(
    Map<String, Map<String, V>> mine,
    Map<String, Map<String, V>> theirs,
    bool Function(V? mine, V theirs) wins,
  ) {
    Map<String, Map<String, V>>? merged;
    theirs.forEach((id, entries) {
      final known = mine[id] ?? const {};
      Map<String, V>? changed;
      entries.forEach((key, value) {
        if (wins(known[key], value)) (changed ??= {...known})[key] = value;
      });
      if (changed != null) (merged ??= {...mine})[id] = changed!;
    });
    return merged ?? mine;
  }

  /// Whether this book knows something [other] does not.
  bool aheadOf(LabelBook other) => !identical(other.merge(this), other);

  /// Two labels of one name - made on two devices that did not know of each
  /// other - as one: the older of them, with what was in both. Every device
  /// comes to the same one by itself.
  LabelBook withoutDoubles(DateTime now) {
    var book = _uncycled(now);
    final first = <String, String>{};
    for (final label in book.labels) {
      if (label.name == null) continue;
      final keep = first.putIfAbsent(foldLabelName(label.name!), () => label.id);
      if (keep == label.id) continue;
      book = book._joined(label.id, keep, now);
    }
    return book._forwarded();
  }

  /// Makes [from] a part of [into].
  LabelBook merging(String from, String into, DateTime now) => _joined(from, into, now)._forwarded();

  /// [from] deleted in favour of [into], which fills itself by its filters
  /// from now on when it had none of its own.
  LabelBook _joined(String from, String into, DateTime now) {
    final rule = records[from]?[LabelFields.rule]?.value;
    final book = withFields(from, {LabelFields.deleted: now.millisecondsSinceEpoch, LabelFields.mergedInto: into}, now);
    if (rule == null || into == kWatchLaterId || records[into]?[LabelFields.rule]?.value != null) return book;
    return book.withFields(into, {LabelFields.rule: rule}, now);
  }

  /// What was put in a label that has become part of another goes to that
  /// one, also from a device that had not heard of it yet.
  ///
  /// What was in either is in both together: a removal from one of them counts
  /// only when it was made since - or when the filters that would put it back
  /// came along. Removals go first and the labels by their ids, so every device
  /// comes to the same.
  LabelBook _forwarded() {
    final parts = [
      for (final id in records.keys.sorted((a, b) => a.compareTo(b)))
        if (marks[id] case final entries? when _target(id) != id)
          (
            into: _target(id),
            entries: entries,
            since: records[id]![LabelFields.mergedInto]!.at,
            filters: _sameRule(id, _target(id)),
          ),
    ];
    if (parts.isEmpty) return this;
    final changed = <String, Map<String, LabelMark>>{};
    void put(String label, String item, LabelMark mark) {
      final there = changed[label]?[item] ?? marks[label]?[item];
      if (mark.beats(there)) (changed[label] ??= {...?marks[label]})[item] = mark;
    }

    for (final part in parts) {
      part.entries.forEach((item, mark) {
        if (mark.state != LabelMark.removed) return;
        final unknown = part.filters && marks[part.into]?[item] == null;
        if (mark.at > part.since || unknown) put(part.into, item, mark);
      });
    }
    for (final part in parts) {
      part.entries.forEach((item, mark) {
        if (!mark.isIn) return;
        final there = changed[part.into]?[item] ?? marks[part.into]?[item];
        final back = there != null && !there.isIn && there.at <= part.since;
        put(part.into, item, back ? LabelMark(math.max(part.since, there.at + 1), mark.state, mark.rest) : mark);
      });
    }
    return changed.isEmpty ? this : _with(marks: {...marks, ...changed});
  }

  bool _sameRule(String a, String b) {
    final rule = LabelRule.read(records[a]?[LabelFields.rule]?.value);
    return rule != null && rule == LabelRule.read(records[b]?[LabelFields.rule]?.value);
  }

  /// Two labels each put into the other, on two devices that did not know:
  /// the older one is there again, and has it all.
  LabelBook _uncycled(DateTime now) {
    var book = this;
    for (final id in records.keys) {
      final ring = <String>{};
      String? at = id;
      while (at != null && ring.add(at)) {
        final fields = book.records[at];
        final next = fields?[LabelFields.mergedInto]?.value;
        at = fields?[LabelFields.deleted]?.value != null && next is String ? next : null;
      }
      if (at != id) continue;
      final keep = ring.map((id) => MediaLabel.of(id, records[id]!)).sorted((a, b) {
        final made = a.created.compareTo(b.created);
        return made != 0 ? made : a.id.compareTo(b.id);
      }).first;
      book = book.withFields(keep.id, {LabelFields.deleted: null, LabelFields.mergedInto: null}, now);
    }
    return book;
  }

  String _target(String id) {
    final seen = {id};
    var at = id;
    while (true) {
      final fields = records[at];
      final next = fields?[LabelFields.mergedInto]?.value;
      if (fields?[LabelFields.deleted]?.value == null || next is! String || !seen.add(next)) return at;
      at = next;
    }
  }

  /// Without what nobody needs to know any more: labels past putting back, and
  /// removals so old that every device has heard of them.
  LabelBook pruned(DateTime now) {
    final restore = now.subtract(kLabelRestorePeriod).millisecondsSinceEpoch;
    final memory = now.subtract(kLabelMemory).millisecondsSinceEpoch;
    final records = Map.of(this.records);
    final marks = Map.of(this.marks);
    var changed = false;
    this.records.forEach((id, fields) {
      final deleted = _int(fields[LabelFields.deleted]?.value);
      if (deleted == null || deleted > restore) return;
      if (marks.remove(id) != null) changed = true;
      if (deleted < memory) {
        records.remove(id);
        changed = true;
      }
    });
    this.marks.forEach((id, entries) {
      // What was taken out of a label with filters stays out: they would put
      // it back.
      if (!marks.containsKey(id)) return;
      final filled = this.records[id]?[LabelFields.rule]?.value != null;
      bool old(LabelMark mark) =>
          mark.at < memory && (mark.state == LabelMark.cleared || (!filled && mark.state == LabelMark.removed));
      if (!entries.values.any(old)) return;
      changed = true;
      marks[id] = {
        for (final entry in entries.entries)
          if (!old(entry.value)) entry.key: entry.value,
      };
    });
    final used = {for (final entries in marks.values) ...entries.keys};
    final titles = {
      for (final entry in this.titles.entries)
        if (used.contains(entry.key)) entry.key: entry.value,
    };
    if (!changed && titles.length == this.titles.length) return this;
    return LabelBook(records: records, marks: marks, titles: titles);
  }

  // ---- Keeping ----

  static final _texts = Expando<String>();

  /// The book as text by key, the form it has on the server and on the
  /// device. A part that did not change is not written out again.
  Map<String, String> encode() => {
    _versionKey: '$kLabelBookVersion',
    _recordsKey: _texts[records] ??= jsonEncode({
      for (final record in records.entries)
        record.key: {for (final field in record.value.entries) field.key: field.value.toJson()},
    }),
    for (final MapEntry(key: id, value: entries) in marks.entries)
      '$_marksPrefix$id': _texts[entries] ??= jsonEncode({
        for (final mark in entries.entries) mark.key: mark.value.toJson(),
      }),
    _titlesKey: _texts[titles] ??= jsonEncode({for (final title in titles.entries) title.key: title.value.json}),
  };

  /// [encode], a little at a time: thousands of titles take longer to write
  /// out than a frame lasts, and nobody waits for it.
  Future<Map<String, String>> encodeSlowly() async {
    for (final entries in marks.values) {
      if (_texts[entries] == null) _texts[entries] = await _inParts(entries, (mark) => mark.toJson());
    }
    _texts[titles] ??= await _inParts(titles, (title) => title.json);
    return encode();
  }

  static Future<String> _inParts<V>(Map<String, V> map, Object? Function(V value) json) async {
    final text = StringBuffer('{');
    var written = 0;
    for (final MapEntry(:key, :value) in map.entries) {
      if (written > 0) text.write(',');
      text
        ..write(jsonEncode(key))
        ..write(':')
        ..write(jsonEncode(json(value)));
      if (++written % 400 == 0) await Future<void>.delayed(Duration.zero);
    }
    return (text..write('}')).toString();
  }

  /// The book [stored] holds; [empty] when it holds none.
  ///
  /// Throws a [FormatException] when there is one that cannot be read whole -
  /// damaged, or of a later version - so that nobody writes over it.
  static LabelBook decode(Map<String, Object?> stored) {
    final version = stored[_versionKey];
    if (version == null && !stored.keys.any(isLabelBookKey)) return empty;
    if (int.tryParse('$version') != kLabelBookVersion) throw LaterLabelsException('$version');

    Map<String, dynamic> part(String key) {
      final text = stored[key];
      if (text == null) return const {};
      final value = jsonDecode('$text');
      if (value is! Map<String, dynamic>) throw FormatException('$key is no map');
      return value;
    }

    Map<String, V> read<V>(Object? from, V? Function(Object? json) one) => {
      if (from is Map<String, dynamic>)
        for (final entry in from.entries) entry.key: ?one(entry.value),
    };

    return LabelBook(
      records: {for (final record in part(_recordsKey).entries) record.key: read(record.value, LabelField.fromJson)},
      marks: {
        for (final key in stored.keys)
          if (key.startsWith(_marksPrefix)) key.substring(_marksPrefix.length): read(part(key), LabelMark.fromJson),
      },
      titles: read(part(_titlesKey), (json) => json is Map<String, dynamic> ? LabelTitle(json) : null),
    );
  }

  static int? _int(Object? value) => value is int ? value : null;
}
