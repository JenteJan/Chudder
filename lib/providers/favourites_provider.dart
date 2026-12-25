import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/favourites_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/favourites_snapshot.dart';
import 'package:chudder/providers/home_snapshot_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';

final favouritesProvider = StateNotifierProvider<FavouritesNotifier, FavouritesModel>((ref) {
  return FavouritesNotifier(ref);
});

class FavouritesNotifier extends StateNotifier<FavouritesModel> {
  FavouritesNotifier(this.ref) : super(FavouritesModel()) {
    // Same reason as the dashboard: favourites are a server query, and the
    // cached answer is wrong the moment the server is gone.
    ref.listen(connectivityStatusProvider, (previous, next) {
      if (previous == next) return;
      // Wifi for mobile is the same server with the same favourites - unless
      // the change cut off the asking.
      final wasOffline = previous == ConnectionState.offline;
      if (previous != null && wasOffline == (next == ConnectionState.offline) && _answered) return;
      state = state.copyWith(loading: false);
      fetchFavourites();
    });
  }

  final Ref ref;

  late final api = ref.read(jellyApiProvider);

  /// Whether the last asking came back whole.
  bool _answered = false;

  Future<void> fetchFavourites() async {
    try {
      if (state.loading) return;

      _answered = false;
      _unanswered = false;
      state = state.copyWith(loading: true);
      if (!state.loaded && state.favourites.isEmpty) _showLastTimes().ignore();
      // Two separate rows of the page; neither waits for the other.
      await Future.wait([
        _fetchMoviesAndSeries(),
        _fetchPeople(),
      ]);
      _answered = !_unanswered;
    } finally {
      state = state.copyWith(loading: false, loaded: true);
    }
  }

  /// Whether a part of what is being asked for did not come.
  bool _unanswered = false;

  /// Last session's favourites until the server has answered, which is the
  /// one time the page has nothing of its own to show meanwhile.
  Future<void> _showLastTimes() async {
    final items = await ref.read(favouritesSnapshotProvider).read();
    if (items == null || !mounted || state.loaded || state.favourites.isNotEmpty) return;
    if (ref.read(connectivityStatusProvider) == ConnectionState.offline) return;
    state = state.copyWith(favourites: items.groupedItems);
  }

  /// What the server sent for the favourites on their way, by id, for
  /// [FavouritesSnapshot]. Null once a part of them did not come.
  Map<String, BaseItemDto>? _sent;

  Future<void> _fetchMoviesAndSeries() async {
    // No server: the favourites that still mean anything are the ones whose
    // file is on disk. Anything else would be a poster that cannot be opened.
    if (ref.read(connectivityStatusProvider) == ConnectionState.offline) {
      final downloaded = await ref.read(syncProvider.notifier).allDownloadedItems();
      state = state.copyWith(
        favourites: downloaded.where((item) => item.userData.isFavourite).toList().groupedItems,
      );
      return;
    }

    final views = ref.read(viewsProvider);
    _sent = views.dashboardViews.isEmpty ? null : {};
    final owner = homeSnapshotOwner(ref.read(userProvider));

    final mappedList = await Future.wait([
      ...views.dashboardViews.map((viewModel) => _loadLibrary(viewModel: viewModel)),
      // Collections live in their own virtual library, not in any of the
      // dashboard views iterated above — fetch favorited ones globally or
      // they never show up here at all.
      fetchTypes(null, [BaseItemKind.boxset]),
    ]);

    state = state.copyWith(
        favourites: (mappedList
                .expand((innerList) => innerList ?? [])
                .where((item) => item != null)
                .cast<ItemBaseModel>()
                .toList())
            .groupedItems);
    final sent = _sent;
    _sent = null;
    if (sent == null) return;
    ref
        .read(favouritesSnapshotProvider)
        .write(owner, [for (final item in state.favourites.values.expand((items) => items)) ?sent[item.id]])
        .ignore();
  }

  /// What a library's favourites are made of, in the order the page lists
  /// them.
  static const _kinds = [
    BaseItemKind.movie,
    BaseItemKind.episode,
    BaseItemKind.series,
    BaseItemKind.video,
    BaseItemKind.photo,
    BaseItemKind.book,
    BaseItemKind.photoalbum,
    BaseItemKind.musicalbum,
    BaseItemKind.audio,
  ];

  /// The same kinds as the page knows them, in the same order.
  static const _kindTypes = [
    FladderItemType.movie,
    FladderItemType.episode,
    FladderItemType.series,
    FladderItemType.video,
    FladderItemType.photo,
    FladderItemType.book,
    FladderItemType.photoAlbum,
    FladderItemType.musicAlbum,
    FladderItemType.audio,
  ];

  /// How many of each kind a library contributes.
  static const _perKind = 15;

  /// A library's favourites: up to [_perKind] of every kind, grouped by kind.
  ///
  /// This used to be a request per kind per library - nine for every library
  /// at once, all racing for connections to the same server. One request per
  /// library brings back the same answer whenever the library has no more
  /// favourites than nine full rows would hold, which is nearly always. In a
  /// library that has more - of songs, usually - the kinds that filled their
  /// row have it, each in the server's order; the others may have been cut
  /// short by those, and are asked for again without them.
  Future<List<ItemBaseModel>?> _loadLibrary({ViewModel? viewModel}) async {
    final found = <ItemBaseModel>[];
    var kinds = _kinds;
    while (kinds.isNotEmpty) {
      final result = (await _favouritesQuery(viewModel?.id, kinds, limit: _perKind * kinds.length)).body;
      final items = result?.items ?? const <ItemBaseModel>[];
      final total = result?.totalRecordCount;
      if (result != null && total != null && total <= items.length) {
        found.addAll(items);
        break;
      }
      final full = {
        for (final (index, type) in _kindTypes.indexed)
          if (kinds.contains(_kinds[index]) && items.where((item) => item.type == type).length >= _perKind) type,
      };
      if (full.isEmpty) {
        // No answer, or one that does not say how much there is.
        final results = await Future.wait(kinds.map((kind) => fetchTypes(viewModel?.id, [kind])));
        found.addAll(results.expand((list) => list));
        break;
      }
      found.addAll(items.where((item) => full.contains(item.type)));
      kinds = [
        for (final (index, kind) in _kinds.indexed)
          if (kinds.contains(kind) && !full.contains(_kindTypes[index])) kind,
      ];
    }
    return groupFavouritesByKind(found);
  }

  /// [items] in the order a request per kind would have returned them: kind
  /// by kind, at most [_perKind] of each, each kind in the server's order.
  static List<ItemBaseModel> groupFavouritesByKind(List<ItemBaseModel> items) {
    final byKind = <FladderItemType, List<ItemBaseModel>>{};
    for (final item in items) {
      final kind = byKind.putIfAbsent(item.type, () => []);
      if (kind.length < _perKind) kind.add(item);
    }
    return [
      for (final type in _kindTypes) ...?byKind.remove(type),
      // Nothing else is asked for; kept rather than lost if it ever comes.
      ...byKind.values.expand((list) => list),
    ];
  }

  Future<List<ItemBaseModel>> fetchTypes(String? id, List<BaseItemKind>? includeItemTypes) async {
    return (await _favouritesQuery(id, includeItemTypes, limit: _perKind)).body?.items ?? [];
  }

  Future<Response<ServerQueryResult>> _favouritesQuery(
    String? id,
    List<BaseItemKind>? includeItemTypes, {
    required int limit,
  }) async {
    final response = await api.itemsGet(
      parentId: id,
      isFavorite: true,
      recursive: true,
      limit: limit,
      fields: [
        ItemFields.overview,
        ItemFields.genres,
        ItemFields.parentid,
      ],
      includeItemTypes: includeItemTypes,
      sortOrder: [SortOrder.ascending],
      sortBy: [ItemSortBy.seriessortname, ItemSortBy.sortname, ItemSortBy.datelastcontentadded],
      enableTotalRecordCount: true,
    );
    final body = response.body;
    if (body == null) {
      _sent = null;
      _unanswered = true;
    } else {
      for (final item in body.sources) {
        if (item.id case final itemId?) _sent?[itemId] = item;
      }
    }
    return response;
  }

  Future<Response<List<ItemBaseModel>>?> _fetchPeople() async {
    // People are server-only - none of them are ever downloaded - so offline
    // this is a request that fails on its way to an empty list.
    //
    // The ones from before go too: they are posters of pages that cannot open
    // until the server is back.
    if (ref.read(connectivityStatusProvider) == ConnectionState.offline) {
      if (state.people.isNotEmpty) state = state.copyWith(people: []);
      return null;
    }
    final response = await api.personsGet(
      limit: 20,
      isFavorite: true,
    );
    if (response.body == null) _unanswered = true;
    state = state.copyWith(people: response.body ?? []);
    return response;
  }

  void setSearch(String value) {
    state = state.copyWith(searchQuery: value);
  }

  void clear() {
    _answered = false;
    state = FavouritesModel();
  }
}
