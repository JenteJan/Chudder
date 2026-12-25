import 'dart:developer';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/playlist_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/item_membership_provider.dart';
import 'package:chudder/providers/service_provider.dart';

final playlistStateProvider = StateProvider<List<PlaylistModel>>((ref) => []);

class _PlaylistProviderModel {
  final bool isLoading;
  final List<ItemBaseModel> items;
  final Map<PlaylistModel, bool?> collections;
  _PlaylistProviderModel({
    this.isLoading = false,
    required this.items,
    required this.collections,
  });

  _PlaylistProviderModel copyWith({
    bool? isLoading,
    List<ItemBaseModel>? items,
    Map<PlaylistModel, bool?>? collections,
  }) {
    return _PlaylistProviderModel(
      isLoading: isLoading ?? this.isLoading,
      items: items ?? this.items,
      collections: collections ?? this.collections,
    );
  }
}

final playlistProvider = StateNotifierProvider.autoDispose<PlaylistNotifier, _PlaylistProviderModel>((ref) {
  final notifier = PlaylistNotifier(ref)..setItems([]);
  return notifier;
});

class PlaylistNotifier extends StateNotifier<_PlaylistProviderModel> {
  PlaylistNotifier(this.ref) : super(_PlaylistProviderModel(items: [], collections: {}));
  final Ref ref;

  late final JellyService api = ref.read(jellyApiProvider);

  /// Shows the playlists, with whether the first of [items] is in each.
  /// [refresh] asks the server again rather than taking what is known.
  Future<void> setItems(List<ItemBaseModel> items, {bool refresh = false}) async {
    final playlists = ref.read(playlistStateProvider);
    state = state.copyWith(
      collections: Map.fromIterables(playlists, List.generate(playlists.length, (index) => null)),
      items: items,
      isLoading: true,
    );
    if (refresh) _forgetMembership();
    return _init(again: refresh);
  }

  /// The listing of the playlists that is under way: the dialog asks for its
  /// items a moment after the list was made for it.
  Future<Response<BaseItemDtoQueryResult>>? _listing;

  Future<Response<BaseItemDtoQueryResult>> _list() {
    late final Future<Response<BaseItemDtoQueryResult>> listing;
    listing = api.usersUserIdItemsGet(
      recursive: true,
      includeItemTypes: [
        BaseItemKind.playlist,
      ],
    ).whenComplete(() {
      if (_listing == listing) _listing = null;
    });
    return _listing = listing;
  }

  /// The playlists, and which hold the first item. What each holds comes from
  /// the shared [MembershipCache]: a few lookups at a time, kept for a while,
  /// and a playlist that could not be read is unknown rather than an error.
  /// With no item to look for - the sidebar's list - only the playlists are
  /// asked for. That used to be a request for the items of every playlist at
  /// once, every time the list was built.
  ///
  /// [again]: with a listing of its own, one under way being from before.
  Future<void> _init({bool again = false}) async {
    final List<PlaylistModel> playlists;
    try {
      final response = await ((again ? null : _listing) ?? _list());
      if (!mounted) return;
      playlists = response.body?.items?.map((e) => PlaylistModel.fromBaseDto(e, ref)).toList() ?? [];
    } catch (e) {
      log('Listing playlists failed: $e');
      if (mounted) state = state.copyWith(isLoading: false);
      return;
    }

    ref.read(playlistStateProvider.notifier).state = playlists;

    final itemId = state.items.firstOrNull?.id;
    state = state.copyWith(
      collections: Map.fromIterables(playlists, List.generate(playlists.length, (index) => null)),
      isLoading: itemId != null,
    );
    if (itemId == null) return;

    final holding = await ref.read(membershipCacheProvider).playlistsHolding(itemId);
    if (!mounted) return;
    state = state.copyWith(
      collections: {for (final playlist in playlists) playlist: holding?[playlist.id]},
      isLoading: false,
    );
  }

  /// What the cache knew is out of date, here and on the item's page behind
  /// the dialog.
  void _forgetMembership() {
    ref.read(membershipCacheProvider).invalidate();
    _refreshItemPages();
  }

  void _refreshItemPages() {
    for (final item in state.items) {
      ref.invalidate(itemMembershipProvider(item.id));
    }
  }

  Future<Response> addToPlaylist({required PlaylistModel playlist}) async {
    final cache = ref.read(membershipCacheProvider);
    final response =
        await api.playlistsPlaylistIdItemsPost(playlistId: playlist.id, ids: state.items.map((e) => e.id).toList());
    if (response.isSuccessful) await _readAgain(playlist, cache);
    return response;
  }

  /// After a change to [playlist]: its tick from what it holds now, and the
  /// others left as they are. The cache is told even when the dialog has been
  /// closed since.
  Future<void> _readAgain(PlaylistModel playlist, MembershipCache cache) async {
    final held = await cache.playlistChanged(playlist.id);
    if (!mounted) return;
    _refreshItemPages();
    final itemId = state.items.firstOrNull?.id;
    if (itemId == null) return;
    state = state.copyWith(
      collections: {
        for (final entry in state.collections.entries)
          entry.key: entry.key.id == playlist.id ? held?.contains(itemId) : entry.value,
      },
    );
  }

  Future<Response> removeFromPlaylist({required PlaylistModel playlist}) async {
    final cache = ref.read(membershipCacheProvider);
    final response = await api.playlistsPlaylistIdItemsDelete(
        playlistId: playlist.id, entryIds: state.items.map((e) => e.id).toList());
    if (response.isSuccessful) await _readAgain(playlist, cache);
    return response;
  }

  Future<Response> addToNewPlaylist({required String name}) async {
    final cache = ref.read(membershipCacheProvider);
    final result = await api.playlistsPost(name: name, ids: state.items.map((e) => e.id).toList(), body: null);
    if (result.isSuccessful) {
      final id = switch (result.body) {
        PlaylistCreationResult(:final id?) => id,
        _ => null,
      };
      // Without its id, all there is to do is to look at everything again.
      id == null ? cache.invalidate() : await cache.playlistChanged(id);
      if (!mounted) return result;
      _refreshItemPages();
      await _init(again: true);
    }
    return result;
  }
}
