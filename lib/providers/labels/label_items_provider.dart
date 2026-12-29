import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/labels/label_book.dart';
import 'package:chudder/models/labels/label_contents.dart';
import 'package:chudder/models/labels/label_rule.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/home_snapshot_provider.dart';
import 'package:chudder/providers/library_cache/library_cache.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/providers/labels/label_matches_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/settings/home_settings_provider.dart';
import 'package:chudder/providers/settled_offline_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';

/// The films and shows in the labels on screen, each held once however many
/// labels it is in.
final labelItemsProvider = NotifierProvider<LabelItems, LabelItemsState>(LabelItems.new);

/// Which label, and whether as its row on Home or whole.
typedef LabelView = ({String id, bool row});

/// A label with what is in it, worked out on the device from the marks and
/// the titles. What is not here yet is asked for; a change to another label
/// is not heard.
final labelContentsProvider = Provider.autoDispose.family<LabelContents?, LabelView>(_contentsOf);

/// A label as a row on a library's page: only what of it is in that library.
final libraryLabelProvider = Provider.autoDispose.family<LabelContents?, LibraryLabel>((ref, view) {
  final library = view.library;
  final list = ref.watch(_libraryListProvider(library));
  if (!list.hasValue) return null;
  final kept = list.value;
  // Not kept on this device: then the kind of title says it, where no other
  // library has the same kind.
  final alone = ref.watch(
    labelLibrariesProvider.select(
      (views) => views.every(
        (other) => other.id == library.id || _otherKind(other.collectionType, library.type),
      ),
    ),
  );
  bool inside(String id) {
    if (kept != null) return kept[id] != null;
    if (!alone) return false;
    final item = ref.read(labelItemsProvider).items[id];
    final series = item == null ? ref.read(labelsProvider).titles[id]?.series : item.type == FladderItemType.series;
    // Not known yet: asked for, and out again if it is of the other kind.
    return series == null || series == (library.type == CollectionType.tvshows);
  }

  return _contentsOf(ref, (id: view.id, row: true), library: library.id, only: inside);
});

typedef LibraryLabel = ({String id, LibraryKey library});

bool _otherKind(CollectionType one, CollectionType other) => switch ((one, other)) {
  (CollectionType.movies, CollectionType.tvshows) || (CollectionType.tvshows, CollectionType.movies) => true,
  _ => false,
};

/// A library kept whole on this device, or null; looked at again when it
/// changes, as it does by being kept whole.
final _libraryListProvider = FutureProvider.autoDispose.family<LibraryList?, LibraryKey>((ref, library) async {
  final cache = ref.watch(libraryCacheProvider);
  var read = false;
  final changes = cache.changes.where((id) => id == library.id).listen((_) {
    if (read) ref.invalidateSelf();
  });
  ref.onDispose(changes.cancel);
  final list = await cache.loadListOf(library.id, library.type);
  read = true;
  return list != null && list.complete ? list : null;
}, retry: (_, _) => null);

/// The labels put on a library's page that have something to show there, in
/// order.
final libraryLabelIdsProvider = Provider.autoDispose.family<String, LibraryKey>(
  (ref, library) => [
    for (final place in ref.watch(libraryRowsProvider(library)))
      if (place.shown && place.key.startsWith(LibraryRowKeys.label))
        if (place.key.substring(LibraryRowKeys.label.length) case final id
            when ref.watch(
              libraryLabelProvider((id: id, library: library)).select((contents) => contents?.items.isNotEmpty ?? false),
            ))
          id,
  ].join('\n'),
);

/// The titles in the label rows on [library]'s page, asked for again.
Future<void> refreshLibraryLabels(ProviderContainer container, LibraryKey library) {
  final titles = container.read(labelItemsProvider.notifier)..retry();
  final ids = <String>{};
  final rows = <Future<void>>[];
  for (final place in container.read(libraryRowsProvider(library))) {
    if (!place.shown || !place.key.startsWith(LibraryRowKeys.label)) continue;
    final id = place.key.substring(LibraryRowKeys.label.length);
    final contents = container.read(libraryLabelProvider((id: id, library: library)));
    if (contents == null) continue;
    ids
      ..addAll(contents.items.map((item) => item.id))
      ..addAll(contents.watched.take(kLabelRowRequest).map((item) => item.id));
    if (contents.label.rule case final rule?) {
      final query = labelMatchesProvider(
        labelQueryOf(contents.label, rule.withLibraries([library.id]), row: true),
      );
      if (container.exists(query)) rows.add(container.read(query.notifier).refreshRow());
    }
  }
  return Future.wait([if (ids.isNotEmpty) titles.refresh(ids), ...rows]);
}

LabelContents? _contentsOf(Ref ref, LabelView view, {String? library, bool Function(String id)? only}) {
  final label = ref.watch(labelsProvider.select((book) => book.label(view.id)));
  ref.watch(labelsProvider.select((book) => book.marks[view.id]));
  if (label == null) return null;
  final limit = view.row ? kLabelRowItems : null;
  final book = ref.read(labelsProvider);
  final rule = label.rule;
  // What came in for another label is nothing to one that its filters fill,
  // and to work that out again costs with every title they let in.
  final byFilters = rule != null && book.contents(view.id).isEmpty;
  LabelItemsState items() => byFilters ? ref.read(labelItemsProvider) : ref.watch(labelItemsProvider);
  final LabelContents contents;
  if (rule == null) {
    contents = LabelContents.of(book, label, items(), clock.now(), limit: limit, only: only);
  } else if (library != null && rule.libraries.isNotEmpty && !rule.libraries.contains(library)) {
    contents = LabelContents.filtered(book, label, items(), const LabelMatches(), clock.now(), limit: limit, only: only);
  } else {
    final asked = library == null ? rule : rule.withLibraries([library]);
    var matches = ref.watch(labelMatchesProvider(labelQueryOf(label, asked, row: view.row)));
    if ((matches.loading || matches.failed) && matches.titles.isEmpty) {
      // What it showed last time, until it is known what it shows now.
      final known = ref.watch(labelItemsProvider);
      final last = [
        for (final id in ref.read(labelRememberedProvider)?[label.id] ?? const <String>[])
          if (only?.call(id) ?? true) ?known.items[id],
      ];
      matches = LabelMatches(
        titles: last.map(LabelFact.of).toList(),
        loading: matches.loading,
        failed: matches.failed,
        total: last.length,
      );
    }
    contents = LabelContents.filtered(book, label, items(), matches, clock.now(), limit: limit, only: only);
  }
  if (contents.wanted.isNotEmpty) {
    // Not while providers are being worked out.
    Future.microtask(() {
      if (ref.mounted) ref.read(labelItemsProvider.notifier).need(contents.wanted);
    });
  }
  return contents;
}

/// The labels with a row on Home.
final homeLabelsProvider = NotifierProvider<HomeLabelsNotifier, HomeLabels>(HomeLabelsNotifier.new);

class HomeLabelsNotifier extends Notifier<HomeLabels> {
  String? _owner;
  bool _settled = false;

  @override
  HomeLabels build() {
    final owner = ref.watch(labelsOwnerProvider);
    if (owner != _owner) _settled = false;
    _owner = owner;
    final ready = ref.watch(labelsReadyProvider);
    ref.watch(labelsProvider.select((book) => book.records));
    final book = ref.read(labelsProvider);
    final labels = [for (final id in ref.watch(homeLabelIdsProvider)) ?book.label(id)];
    final filled = <String>[];
    var settled = ready;
    for (final label in labels) {
      final (some, loading) = ref.watch(
        labelContentsProvider((
          id: label.id,
          row: true,
        )).select((contents) => (contents?.items.isNotEmpty ?? false, contents?.loading ?? false)),
      );
      if (some) filled.add(label.id);
      // One with filters is not waited for: it shows what it showed last time.
      if (loading && !some && label.rule == null) settled = false;
    }
    // Once the rows under them are there they stay: a label that comes from
    // another device does not take them away again.
    _settled = _settled || settled;
    return HomeLabels(filled, settled: _settled);
  }
}

@immutable
class HomeLabels {
  const HomeLabels(this.ids, {required this.settled});

  /// Those that have something to show.
  final List<String> ids;

  /// Whether it is known which those are, so nothing under them moves.
  final bool settled;

  @override
  bool operator ==(Object other) => other is HomeLabels && other.settled == settled && listEquals(other.ids, ids);

  @override
  int get hashCode => Object.hash(settled, Object.hashAll(ids));
}

class LabelItems extends Notifier<LabelItemsState> {
  /// As many ids as fit in one address, whatever stands before the server.
  static const perRequest = 100;
  static const _atOnce = 3;

  /// Titles no label on screen asks for are let go of past this many.
  static const _keep = 400;

  /// How many missing titles are looked for again, per session.
  static const _searches = 20;

  static const _fields = [
    ItemFields.overview,
    ItemFields.genres,
    ItemFields.parentid,
    ItemFields.primaryimageaspectratio,
    ItemFields.providerids,
  ];

  final Set<String> _queue = {};
  final Set<String> _asked = {};
  final Set<String> _searched = {};

  /// What the server said of each title here, in short.
  final Map<String, int> _said = {};
  HeardUserData _heard = HeardUserData();
  bool _planned = false;

  /// Moved on when what is under way is for another account, or for online
  /// while this is offline.
  int _epoch = 0;

  @override
  LabelItemsState build() {
    ref.watch(labelsOwnerProvider);
    // Offline there is only what is downloaded, and online everything.
    ref.watch(settledOfflineProvider);
    _epoch++;
    _queue.clear();
    _asked.clear();
    _searched.clear();
    _said.clear();
    _heard = HeardUserData();
    listenToUserData(ref, _hear);
    // The connection was gone for a moment only.
    ref.listen(offlineStateProvider, (_, offline) {
      if (!offline) retry();
    });
    return const LabelItemsState();
  }

  void _hear(UserDataUpdate update) {
    _heard.add(update);
    final changed = {
      for (final MapEntry(key: id, value: data) in update.byId.entries)
        if (state.items[id] case final item?) id: item.copyWith(userData: data),
    };
    if (changed.isEmpty) return;
    state = LabelItemsState(items: {...state.items, ...changed}, missing: state.missing, failed: state.failed);
  }

  /// Asks for the titles among [ids] that are not here. Everything asked in
  /// one go - every row on Home - goes in as few requests as it can.
  void need(Iterable<String> ids) {
    _queue.addAll(ids.where((id) => !state.knows(id) && !state.failed.contains(id) && !_asked.contains(id)));
    _plan();
  }

  /// Asks again for what was asked in vain.
  void retry() {
    final failed = state.failed;
    if (failed.isEmpty) return;
    state = LabelItemsState(items: state.items, missing: state.missing);
    need(failed);
  }

  /// Asks for [ids] again, here or not: what they say may have changed. What
  /// is on screen stays until the answer is there.
  Future<void> refresh(Iterable<String> ids) async {
    _queue.addAll(ids.where((id) => !_asked.contains(id)));
    if (state.failed.isNotEmpty) state = LabelItemsState(items: state.items, missing: state.missing);
    await _flush();
  }

  /// Every title now in a row on Home, asked for again - and those the server
  /// did not have, which may be back.
  Future<void> refreshHome() {
    final ids = {..._onHome(shown: true), ...state.missing};
    return Future.wait([
      if (ids.isNotEmpty) refresh(ids),
      for (final id in ref.read(homeLabelIdsProvider))
        if (ref.read(labelsProvider).label(id) case final label? when label.rule != null)
          if (labelMatchesProvider(labelQueryOf(label, label.rule!, row: true)) case final query when ref.exists(query))
            ref.read(query.notifier).refreshRow(),
    ]);
  }

  /// The titles of the labels with a row on a library's page.
  Set<String> _onPages() {
    final book = ref.read(labelsProvider);
    return {
      for (final rows in ref.read(homeSettingsProvider).libraryRows.values)
        for (final key in rows)
          if (key.startsWith(LibraryRowKeys.label))
            for (final entry in book.contents(key.substring(LibraryRowKeys.label.length)).take(kLabelRowSorted))
              entry.key,
    };
  }

  /// Every title a row on Home is worked out from - or, of the rows in an
  /// order of their own, only what is [shown].
  Set<String> _onHome({bool shown = false}) {
    final book = ref.read(labelsProvider);
    final now = clock.now();
    final ids = <String>{};
    for (final label in [for (final id in ref.read(homeLabelIdsProvider)) ?book.label(id)]) {
      final row = LabelContents.of(book, label, state, now, limit: kLabelRowItems);
      ids
        ..addAll(row.items.map((item) => item.id))
        ..addAll((shown ? row.watched.take(kLabelRowRequest) : row.watched).map((item) => item.id))
        ..addAll(row.wanted);
      if (shown || label.homeSort == LabelSort.added || label.homeSort == LabelSort.daily) continue;
      ids.addAll(book.contents(label.id).take(kLabelRowSorted).map((entry) => entry.key));
    }
    return ids;
  }

  /// [items] are here already: the ones a label is given on a page that shows
  /// them, last session's from Home's snapshot. With [refresh] the server is
  /// asked for them as well, without anybody waiting for it.
  void seed(Iterable<ItemBaseModel> items, {bool refresh = false}) {
    final fresh = {
      for (final item in items)
        if (!state.items.containsKey(item.id)) item.id: item,
    };
    if (fresh.isEmpty) return;
    state = LabelItemsState(
      items: {...state.items, ...fresh},
      missing: state.missing.difference(fresh.keys.toSet()),
      failed: state.failed.difference(fresh.keys.toSet()),
    );
    if (!refresh) return;
    _queue.addAll(fresh.keys.where((id) => !_asked.contains(id)));
    _plan();
  }

  /// [trim], if this is still there: for a page that is going.
  void trimLater() {
    if (ref.mounted) trim();
  }

  /// Lets go of titles nobody shows, once there are many: a page of a large
  /// label has closed.
  void trim() {
    if (state.items.length <= _keep) return;
    final shown = {..._onHome(), ..._onPages()};
    state = LabelItemsState(
      items: {for (final id in shown) id: ?state.items[id]},
      missing: state.missing,
      failed: state.failed,
    );
    _said.removeWhere((id, _) => !shown.contains(id));
  }

  void _plan() {
    if (_planned || _queue.isEmpty) return;
    _planned = true;
    // After everything that is being built has asked.
    final epoch = _epoch;
    Timer.run(() {
      _planned = false;
      if (ref.mounted && epoch == _epoch) {
        _flush();
      } else if (ref.mounted) {
        _plan();
      }
    });
  }

  Future<void> _flush() async {
    final ids = _queue.toList();
    _queue.clear();
    if (ids.isEmpty) return;
    _asked.addAll(ids);
    final groups = [
      for (var start = 0; start < ids.length; start += perRequest)
        ids.sublist(start, math.min(start + perRequest, ids.length)),
    ];
    var next = 0;
    Future<void> work() async {
      while (next < groups.length) {
        await _fetch(groups[next++]);
      }
    }

    await Future.wait([for (var i = 0; i < math.min(_atOnce, groups.length); i++) work()]);
  }

  Future<void> _fetch(List<String> ids) async {
    final epoch = _epoch;
    final moment = _heard.now;
    bool current() => ref.mounted && epoch == _epoch;
    final settledOffline = ref.read(settledOfflineProvider);
    List<ItemBaseModel>? items;
    var sources = const <BaseItemDto>[];
    // Offline for a moment says nothing about what is on the server.
    if (settledOffline || !ref.read(offlineStateProvider)) {
      try {
        final response = await ref
            .read(jellyApiProvider)
            .itemsGet(ids: ids, fields: _fields, enableTotalRecordCount: false, limit: ids.length);
        if (response.isSuccessful) {
          items = response.body?.items;
          sources = response.body?.sources ?? const [];
        }
      } catch (_) {}
    }
    if (!current()) return;
    _asked.removeAll(ids);
    if (items == null) {
      state = LabelItemsState(
        items: state.items,
        missing: state.missing,
        // What is on screen stays there.
        failed: {...state.failed, ...ids.where((id) => !state.items.containsKey(id))},
      );
      return;
    }
    final asked = ids.toSet();
    final said = {for (final source in sources) source.id ?? '': source.hashCode};
    // The same again stays the one that is here, and is no news to anybody.
    ItemBaseModel newest(ItemBaseModel item) {
      final here = state.items[item.id];
      final same =
          here != null &&
          said[item.id] != null &&
          said[item.id] == _said[item.id] &&
          here.userData.played == item.userData.played &&
          here.userData.isFavourite == item.userData.isFavourite &&
          here.userData.progress == item.userData.progress;
      return same ? here : item;
    }

    final found = {
      for (final item in _heard.since(moment).over(items))
        if (asked.contains(item.id)) item.id: newest(item),
    };
    _said.addAll(said);
    final gone = asked.difference(found.keys.toSet());
    state = LabelItemsState(
      items: {
        for (final entry in state.items.entries)
          if (!gone.contains(entry.key)) entry.key: entry.value,
        ...found,
      },
      missing: {...state.missing.difference(found.keys.toSet()), ...gone},
      failed: state.failed.difference(asked),
    );
    if (settledOffline) return;
    final onHome = _onHome();
    final forHome = sources.where((source) => onHome.contains(source.id)).toList();
    if (forHome.isNotEmpty) {
      ref.read(homeSnapshotProvider)
        ..remember(forHome)
        ..scheduleWrite();
    }
    ref.read(labelsProvider.notifier).learnTitles({
      for (final source in sources)
        if (source.id case final id? when found.containsKey(id)) id: _title(source),
    });
    // In its own time: nobody waits for these.
    _searchForAll(gone, current).ignore();
  }

  Future<void> _searchForAll(Set<String> gone, bool Function() current) async {
    for (final id in gone) {
      if (!current()) return;
      await _searchFor(id, current);
    }
  }

  static LabelTitle _title(BaseItemDto source) => LabelTitle.of(
    name: source.name ?? '',
    year: source.productionYear,
    series: source.type == BaseItemKind.series,
    providerIds: source.providerIds,
  );

  /// Looks whether [id] is on the server under another id: a film whose file
  /// was replaced by a better one is a new film to Jellyfin. Only the same
  /// number in a film catalogue makes it the same one.
  Future<void> _searchFor(String id, bool Function() current) async {
    final title = ref.read(labelsProvider).titles[id];
    if (title == null || !title.known || title.name.isEmpty) return;
    if (_searched.length >= _searches || !_searched.add(id)) return;
    try {
      final response = await ref
          .read(jellyApiProvider)
          .itemsGet(
            searchTerm: title.name,
            recursive: true,
            includeItemTypes: [title.series ? BaseItemKind.series : BaseItemKind.movie],
            fields: _fields,
            limit: 20,
            enableTotalRecordCount: false,
          );
      final body = response.body;
      if (!current() || body == null) return;
      for (final source in body.sources) {
        final found = source.id;
        if (found == null || found == id || !title.same(_title(source))) continue;
        seed(body.items.where((item) => item.id == found));
        ref.read(labelsProvider.notifier).replaceItem(id, found);
        return;
      }
    } catch (_) {}
  }
}
