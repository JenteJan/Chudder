import 'package:chudder/jellyfin/item_summary.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/person_model.dart';

/// Jellyfin's `/Items` search is a filter, not a ranking: it hands back
/// everything whose name merely contains the term, ordered by sort name. For a
/// one-letter query that is alphabetical noise - the first five titles in the
/// alphabet that happen to hold an "a", not the five things you meant.
///
/// So we rank what comes back the way a person reads a result list. What you
/// came for comes first: the things you watch, then the people and companies
/// behind them, then the incidentals you stumble into - an episode, a track.
/// Inside each of those, the exact title first, then titles that start with
/// what was typed, then titles with a word starting with it, then the rest.
///
/// A result that matches on something the name does not show - an original
/// title, an overview - sits below every visible match whatever kind it is,
/// because from the list it looks like it does not match at all.
extension SearchRelevance on List<ItemBaseModel> {
  /// Best matches first. Stable, so items the server already ordered keep
  /// their relative places inside a tier.
  List<ItemBaseModel> rankedFor(String query) => rankBySearch(this, query, SearchCandidate.of);
}

/// What the ranking reads of a result: an item's name, kind and standing,
/// whether it is a whole model or only its summary.
class SearchCandidate {
  const SearchCandidate({
    required this.name,
    required this.type,
    this.studio = false,
    this.appearances = 0,
    this.favourite = false,
    this.inProgress = false,
    this.lastPlayed,
    this.playCount = 0,
    this.rating,
  });

  factory SearchCandidate.of(ItemBaseModel item) => SearchCandidate(
    name: item.name,
    type: item.type,
    studio: item.isStudio,
    appearances: _appearances(item),
    favourite: item.userData.isFavourite,
    inProgress: item.userData.progress > 0 && !item.userData.played,
    lastPlayed: item.userData.lastPlayed,
    playCount: item.userData.playCount,
    rating: item.overview.communityRating,
  );

  /// The same as [SearchCandidate.of] says of the model [summary]'s item
  /// becomes, but for a person's appearances, which only the whole person
  /// carries.
  factory SearchCandidate.ofSummary(ItemSummary summary) => SearchCandidate(
    name: summary.name,
    type: summary.fladderType,
    studio: summary.type == BaseItemKind.studio,
    favourite: summary.favourite,
  );

  final String name;
  final FladderItemType type;

  /// A studio reports itself as a base type; see [_typeTier].
  final bool studio;

  /// How much of the library a person is in (see [_appearances]).
  final int appearances;
  final bool favourite;

  /// Started and not finished.
  final bool inProgress;
  final DateTime? lastPlayed;
  final int playCount;

  /// The community's rating, out of ten.
  final double? rating;
}

/// [items], best matches for [query] first, read through [candidate].
///
/// Each item is read once - its name lowered and tiered, its kind tiered -
/// and the sort compares those, not the items: a comparison used to lower
/// and split both names every time, for each of the thousand-odd it takes to
/// sort a pool of a few hundred. Ties keep the order they came in.
List<T> rankBySearch<T>(List<T> items, String query, SearchCandidate Function(T item) candidate) {
  final trimmed = query.trim().toLowerCase();
  if (trimmed.isEmpty || items.length < 2) return items;
  final keyed = [for (var i = 0; i < items.length; i++) _Ranked(items[i], candidate(items[i]), trimmed, i)];
  keyed.sort(_compare);
  return [for (final entry in keyed) entry.item];
}

class _Ranked<T> {
  _Ranked(this.item, SearchCandidate candidate, String query, this.index)
    : lowerName = candidate.name.toLowerCase(),
      nameLength = candidate.name.length,
      nameTier = _nameTier(candidate.name, query),
      typeTier = _typeTier(candidate),
      appearances = candidate.appearances,
      favourite = candidate.favourite;

  final T item;
  final int index;
  final String lowerName;
  final int nameLength;
  final int nameTier;
  final int typeTier;
  final int appearances;
  final bool favourite;
}

int _compare(_Ranked a, _Ranked b) {
  // Nothing visibly matching outranks something that does.
  final visible = (a.nameTier == _invisibleMatch ? 1 : 0).compareTo(b.nameTier == _invisibleMatch ? 1 : 0);
  if (visible != 0) return visible;

  final typeTier = a.typeTier.compareTo(b.typeTier);
  if (typeTier != 0) return typeTier;

  final nameTier = a.nameTier.compareTo(b.nameTier);
  if (nameTier != 0) return nameTier;

  // Four films in the library make a likelier Jack than a single episode
  // credit does. Zero for everything that is not a person, so it decides
  // nothing anywhere else.
  final byAppearances = b.appearances.compareTo(a.appearances);
  if (byAppearances != 0) return byAppearances;

  if (a.favourite != b.favourite) return a.favourite ? -1 : 1;

  // A shorter title holding the query is the closer match: "Alien" before
  // "Aliens vs Predator" for "alien".
  final byLength = a.nameLength.compareTo(b.nameLength);
  if (byLength != 0) return byLength;

  final byName = a.lowerName.compareTo(b.lowerName);
  if (byName != 0) return byName;
  return a.index.compareTo(b.index);
}

/// [items], the likeliest for what is being typed first: the keyboard's
/// suggestions, a handful of names to pick from before the query is whole.
///
/// The name decides first - exact, then starting with [query], then a word
/// in it starting with it, then holding it anywhere - so a person or a studio
/// whose name starts with what is typed comes before titles that only hold
/// it. Inside one of those, titles before people and studios, then what the
/// user already reaches for: a favourite, something in progress, played
/// recently or often, then the community's rating. All of it read off the
/// items as they are, with no request of its own.
List<T> rankByLikelihood<T>(List<T> items, String query, SearchCandidate Function(T item) candidate) {
  final trimmed = query.trim().toLowerCase();
  if (trimmed.isEmpty || items.length < 2) return items;
  final keyed = <(_Ranked<T>, SearchCandidate)>[];
  for (var i = 0; i < items.length; i++) {
    final of = candidate(items[i]);
    keyed.add((_Ranked(items[i], of, trimmed, i), of));
  }
  keyed.sort((a, b) => _compareLikely(a.$1, a.$2, b.$1, b.$2));
  return [for (final entry in keyed) entry.$1.item];
}

int _compareLikely(_Ranked a, SearchCandidate ac, _Ranked b, SearchCandidate bc) {
  final nameTier = a.nameTier.compareTo(b.nameTier);
  if (nameTier != 0) return nameTier;

  final typeTier = a.typeTier.compareTo(b.typeTier);
  if (typeTier != 0) return typeTier;

  if (a.favourite != b.favourite) return a.favourite ? -1 : 1;
  if (ac.inProgress != bc.inProgress) return ac.inProgress ? -1 : 1;

  final aPlayed = ac.lastPlayed, bPlayed = bc.lastPlayed;
  if ((aPlayed == null) != (bPlayed == null)) return aPlayed != null ? -1 : 1;
  if (aPlayed != null && bPlayed != null && aPlayed != bPlayed) return bPlayed.compareTo(aPlayed);

  final byPlays = bc.playCount.compareTo(ac.playCount);
  if (byPlays != 0) return byPlays;

  final byAppearances = b.appearances.compareTo(a.appearances);
  if (byAppearances != 0) return byAppearances;

  final byRating = (bc.rating ?? 0).compareTo(ac.rating ?? 0);
  if (byRating != 0) return byRating;

  final byLength = a.nameLength.compareTo(b.nameLength);
  if (byLength != 0) return byLength;
  return a.index.compareTo(b.index);
}

final _wordBreak = RegExp(r"[\s\-:_/\()\[\]{}.,!?'’–—]+");

int _nameTier(String name, String query) {
  final value = name.trim().toLowerCase();
  if (value == query) return 0;
  if (value.startsWith(query)) return 1;
  if (value.split(_wordBreak).any((word) => word.startsWith(query))) return 2;
  if (value.contains(query)) return 3;
  return _invisibleMatch;
}

/// Matched on something the name does not show, so the row gives the reader no
/// reason for being there.
const _invisibleMatch = 4;

/// How much of the library a person is actually in. Only the /Persons search
/// fills this in; anywhere else it is zero.
int _appearances(ItemBaseModel item) => item is PersonModel ? item.libraryItemCount : 0;

/// The three groups a result list reads in: things you watch, then who made
/// them, then everything you did not search for on purpose.
int _typeTier(SearchCandidate item) {
  // A studio reports itself as a base type - the bottom of the pile - when it
  // belongs up with the people as something you deliberately search for.
  if (item.studio) return 2;
  return switch (item.type) {
    FladderItemType.movie || FladderItemType.series => 0,
    FladderItemType.boxset || FladderItemType.playlist || FladderItemType.book => 1,
    FladderItemType.person || FladderItemType.musicArtist => 2,
    FladderItemType.musicAlbum || FladderItemType.photoAlbum || FladderItemType.tvchannel => 3,
    FladderItemType.season => 4,
    FladderItemType.episode || FladderItemType.audio || FladderItemType.musicVideo => 5,
    _ => 6,
  };
}
