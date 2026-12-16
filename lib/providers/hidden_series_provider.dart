import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/settings_sync_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/hidden_series.dart';

/// Where the shows hidden from Next up are kept: one list for every account on
/// this device, each entry with its account. Travels with the account's
/// memories (settings sync) and in a settings export.
const hiddenSeriesKey = 'hiddenFromNextUp';

/// Every show hidden from Next up and Continue watching here - and every one
/// put back, see [HiddenSeries].
class HiddenSeriesNotifier extends Notifier<List<HiddenSeries>> {
  @override
  List<HiddenSeries> build() => _read();

  List<HiddenSeries> _read() {
    try {
      final stored = ref.read(sharedPreferencesProvider).getString(hiddenSeriesKey);
      if (stored == null || stored.isEmpty) return const [];
      final decoded = jsonDecode(stored);
      return decoded is List ? decoded.map(HiddenSeries.fromMap).nonNulls.toList() : const [];
    } catch (_) {
      return const [];
    }
  }

  /// Read again after the stored list was replaced - by a sync, an import.
  void reload() => state = _read();

  String? get _userId => ref.read(userProvider)?.id;

  void _set(HiddenSeries entry) {
    state = HiddenSeries.merge(state, [entry]);
    try {
      ref
          .read(sharedPreferencesProvider)
          .setString(hiddenSeriesKey, jsonEncode(state.map((entry) => entry.toMap()).toList()));
    } catch (_) {}
    // To the account's other devices soon, not at the next launch.
    try {
      ref.read(settingsSyncProvider.notifier).memoriesChangedHere();
    } catch (_) {}
  }

  /// Takes the show [seriesId] out of Next up and Continue watching, on every
  /// device of the account, until it gets a new episode or is put back.
  void hide(String seriesId, String name) {
    final userId = _userId;
    if (userId == null) return;
    _set(HiddenSeries(userId: userId, id: seriesId, name: name, at: DateTime.now().toUtc()));
  }

  void unhide(String seriesId) {
    final userId = _userId;
    if (userId == null) return;
    final known = state.where((entry) => entry.userId == userId && entry.id == seriesId).firstOrNull;
    _set(
      HiddenSeries(userId: userId, id: seriesId, name: known?.name ?? '', at: DateTime.now().toUtc(), hidden: false),
    );
  }

  /// When each hidden show was last looked at for new episodes, so a row
  /// fetched again does not ask again straight away.
  final Map<String, DateTime> _checkedAt = {};
  static const _checkEvery = Duration(minutes: 30);

  /// A hidden show comes back by itself once an episode is added after it was
  /// hidden. Asked for the hidden shows among [rows] only - the rows as the
  /// server gave them, before the filter - one small request each, at most
  /// every half hour per show.
  Future<void> bringBackNewEpisodes(Iterable<ItemBaseModel> rows) async {
    final userId = _userId;
    if (userId == null) return;
    final hidden = {
      for (final entry in state)
        if (entry.userId == userId && entry.hidden) entry.id: entry,
    };
    if (hidden.isEmpty) return;
    final now = DateTime.now();
    final due = {
      for (final item in rows)
        if (seriesIdOf(item) case final id? when hidden.containsKey(id))
          if (_checkedAt[id] == null || now.difference(_checkedAt[id]!) > _checkEvery) id,
    };
    for (final id in due) {
      _checkedAt[id] = now;
      try {
        final response = await ref
            .read(jellyApiProvider)
            .itemsGet(
              parentId: id,
              includeItemTypes: const [BaseItemKind.episode],
              recursive: true,
              sortBy: const [ItemSortBy.datecreated],
              sortOrder: const [SortOrder.descending],
              limit: 1,
              fields: const [ItemFields.datecreated],
              enableImages: false,
              enableUserData: false,
              enableTotalRecordCount: false,
            );
        final added = response.body?.sources.firstOrNull?.dateCreated;
        final entry = hidden[id]!;
        if (added != null && added.isAfter(entry.at)) unhide(id);
      } catch (_) {
        // Asked again with the next rows.
        _checkedAt.remove(id);
      }
    }
  }
}

final hiddenSeriesProvider = NotifierProvider<HiddenSeriesNotifier, List<HiddenSeries>>(HiddenSeriesNotifier.new);

/// The shows the signed-in account has hidden from Next up, by id: what every
/// row of things to carry on with is filtered by.
final hiddenSeriesIdsProvider = Provider<Set<String>>((ref) {
  final userId = ref.watch(userProvider.select((user) => user?.id));
  return {
    for (final entry in ref.watch(hiddenSeriesProvider))
      if (entry.hidden && entry.userId == userId) entry.id,
  };
});

/// The hidden shows of the signed-in account, the latest hidden first: for the
/// settings page that puts them back.
final hiddenSeriesListProvider = Provider<List<HiddenSeries>>((ref) {
  final userId = ref.watch(userProvider.select((user) => user?.id));
  return [
    for (final entry in ref.watch(hiddenSeriesProvider))
      if (entry.hidden && entry.userId == userId) entry,
  ]..sort((a, b) => b.at.compareTo(a.at));
});
