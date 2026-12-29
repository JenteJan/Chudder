import 'package:flutter/widgets.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/labels/label_book.dart';
import 'package:chudder/models/labels/label_rule.dart';

/// The one label everybody has. It cannot be deleted, and is called what the
/// app's language calls it until it is given a name.
const kWatchLaterId = 'later';

/// The longest name a label has.
const kLabelNameLength = 40;

/// What a label's fields are called where they are kept.
abstract final class LabelFields {
  static const name = 'n';
  static const icon = 'i';
  static const onHome = 'h';
  static const watched = 'w';
  static const sort = 's';
  static const homeSort = 'o';
  static const created = 'c';
  static const deleted = 'x';
  static const mergedInto = 'm';
  static const rule = 'f';

  /// The filters it filled itself by until those were turned off.
  static const keptRule = 'p';
}

/// What a label does with something once it has been watched.
enum LabelWatched {
  keep,
  hide;

  static LabelWatched? of(Object? value) => values.asNameMap()[value];
}

/// The order of a label's page, or of its row on Home.
enum LabelSort {
  /// The last one put in it first.
  added,
  name,
  newest,
  shortest,
  rating,

  /// At random, and another order every day.
  daily;

  static LabelSort? of(Object? value) => values.asNameMap()[value];
}

/// The icons a label is given, by the name they are kept under.
const kLabelIcons = <String, (IconData line, IconData bold)>{
  'tag': (IconsaxPlusLinear.tag, IconsaxPlusBold.tag),
  // The other way about in the bold set, where the first is the watch.
  'clock': (IconsaxPlusLinear.clock_1, IconsaxPlusBold.clock),
  'coffee': (IconsaxPlusLinear.coffee, IconsaxPlusBold.coffee),
  'people': (IconsaxPlusLinear.people, IconsaxPlusBold.people),
  'lovely': (IconsaxPlusLinear.lovely, IconsaxPlusBold.lovely),
  'star_1': (IconsaxPlusLinear.star_1, IconsaxPlusBold.star_1),
  'tree': (IconsaxPlusLinear.tree, IconsaxPlusBold.tree),
  'ghost': (IconsaxPlusLinear.ghost, IconsaxPlusBold.ghost),
  'moon': (IconsaxPlusLinear.moon, IconsaxPlusBold.moon),
  'sun_1': (IconsaxPlusLinear.sun_1, IconsaxPlusBold.sun_1),
  'airplane': (IconsaxPlusLinear.airplane, IconsaxPlusBold.airplane),
  'cup': (IconsaxPlusLinear.cup, IconsaxPlusBold.cup),
  'crown_1': (IconsaxPlusLinear.crown_1, IconsaxPlusBold.crown_1),
  'music': (IconsaxPlusLinear.music, IconsaxPlusBold.music),
  'game': (IconsaxPlusLinear.game, IconsaxPlusBold.game),
  'video_vertical': (IconsaxPlusLinear.video_vertical, IconsaxPlusBold.video_vertical),
  'flash_1': (IconsaxPlusLinear.flash_1, IconsaxPlusBold.flash_1),
  'global': (IconsaxPlusLinear.global, IconsaxPlusBold.global),
};

/// One label, as the app shows it.
@immutable
class MediaLabel {
  const MediaLabel({
    required this.id,
    this.name,
    this.icon = 'tag',
    this.onHome = true,
    this.watched = LabelWatched.keep,
    this.sort = LabelSort.added,
    this.rowSort,
    this.created = 0,
    this.rule,
    this.keptRule,
  });

  /// [fields] as a label; what is missing or unknown to this version is what
  /// a new label has.
  factory MediaLabel.of(String id, Map<String, LabelField> fields) {
    final name = fields[LabelFields.name]?.value;
    final icon = fields[LabelFields.icon]?.value;
    final created = fields[LabelFields.created]?.value;
    final later = id == kWatchLaterId;
    return MediaLabel(
      id: id,
      name: name is String && name.isNotEmpty ? name : (later ? null : id),
      icon: icon is String && kLabelIcons.containsKey(icon) ? icon : (later ? 'clock' : 'tag'),
      onHome: fields[LabelFields.onHome]?.value != false,
      watched: LabelWatched.of(fields[LabelFields.watched]?.value) ?? (later ? LabelWatched.hide : LabelWatched.keep),
      sort: LabelSort.of(fields[LabelFields.sort]?.value) ?? LabelSort.added,
      rowSort: LabelSort.of(fields[LabelFields.homeSort]?.value),
      created: created is int ? created : 0,
      rule: later ? null : LabelRule.read(fields[LabelFields.rule]?.value),
      keptRule: later ? null : LabelRule.read(fields[LabelFields.keptRule]?.value),
    );
  }

  final String id;

  /// Null for Watch later while it has no name of its own.
  final String? name;
  final String icon;
  final bool onHome;
  final LabelWatched watched;
  final LabelSort sort;

  /// The order chosen for the row on Home, if one was.
  final LabelSort? rowSort;
  final int created;

  /// The filters it fills itself by; null when everything in it was put there
  /// by hand.
  final LabelRule? rule;

  /// The filters to fill itself by once more, when those were turned off.
  final LabelRule? keptRule;

  /// The order of the row on Home. Of everything the filters let in a row
  /// shows only a few: others every day, unless another order was chosen. One
  /// filled by hand goes by its page.
  LabelSort get homeSort => rule == null ? sort : rowSort ?? LabelSort.daily;

  bool get isWatchLater => id == kWatchLaterId;

  IconData get lineIcon => (kLabelIcons[icon] ?? kLabelIcons['tag']!).$1;
  IconData get boldIcon => (kLabelIcons[icon] ?? kLabelIcons['tag']!).$2;

  @override
  bool operator ==(Object other) =>
      other is MediaLabel &&
      other.id == id &&
      other.name == name &&
      other.icon == icon &&
      other.onHome == onHome &&
      other.watched == watched &&
      other.sort == sort &&
      other.rowSort == rowSort &&
      other.created == created &&
      other.keptRule == keptRule &&
      other.rule == rule;

  @override
  int get hashCode => Object.hash(id, name, icon, onHome, watched, sort, rowSort, created, rule, keptRule);
}

/// A label's name with the spaces round it gone and those in it single, no
/// longer than [kLabelNameLength].
String cleanLabelName(String name) {
  final clean = name.trim().replaceAll(RegExp(r'\s+'), ' ').characters;
  return clean.take(kLabelNameLength).string.trimRight();
}

/// [name] as it is compared: capitals and accents make no difference.
String foldLabelName(String name) {
  final folded = StringBuffer();
  for (final char in cleanLabelName(name).toLowerCase().split('')) {
    final code = char.codeUnitAt(0);
    // Accents written as letters of their own, after the letter they are on.
    if (code >= 0x300 && code <= 0x36f) continue;
    folded.write(_plain[char] ?? char);
  }
  return folded.toString();
}

final _plain = {
  for (final MapEntry(:key, :value) in const {
    'a': 'àáâãäåāăą',
    'c': 'çćĉċč',
    'd': 'ďđ',
    'e': 'èéêëēĕėęě',
    'g': 'ĝğġģ',
    'h': 'ĥħ',
    'i': 'ìíîïĩīĭįı',
    'j': 'ĵ',
    'k': 'ķ',
    'l': 'ĺļľŀł',
    'n': 'ñńņňŉ',
    'o': 'òóôõöøōŏő',
    'r': 'ŕŗř',
    's': 'śŝşšș',
    't': 'ţťŧț',
    'u': 'ùúûüũūŭůűų',
    'w': 'ŵ',
    'y': 'ýÿŷ',
    'z': 'źżž',
    'ae': 'æ',
    'oe': 'œ',
    'ss': 'ß',
  }.entries)
    for (final char in value.split('')) char: key,
};
