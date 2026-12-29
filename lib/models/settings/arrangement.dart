/// Something with a place in an order the user can change: a row on Home, an
/// entry of the bar.
typedef Placed = ({String key, bool shown});

/// Before the key of what was put away.
const _away = '-';

/// [usual] as [stored] has it: what was given a place in that order, and what
/// is new since behind the one it usually follows. What [stored] names and is
/// not there now - another account's library - is left out.
List<Placed> arrange(List<String> stored, List<Placed> usual) {
  if (stored.isEmpty) return usual;
  final there = {for (final place in usual) place.key: place};
  final placed = <Placed>[
    for (final entry in stored)
      if (there.remove(_keyOf(entry)) != null) (key: _keyOf(entry), shown: !entry.startsWith(_away)),
  ];
  for (final (index, place) in usual.indexed) {
    if (!there.containsKey(place.key)) continue;
    final before = index == 0 ? -1 : placed.indexWhere((other) => other.key == usual[index - 1].key);
    placed.insert(before + 1, place);
  }
  return placed;
}

String _keyOf(String entry) => entry.startsWith(_away) ? entry.substring(1) : entry;

/// Whether something kept before [key] is not among [there] yet: one of
/// [prefix]'s that is still to come, and will stand over it.
bool awaitsBefore(String key, List<String> stored, Set<String> there, String prefix) => stored
    .takeWhile((entry) => _keyOf(entry) != key)
    .any((entry) => entry.startsWith(prefix) && !there.contains(entry));

/// [places] to keep, with what [was] kept of things that are not there now
/// behind the one it stood behind: a library while offline, another account's.
List<String> storedArrangement(List<Placed> places, List<String> was) {
  final stored = [for (final place in places) place.shown ? place.key : '$_away${place.key}'];
  final keys = [for (final place in places) place.key];
  for (final (index, entry) in was.indexed) {
    final key = _keyOf(entry);
    if (keys.contains(key)) continue;
    final at = index == 0 ? 0 : keys.indexOf(_keyOf(was[index - 1])) + 1;
    keys.insert(at, key);
    stored.insert(at, entry);
  }
  return stored;
}

extension PlacedList on List<Placed> {
  bool shows(String key) => any((place) => place.key == key && place.shown);

  List<Placed> withShown(String key, bool shown) => [
    for (final place in this) place.key == key ? (key: key, shown: shown) : place,
  ];

  /// The same places with those of [keys] in that order, each where one of
  /// them stood: what is put away between them stays where it is.
  List<Placed> inOrder(List<String> keys) {
    final byKey = {for (final place in this) place.key: place};
    final next = keys.map((key) => byKey[key]).nonNulls.iterator;
    final moving = keys.toSet();
    return [
      for (final place in this)
        if (!moving.contains(place.key)) place else if (next.moveNext()) next.current,
    ];
  }

  /// [key] right before or after [other].
  List<Placed> beside(String key, String other, {required bool after}) {
    final moved = where((place) => place.key == key).firstOrNull;
    if (moved == null || key == other) return this;
    final rest = where((place) => place.key != key).toList();
    final at = rest.indexWhere((place) => place.key == other);
    return at < 0 ? this : (rest..insert(after ? at + 1 : at, moved));
  }
}

/// Whether [key] was put away in [stored].
bool isPutAway(List<String>? stored, String key) => stored?.contains('$_away$key') ?? false;

/// The keys of Home's rows.
abstract final class HomeRowKeys {
  static const carryOn = 'continue';
  static const liveTv = 'live';
  static const suggestions = 'suggestions';
  static const genres = 'genres';
  static const label = 'l:';
  static const library = 'v:';
}

/// The keys of the rows on a library's page. What Home has as well has the
/// same key there.
abstract final class LibraryRowKeys {
  static const carryOn = HomeRowKeys.carryOn;
  static const latest = 'latest';
  static const suggestions = HomeRowKeys.suggestions;
  static const played = 'played';
  static const favourites = 'favourites';
  static const similar = 'similar';
  static const rated = 'rated';
  static const genres = HomeRowKeys.genres;
  static const label = HomeRowKeys.label;
}

/// The keys of the bar's entries, beside the tabs' own names.
abstract final class BarKeys {
  static const label = HomeRowKeys.label;
  static const library = HomeRowKeys.library;

  /// Whether [key] goes under the tabs in a side bar.
  static bool underTabs(String key) => key.startsWith(label) || key.startsWith(library);
}

/// The kinds of device that have a bar of their own.
enum BarKind { phone, desktop, television }

/// As many entries as a phone's bar has room for.
const kPhoneBarEntries = 6;

/// [places] with no more shown than a phone's bar has room for: what was
/// never given a place there goes first, then the last.
List<Placed> fitPhoneBar(List<Placed> places, List<String> stored) {
  var over = places.where((place) => place.shown).length - kPhoneBarEntries;
  if (over <= 0) return places;
  final chosen = {for (final entry in stored) _keyOf(entry)};
  final out = <String>{};
  for (final chosenToo in const [false, true]) {
    for (final place in places.reversed) {
      if (over <= 0) break;
      if (!place.shown || out.contains(place.key) || (!chosenToo && chosen.contains(place.key))) continue;
      out.add(place.key);
      over--;
    }
  }
  return [for (final place in places) out.contains(place.key) ? (key: place.key, shown: false) : place];
}
