import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/fuzzy_match.dart';

/// Every title in the library, by name, so a search can survive a typo.
///
/// The server's search is a substring filter — "inglorious" matches nothing at
/// all, so there is nothing to come back and re-rank. The only way to catch
/// that is to hold the names here and compare against them.
///
/// Names only: the id is enough to fetch the real item once there is something
/// worth showing, so an index of a few thousand titles costs a list of short
/// strings rather than a library's worth of models.
class LibraryIndex {
  const LibraryIndex(this.entries);

  final List<LibraryIndexEntry> entries;

  bool get isEmpty => entries.isEmpty;

  /// The ids of the closest titles, best first. Empty when nothing is close —
  /// which is the common answer, and the right one: results from the library
  /// sit above results from anywhere else, so a bad guess here outranks a good
  /// match from Jellyseerr.
  List<String> bestMatches(String query, {int limit = 10}) {
    final fuzzy = FuzzyQuery(query);
    if (fuzzy.isTooShort) return const [];
    final scored = <({String id, double score})>[];
    for (final entry in entries) {
      final score = fuzzy.score(entry.name);
      if (score > 0) scored.add((id: entry.id, score: score));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(limit).map((hit) => hit.id).toList(growable: false);
  }

  /// From how many titles the comparing moves off the UI thread: below it the
  /// trip to an isolate costs more than the work.
  static const worthAnIsolate = 1000;

  /// [bestMatches] without holding up the screen: comparing a large library
  /// takes a television box a good part of a second, at every pause in the
  /// typing.
  Future<List<String>> closestTo(String query, {int limit = 10}) async => entries.length < worthAnIsolate
      ? bestMatches(query, limit: limit)
      : await compute(_bestMatches, (this, query, limit), debugLabel: 'close titles');
}

List<String> _bestMatches((LibraryIndex, String, int) asked) => asked.$1.bestMatches(asked.$2, limit: asked.$3);

class LibraryIndexEntry {
  const LibraryIndexEntry({required this.id, required this.name});

  final String id;
  final String name;
}

/// Built the first time a search comes back empty, not at startup: most
/// searches never need it, and it is one large request.
///
/// Kept for [libraryIndexAge]. A title added in the meantime will not be found
/// by a misspelling until then, which is a fair trade for not re-reading the
/// library on every miss. Another account's or server's library is another
/// index: the ids in the old one mean nothing there.
///
/// One that could not be read is not kept. The next search asks again, where
/// one failed request used to leave misspellings unanswered until a restart.
final libraryIndexProvider = FutureProvider<LibraryIndex>((ref) async {
  ref.watch(userProvider.select((user) => (user?.id, user?.credentials.serverId)));
  try {
    final index = await _readIndex(ref);
    if (ref.mounted) {
      final expiry = Timer(libraryIndexAge, ref.invalidateSelf);
      ref.onDispose(expiry.cancel);
    }
    return index;
  } catch (_) {
    // Once the failure has been handed to whoever asked, not before.
    Timer.run(() {
      if (ref.mounted) ref.invalidateSelf();
    });
    rethrow;
  }
});

/// How long the titles are held before a search reads them again.
const libraryIndexAge = Duration(hours: 6);

Future<LibraryIndex> _readIndex(Ref ref) async {
  // A whole library's worth of names: decoded off the UI thread, and only the
  // id and name of each - see [JellyService.itemSummariesGet].
  final summaries = await ref.read(jellyApiProvider).itemSummariesGet(
    recursive: true,
    // The things you look up by title. People and studios are found by the
    // server well enough, and episodes would swamp the rest.
    includeItemTypes: const [
      BaseItemKind.movie,
      BaseItemKind.series,
      BaseItemKind.boxset,
      BaseItemKind.book,
    ],
    // Enough for a large library, small enough that a runaway one cannot pull
    // the whole server into memory.
    limit: 10000,
    sortBy: const [ItemSortBy.sortname],
  );

  return LibraryIndex([
    for (final item in summaries)
      if (item.name.trim().isNotEmpty) LibraryIndexEntry(id: item.id, name: item.name),
  ]);
}
