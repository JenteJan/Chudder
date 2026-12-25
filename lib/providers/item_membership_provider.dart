import 'dart:developer';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/service_provider.dart';

/// Which collections and playlists hold what, for the toggle buttons on a
/// detail page.
///
/// The server has no way to ask "which collections is this in?", so the
/// contents of every collection and playlist are fetched once and kept. A
/// library rarely has more than a few dozen of either; past [maxLookups] the
/// answer is simply "unknown" rather than a storm of requests.
///
/// The lookup goes out as a film page opens - a film outside any TMDB
/// collection is looked for in all of them, for its languages - so it is
/// kept light: ids only, [_parallel] at a time on connections that are
/// already open, and once known it is not waited on again. A page opened
/// after [maxAge] gets the answer it had and the refresh happens behind it.
/// The forty-odd full responses it used to be, each on a new connection,
/// all landed as the page's poster was settling, and stalled its last
/// frames.
class ItemMembership {
  /// Null while unknown - still loading, or too many to check.
  final bool? inCollection;
  final bool? inPlaylist;

  const ItemMembership({this.inCollection, this.inPlaylist});

  static const unknown = ItemMembership();
}

class MembershipCache {
  MembershipCache(this.ref, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;

  final Ref ref;

  static const int maxLookups = 60;
  static const int _parallel = 6;
  static const Duration maxAge = Duration(minutes: 10);

  /// What each collection and playlist holds, by its id. Null for one that
  /// could not be read; null as a whole when there are too many to read or
  /// the listing itself failed.
  Map<String, Set<String>?>? _collections;
  Map<String, String> _collectionNames = const {};
  Map<String, Set<String>?>? _playlists;
  DateTime? _fetched;
  Future<void>? _inFlight;

  JellyService get _api => ref.read(jellyApiProvider);

  bool get _stale => _fetched == null || _now().difference(_fetched!) > maxAge;

  /// Forgets everything, so the next page asks again. For a change whose
  /// collection or playlist is not known; see [playlistChanged] for one that
  /// is.
  void invalidate() {
    _collections = null;
    _playlists = null;
    _fetched = null;
    _inFlight = null;
    _generation++;
  }

  /// Bumped by [invalidate], so a lookup that was already out when something
  /// changed does not write back what it saw before.
  int _generation = 0;

  /// Reads playlist [id] again after something was added to it or taken out:
  /// the one list that changed, where every collection and playlist used to
  /// be read again for each tick. Read rather than worked out from what was
  /// added, as the server puts an album or a show in as its parts.
  ///
  /// Returns what it holds now, or null when that could not be read.
  Future<Set<String>?> playlistChanged(String id) => _changed(() async {
        final members = await _playlistMembers(id);
        if (_playlists case final known?) _playlists = {...known, id: members};
        return members;
      });

  /// As [playlistChanged], for a collection; [name] is a new one's. Nothing
  /// is read when the collections were never looked up: the first page that
  /// asks reads them all as they are by then.
  Future<Set<String>?> collectionChanged(String id, {String? name}) => _changed(() async {
        if (_collections == null) return null;
        final members = await _collectionMembers(id);
        if (_collections case final known?) _collections = {...known, id: members};
        if (name != null) _collectionNames = {..._collectionNames, id: name};
        return members;
      });

  /// Changes still being read, which an answer waits for.
  final Set<Future<void>> _changing = {};

  Future<Set<String>?> _changed(Future<Set<String>?> Function() read) async {
    // A lookup that is out may have read the group before it changed, and
    // would put that back over what is read here.
    final lookup = _inFlight;
    final change = lookup == null ? read() : lookup.then((_) => read());
    _changing.add(change);
    try {
      return await change;
    } finally {
      _changing.remove(change);
    }
  }

  /// [lookup] for each of [items], no more than [_parallel] at once.
  static Future<List<T>> _limited<S, T>(List<S> items, Future<T> Function(S item) lookup) async {
    final results = List<T?>.filled(items.length, null);
    var next = 0;
    Future<void> worker() async {
      while (next < items.length) {
        final index = next++;
        results[index] = await lookup(items[index]);
      }
    }

    await Future.wait([for (var i = 0; i < _parallel && i < items.length; i++) worker()]);
    return results.cast<T>();
  }

  /// Brings the lookup up to date: waited on when nothing is known yet,
  /// behind the answer already known otherwise.
  Future<void> _fresh() async {
    if (_changing.isNotEmpty) await Future.wait(_changing.toList());
    if (!_stale) return;
    var load = _inFlight;
    if (load == null) {
      late final Future<void> started;
      started = _load().whenComplete(() {
        if (identical(_inFlight, started)) _inFlight = null;
      });
      load = _inFlight = started;
    }
    if (_fetched == null) await load;
  }

  Future<ItemMembership> membershipOf(String itemId) async {
    await _fresh();
    return ItemMembership(
      inCollection: _contains(_collections, itemId),
      inPlaylist: _contains(_playlists, itemId),
    );
  }

  /// The collections [itemId] is in, by id and name; empty when none or
  /// unknown.
  Future<List<({String id, String name})>> collectionsOf(String itemId) async {
    await _fresh();
    final collections = _collections;
    if (collections == null) return const [];
    return [
      for (final entry in collections.entries)
        if (entry.value?.contains(itemId) ?? false) (id: entry.key, name: _collectionNames[entry.key] ?? ''),
    ];
  }

  /// What [collectionsOf] would answer, without asking: null when the
  /// collections have not been looked up (or are too many to).
  List<String>? knownCollectionsOf(String itemId) {
    final collections = _collections;
    if (collections == null || _fetched == null) return null;
    return [
      for (final entry in collections.entries)
        if (entry.value?.contains(itemId) ?? false) entry.key,
    ];
  }

  /// For each collection by id, whether it holds [itemId], as far as that is
  /// known and still recent: nothing is looked up for it.
  Future<Map<String, bool>> collectionsKnownHolding(String itemId) async {
    if (_changing.isNotEmpty) await Future.wait(_changing.toList());
    final collections = _collections;
    if (collections == null || _stale) return const {};
    return {
      for (final entry in collections.entries)
        if (entry.value case final items?) entry.key: items.contains(itemId),
    };
  }

  /// For each playlist by id, whether it holds [itemId]: null for one that
  /// could not be read, and null as a whole when the playlists are unknown.
  Future<Map<String, bool?>?> playlistsHolding(String itemId) async {
    await _fresh();
    return _playlists?.map((id, items) => MapEntry(id, items?.contains(itemId)));
  }

  /// In one of [groups] if any holds it; unknown if not, but one could not
  /// be read.
  bool? _contains(Map<String, Set<String>?>? groups, String itemId) {
    if (groups == null) return null;
    if (groups.values.any((ids) => ids?.contains(itemId) ?? false)) return true;
    return groups.values.any((ids) => ids == null) ? null : false;
  }

  /// The ids [ids] reads from the answer to [request], or null when it could
  /// not be read: one group that failed is one unknown, not a lookup that
  /// fails as a whole.
  static Future<Set<String>?> _members<T>(
    Future<Response<T>> Function() request,
    Iterable<String?>? Function(T body) ids,
  ) async {
    try {
      final response = await request();
      final body = response.body;
      if (!response.isSuccessful || body == null) return null;
      return ids(body)?.nonNulls.toSet() ?? const {};
    } catch (e) {
      log('Membership lookup of one group failed: $e');
      return null;
    }
  }

  Future<void> _load() async {
    final generation = _generation;
    try {
      final results = await Future.wait([_loadCollections(), _loadPlaylists()]);
      if (generation != _generation) return;
      _collections = results[0];
      _playlists = results[1];
      _fetched = _now();
    } catch (e) {
      log('Membership lookup failed: $e');
    }
  }

  /// Every group of [kind] by id and name, and one more than are looked in
  /// where there are too many: that is all there is to know of them then.
  Future<Response<BaseItemDtoQueryResult>> _listing(BaseItemKind kind) => _api.usersUserIdItemsGet(
        recursive: true,
        includeItemTypes: [kind],
        limit: maxLookups + 1,
        enableImages: false,
        enableUserData: false,
        fields: const [],
      );

  Future<Map<String, Set<String>?>?> _loadCollections() async {
    final response = await _listing(BaseItemKind.boxset);
    final boxSets = response.body?.items ?? const <BaseItemDto>[];
    if (boxSets.length > maxLookups) return null;
    _collectionNames = {for (final boxSet in boxSets) boxSet.id ?? '': boxSet.name ?? ''};
    final entries = await _limited(
      boxSets,
      (boxSet) async => MapEntry(boxSet.id ?? '', await _collectionMembers(boxSet.id)),
    );
    return Map.fromEntries(entries);
  }

  Future<Set<String>?> _collectionMembers(String? id) => _members(
        () => _api.usersUserIdItemsGet(
          parentId: id,
          enableImages: false,
          enableUserData: false,
          fields: const [],
        ),
        (body) => body.items?.map((e) => e.id),
      );

  Future<Map<String, Set<String>?>?> _loadPlaylists() async {
    final response = await _listing(BaseItemKind.playlist);
    final playlists = response.body?.items ?? const <BaseItemDto>[];
    if (playlists.length > maxLookups) return null;
    final entries = await _limited(
      playlists,
      (playlist) async => MapEntry(playlist.id ?? '', await _playlistMembers(playlist.id)),
    );
    return Map.fromEntries(entries);
  }

  Future<Set<String>?> _playlistMembers(String? id) => _members(
        () => _api.playlistsPlaylistIdItemsGet(
          playlistId: id,
          enableImages: false,
          enableUserData: false,
          fields: [],
        ),
        (body) => body.items.map((e) => e.id),
      );
}

final membershipCacheProvider = Provider<MembershipCache>((ref) => MembershipCache(ref));

/// Whether [itemId] is in any collection, and in any playlist.
final itemMembershipProvider = FutureProvider.autoDispose.family<ItemMembership, String>((ref, itemId) {
  return ref.watch(membershipCacheProvider).membershipOf(itemId);
});
