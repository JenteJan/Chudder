import 'dart:async';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/labels/label_book.dart';
import 'package:chudder/models/labels/label_contents.dart';
import 'package:chudder/models/labels/label_rule.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/home_snapshot_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/library_cache/library_cache.dart';
import 'package:chudder/providers/library_cache/library_entry.dart';
import 'package:chudder/providers/settled_offline_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/views_provider.dart';

/// What a label asks for: its filters, and its order for where the server
/// sends the titles a page at a time. A row goes by the first of them only.
typedef LabelQuery = ({LabelRule rule, LabelSort sort, bool row});

/// What [label] asks for with its filters [rule], for its row on Home or its
/// page.
LabelQuery labelQueryOf(MediaLabel label, LabelRule rule, {bool row = false}) =>
    (rule: rule, sort: row ? label.homeSort : label.sort, row: row);

/// The titles a label's filters let in.
///
/// From the libraries kept on this device, where those are there whole: at
/// once, and again when something in them changes. From the server where they
/// are not - in a browser, or before a library was opened for the first time.
final labelMatchesProvider = NotifierProvider.autoDispose.family<LabelMatcher, LabelMatches, LabelQuery>(
  LabelMatcher.new,
);

/// The libraries with films or shows in them.
final labelLibrariesProvider = Provider<List<ViewModel>>(
  (ref) => ref.watch(viewsProvider.select((views) => _Libraries(views.views.where((view) => holdsTitles(view.collectionType)).toList()))).views,
);

/// Whether a library of [type] has films or shows in it.
bool holdsTitles(CollectionType type) => switch (type) {
  CollectionType.movies || CollectionType.tvshows || CollectionType.folders => true,
  CollectionType.swaggerGeneratedUnknown || CollectionType.unknown => true,
  _ => false,
};

/// Equal while they are the same libraries: what is new in them is no news.
class _Libraries {
  const _Libraries(this.views);

  final List<ViewModel> views;

  @override
  bool operator ==(Object other) =>
      other is _Libraries &&
      const ListEquality<String>().equals(
        [for (final view in views) view.id],
        [for (final view in other.views) view.id],
      );

  @override
  int get hashCode => Object.hashAll([for (final view in views) view.id]);
}

/// The card of each title kept on the device, made once.
final Expando<ItemBaseModel> _cards = Expando();

/// [entry] of [list], as a label goes by it. Without holding on to the list:
/// it may have to make room for another library.
LabelFact labelFactOf(LibraryList list, LibraryEntry entry, Ref ref) {
  final user = entry.userData, ticks = entry.runTimeTicks;
  final terms = list.terms, serverId = list.serverId, libraryId = list.libraryId;
  return LabelFact(
    id: entry.id,
    source: entry,
    model: () =>
        _cards[entry] ??= ItemBaseModel.fromBaseDto(entry.toDto(terms, serverId: serverId, libraryId: libraryId), ref),
    name: entry.name,
    sortName: entry.nameKey.sortName,
    series: entry.type == 'Series',
    status: LabelFact.statusOf(entry.status),
    year: entry.year,
    runTime: ticks == null ? null : Duration(microseconds: ticks ~/ 10),
    score: entry.communityRating,
    critics: entry.criticRating,
    age: entry.officialRating,
    genres: entry.genres,
    studios: entry.studios,
    tags: entry.tags,
    favourite: user.favourite,
    played: user.played,
    started: user.positionTicks > 0 || (user.percentage ?? 0) > 0,
    lastPlayed: user.lastPlayed,
    added: entry.dateAdded,
  );
}

/// What a card and a rule need of a title from the server.
const labelTitleFields = [
  ItemFields.genres,
  ItemFields.tags,
  ItemFields.studios,
  ItemFields.datecreated,
  ItemFields.sortname,
  ItemFields.overview,
  ItemFields.parentid,
  ItemFields.primaryimageaspectratio,
];

class LabelMatcher extends Notifier<LabelMatches> {
  LabelMatcher(this.query);

  final LabelQuery query;

  /// How many titles the server sends at first - a row and the first screens
  /// of a page - and at a time after that.
  static const firstPage = 60;
  static const pageSize = 200;

  /// How many titles are asked for by name in one go.
  static const _named = 100;

  /// And at most when what is here is asked for again.
  static const _mostAgain = 1000;

  /// How long after something was watched the server is asked what that
  /// changed.
  static const _askAgain = Duration(seconds: 2);

  /// A library of thousands is gone through in goes of about this long, with
  /// room for a frame after each: whole it stood in the way for 30 to 80 ms a
  /// label on a television. Looked at every so many titles.
  static const _breath = Duration(milliseconds: 4);
  static const _pace = 250;

  /// How long changes are gathered for: a sync writes in several goes.
  static const _gather = Duration(milliseconds: 150);

  /// How long a label on Home that shows last time's titles leaves the
  /// libraries on the disk, for the app to start.
  static const startDelay = Duration(seconds: 2);

  /// How long is waited, as the app starts, to hear what that was.
  static const _hearDelay = Duration(milliseconds: 400);

  late bool Function(LabelFact title) _matches;

  /// The day [_matches] counts back from.
  String? _judged;

  bool get _asksLabels => query.rule.labels.isNotEmpty || query.rule.notLabels.isNotEmpty;

  void _judge() {
    final now = clock.now();
    _judged = labelDay(now);
    _matches = query.rule.matcherWith(inLabel: ref.read(labelsProvider).titlesIn, now: now);
  }

  /// "In the last week" is another week every day.
  void _countDays() {
    if (query.rule.days == null || _judged == labelDay(clock.now())) return;
    _judge();
    _kept.clear();
    _pages == null ? _changed() : _askSoon();
  }

  int _run = 0;
  bool _asleep = false;
  bool _stale = false;
  bool _staleThere = false;
  Timer? _first;
  Timer? _soon;
  Timer? _again;

  /// What the filters let in of each library on the device, and the libraries
  /// in which that has changed since.
  final Map<String, List<LabelFact>> _kept = {};
  final Set<String> _changedLibraries = {};

  /// One thing at a time: a page is not added to titles that are being asked
  /// for again.
  Future<void> _turn = Future.value();

  /// How far each library was read on the server; null while the device
  /// answers.
  Map<String?, ({int read, int total})>? _pages;
  Future<void>? _paging;

  @override
  LabelMatches build() {
    ref.watch(labelsOwnerProvider);
    ref.watch(settledOfflineProvider);
    final libraries = ref.watch(labelLibrariesProvider);
    _judge();
    // What is put in a label the filters ask about, or taken out of it.
    if (_asksLabels) {
      ref.listen(labelsProvider.select((book) => _Titles(book, [...query.rule.labels, ...query.rule.notLabels])), (_, _) {
        _judge();
        _kept.clear();
        if (_pages == null) return _changed();
        // What is here goes by it at once; what may come in is asked for.
        if (!state.loading) {
          final titles = state.titles.where(_matches).toList();
          final gone = state.titles.length - titles.length;
          _set(LabelMatches(titles: titles, more: state.more, failed: state.failed, total: state.total - gone));
        }
        _askSoon();
      });
    }
    _pages = null;
    _paging = null;
    _turn = Future.value();
    _kept.clear();
    _changedLibraries.clear();
    _run++;
    final ids = {for (final library in libraries) library.id};
    final changes = ref.read(libraryCacheProvider).changes.where(ids.contains).listen(_changed);
    listenToUserData(ref, _hear);
    // The connection was gone for a moment only.
    ref.listen(offlineStateProvider, (_, offline) {
      if (!offline && state.failed) _load(again: true);
    });
    // Nobody looks while a film plays over it: it is worked out once they do.
    ref.onCancel(() => _asleep = true);
    ref.onResume(() {
      _asleep = false;
      _countDays();
      if (_staleThere) _askSoon();
      if (_stale) _changed();
    });
    ref.onDispose(() {
      _run++;
      _first?.cancel();
      _soon?.cancel();
      _again?.cancel();
      changes.cancel();
    });
    _first?.cancel();
    final run = _run;
    void start(Duration wait) => _first = Timer(wait, () async {
      await _load();
      if (!_current(run)) return;
      // Brought up to date behind what is shown, and kept where it was not.
      for (final library in _wanted()) {
        ref.read(libraryCacheProvider).opened(library);
      }
    });
    if (ref.read(labelRememberedProvider) == null && _onHome) {
      start(_hearDelay);
      ref.listen(labelRememberedProvider, (was, now) {
        if (was != null || now == null || !(_first?.isActive ?? false)) return;
        _first?.cancel();
        start(_remembered.isEmpty ? Duration.zero : startDelay);
        // Shown from here on, before anything was looked up.
        if (_remembered.isNotEmpty) ref.notifyListeners();
      });
    } else {
      start(_remembered.isEmpty ? Duration.zero : startDelay);
    }
    return const LabelMatches(loading: true);
  }

  /// The labels with these filters that show what they showed last time.
  List<String> get _remembered {
    final rows = query.row ? ref.read(labelRememberedProvider) : null;
    if (rows == null || rows.isEmpty) return const [];
    return [
      for (final label in ref.read(labelsProvider).labels)
        if (label.rule == query.rule && rows.containsKey(label.id)) label.id,
    ];
  }

  /// Whether a row on Home shows this.
  bool get _onHome =>
      query.row &&
      ref
          .read(labelsProvider)
          .labels
          .any(
            (label) =>
                label.rule == query.rule &&
                label.homeSort == query.sort &&
                ref.read(homeLabelIdsProvider).contains(label.id),
          );

  /// The day the server drew this row at random.
  String? _drawn;

  /// Whether what the server drew stays for today: asked again it would draw
  /// others.
  bool get _stays =>
      _drawn == labelDay(clock.now()) && state.more && !state.failed && state.titles.length >= kLabelRowItems;

  bool _current(int run) => ref.mounted && run == _run;

  /// Runs [job] after what is under way, unless this starts over meanwhile.
  Future<void> _inTurn(Future<void> Function(int run) job) {
    final run = _run;
    return _turn = _turn.then((_) async {
      if (!_current(run)) return;
      try {
        await job(run);
      } catch (_) {
        if (!_current(run)) return;
        _set(LabelMatches(titles: state.titles, total: state.total, more: state.more, failed: true));
      }
    });
  }

  /// Something changed in [library] on the device.
  void _changed([String? library]) {
    if (library != null) _changedLibraries.add(library);
    _stale = true;
    if (_asleep || (_soon?.isActive ?? false)) return;
    _soon = Timer(_gather, _load);
  }

  /// What is in it may differ on the server from here on.
  void _askSoon() {
    _staleThere = true;
    if (_asleep || _stays || (_again?.isActive ?? false)) return;
    _again = Timer(_askAgain, () => _load(again: true));
  }

  /// Asks again, for a page pulled down.
  Future<void> refresh() {
    for (final library in _wanted()) {
      ref.read(libraryCacheProvider).opened(library, differs: true);
    }
    return _load(again: true);
  }

  /// Brought up to date with the rest of Home.
  Future<void> refreshRow() async {
    if (_first?.isActive ?? false) return;
    _countDays();
    if (_stays) return;
    if (_pages != null || state.failed) return _load(again: true);
    for (final library in _wanted()) {
      ref.read(libraryCacheProvider).opened(library);
    }
  }

  List<ViewModel> _wanted() {
    final only = query.rule.libraries;
    return [
      for (final library in ref.read(labelLibrariesProvider))
        if (only.isEmpty || only.contains(library.id)) library,
    ];
  }

  /// Works out what the filters let in. From the server only what was not
  /// asked yet, or, [again], as much as is here.
  Future<void> _load({bool again = false}) => _inTurn((run) async {
    _stale = false;
    if (again) _staleThere = false;
    final kept = await _fromDevice(run);
    if (!_current(run)) return;
    if (kept != null) {
      _pages = null;
      _set(LabelMatches(titles: kept, total: kept.length));
    } else if (again || _pages == null) {
      await _fromServer(run, _pages, again: true);
    }
  });

  /// What the libraries on the device say; null when one of them is not there
  /// whole. Only those with a change in them are gone through again.
  Future<List<LabelFact>?> _fromDevice(int run) async {
    final libraries = _wanted();
    if (libraries.isEmpty || ref.read(offlineStateProvider)) return null;
    final cache = ref.read(libraryCacheProvider);
    for (final library in libraries) {
      final id = library.id;
      if (!_changedLibraries.remove(id) && _kept.containsKey(id)) continue;
      final list = await cache.passList(library);
      if (!_current(run)) return null;
      if (list == null || !list.complete) {
        _kept.clear();
        return null;
      }
      final entries = list.entries;
      var titles = <LabelFact>[], fits = _matches;
      final busy = Stopwatch()..start();
      for (var i = 0; i < entries.length; i++) {
        if (i % _pace == _pace - 1 && busy.elapsed >= _breath) {
          await Future<void>.delayed(Duration.zero);
          if (!_current(run)) return null;
          busy.reset();
          if (!identical(fits, _matches)) {
            // Other filters by now: from the start.
            (titles, fits, i) = ([], _matches, 0);
          }
        }
        final entry = entries[i];
        if (entry.type != 'Movie' && entry.type != 'Series') continue;
        final fact = labelFactOf(list, entry, ref);
        if (fits(fact)) titles.add(fact);
      }
      _kept[id] = titles;
    }
    return _ofLibraries(libraries);
  }

  List<LabelFact> _ofLibraries(List<ViewModel> libraries) {
    if (libraries.length == 1) return _kept[libraries.single.id]!;
    final seen = <String>{};
    return [
      for (final library in libraries)
        for (final title in _kept[library.id] ?? const <LabelFact>[])
          if (seen.add(title.id)) title,
    ];
  }

  /// The next titles from the server, while there are more: until there are
  /// some, as it does not know every filter itself.
  Future<void> more() {
    if (!state.more) return Future.value();
    return _paging ??= _inTurn((run) async {
      final before = state.titles.length;
      while (_current(run) && _pages != null && state.more && state.titles.length <= before) {
        await _fromServer(run, _pages);
      }
    }).whenComplete(() => _paging = null);
  }

  /// All of them, for who goes by which titles are in it.
  Future<LabelMatches> whole() async {
    while (ref.mounted && (state.loading || (state.more && !state.failed))) {
      // Being looked up for the first time: nothing to go on from.
      if (state.loading || _pages == null) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      } else {
        await more();
      }
    }
    return state;
  }

  /// The titles after [pages], or the first ones; [again], as many as there
  /// are in [pages] now.
  Future<void> _fromServer(int run, Map<String?, ({int read, int total})>? pages, {bool again = false}) async {
    final rule = query.rule;
    if (!rule.understood) return _set(const LabelMatches());
    final libraries = rule.libraries.isEmpty ? const <String?>[null] : rule.libraries;
    // Offline for a moment says nothing about what is on the server.
    if (inOfflineBlip(ref)) throw StateError('no connection');
    final offline = ref.read(settledOfflineProvider);
    final now = DateTime.now().year;
    // The titles of a small label are asked for by name; those of a large one
    // are looked for among all that come.
    final named = offline || rule.labels.isEmpty
        ? null
        : {for (final label in rule.labels) ...ref.read(labelsProvider).titlesIn(label)}.toList();
    // Nor is a film ever still being made.
    if ((named != null && named.isEmpty) || (rule.status != null && rule.series == false)) {
      _pages = const {};
      return _set(const LabelMatches());
    }
    final ids = named != null && named.length <= _named ? named : null;
    final rest = rule
        .unasked(labelsAsked: ids != null)
        ?.matcherWith(inLabel: ref.read(labelsProvider).titlesIn, now: clock.now());
    final since = rule.days == null ? null : clock.now().subtract(Duration(days: rule.days!));
    final found = <LabelFact>[];
    final read = <String?, ({int read, int total})>{};
    await Future.wait([
      for (final library in libraries)
        () async {
          final page = again ? null : pages?[library];
          final limit = page == null ? (pages?[library]?.read ?? 0).clamp(firstPage, _mostAgain) : pageSize;
          if (page != null && page.read >= page.total) {
            read[library] = page;
            return;
          }
          final response = await ref
              .read(jellyApiProvider)
              .itemsGet(
                // Offline there are only the downloads, and no libraries.
                parentId: offline ? null : library,
                recursive: true,
                includeItemTypes: [
                  if (rule.series != true && rule.status == null) BaseItemKind.movie,
                  if (rule.series != false) BaseItemKind.series,
                ],
                genres: rule.genres.isEmpty ? null : rule.genres,
                tags: rule.tags.isEmpty ? null : rule.tags,
                studios: rule.studios.isEmpty ? null : rule.studios,
                officialRatings: rule.ages.isEmpty ? null : rule.ages,
                years: rule.years.isEmpty
                    ? null
                    : [
                        for (final (from, to) in rule.years)
                          for (var year = from ?? 1900; year <= (to ?? now + 1); year++) year,
                      ],
                seriesStatus: switch (rule.status) {
                  LabelRuleStatus.continuing => const [SeriesStatus.continuing],
                  LabelRuleStatus.ended => const [SeriesStatus.ended],
                  null => null,
                },
                ids: ids,
                minCommunityRating: rule.score,
                minCriticRating: rule.critics,
                isFavorite: rule.favourite ? true : null,
                filters: switch (rule.watched) {
                  LabelRuleWatched.unwatched => const [ItemFilter.isunplayed],
                  LabelRuleWatched.started => const [ItemFilter.isresumable],
                  LabelRuleWatched.watched => const [ItemFilter.isplayed],
                  null => null,
                },
                searchTerm: rule.text.isEmpty ? null : rule.text,
                sortBy: switch (since == null ? query.sort : LabelSort.added) {
                  LabelSort.name => const [ItemSortBy.sortname],
                  LabelSort.newest => const [ItemSortBy.productionyear, ItemSortBy.premieredate, ItemSortBy.sortname],
                  LabelSort.shortest => const [ItemSortBy.runtime, ItemSortBy.sortname],
                  LabelSort.rating => const [ItemSortBy.communityrating, ItemSortBy.sortname],
                  // A page of these would not go on where the last one ended.
                  LabelSort.daily when query.row => const [ItemSortBy.random],
                  LabelSort.added || LabelSort.daily => const [ItemSortBy.datecreated, ItemSortBy.sortname],
                },
                sortOrder: [
                  since == null && (query.sort == LabelSort.name || query.sort == LabelSort.shortest)
                      ? SortOrder.ascending
                      : SortOrder.descending,
                ],
                collapseBoxSetItems: false,
                fields: labelTitleFields,
                imageTypeLimit: 1,
                startIndex: page?.read ?? 0,
                limit: limit,
              );
          final body = response.bodyOrThrow;
          if (page == null && !offline && ref.mounted && _onHome) {
            ref.read(homeSnapshotProvider).remember(body.sources);
          }
          final titles = body.items.map(LabelFact.of);
          // The server knows no longest length, and the downloads know only
          // some of the filters.
          found.addAll(titles.where(offline ? _matches : rest ?? (_) => true));
          final got = (page?.read ?? 0) + body.items.length;
          // The newest come first: past the first one too old there are no more.
          final last = body.items.lastOrNull?.overview.dateAdded;
          final past = since != null && last != null && last.isBefore(since);
          final whole = offline || past || body.items.length < limit;
          read[library] = (read: got, total: whole ? got : (body.totalRecordCount ?? got));
        }(),
    ]);
    if (!_current(run)) return;
    final seen = <String>{};
    final titles = [
      for (final title in [if (!again) ...state.titles, ...found])
        if (seen.add(title.id)) title,
    ];
    _pages = read;
    if (query.row && query.sort == LabelSort.daily) _drawn = labelDay(clock.now());
    final total = read.values.fold(0, (sum, page) => sum + page.total);
    final more = read.values.any((page) => page.read < page.total);
    _set(LabelMatches(titles: titles, more: more, total: more && rest == null ? total : titles.length));
  }

  /// Something was watched or marked. The libraries in memory say so
  /// themselves; what came from the server, or from a library that had to make
  /// room, is brought up to date here.
  void _hear(UserDataUpdate update) {
    if (state.loading) return;
    final rule = query.rule;
    final byUser = rule.watched != null || rule.favourite;
    final known = {for (final title in state.titles) title.id};
    // One that is not in it may be from now on.
    final others = byUser && update.byId.keys.any((id) => !known.contains(id));
    List<LabelFact> heard(List<LabelFact> titles) {
      if (!titles.any((title) => update.byId.containsKey(title.id))) return titles;
      final now = <LabelFact>[];
      for (final title in titles) {
        final UserData? data = update.byId[title.id];
        final fact = data == null ? title : LabelFact.of(title.model().copyWith(userData: data));
        if (data == null || _matches(fact)) now.add(fact);
      }
      return now;
    }

    if (_pages == null) {
      final cache = ref.read(libraryCacheProvider);
      for (final MapEntry(key: library, value: titles) in _kept.entries.toList()) {
        if (cache.peekList(library) != null) continue;
        _kept[library] = heard(titles);
        if (others) _changed(library);
      }
      final libraries = _wanted();
      if (libraries.isEmpty || !libraries.every((library) => _kept.containsKey(library.id))) return;
      final titles = _ofLibraries(libraries);
      _set(LabelMatches(titles: titles, total: titles.length, failed: state.failed));
      return;
    }
    final titles = heard(state.titles);
    final gone = state.titles.length - titles.length;
    _set(LabelMatches(titles: titles, more: state.more, failed: state.failed, total: state.total - gone));
    // The server's pages have moved up, or have a title more.
    if (others || gone > 0) _askSoon();
  }

  void _set(LabelMatches next) {
    if (next == state) return;
    state = next;
    if (!next.loading && !next.failed) ref.read(labelRememberedProvider.notifier).forget(_remembered);
    if (_onHome) ref.read(homeSnapshotProvider).scheduleWrite();
  }
}

/// The titles each label with filters showed on Home last time, by label: for
/// its row until its filters have been worked out again. Null until Home has
/// looked.
final labelRememberedProvider = NotifierProvider<LabelRemembered, Map<String, List<String>>?>(LabelRemembered.new);

class LabelRemembered extends Notifier<Map<String, List<String>>?> {
  @override
  Map<String, List<String>>? build() {
    ref.watch(labelsOwnerProvider);
    return null;
  }

  void set(Map<String, List<String>> rows) => state = rows;

  void forget(List<String> labels) {
    final rows = state;
    if (labels.isEmpty || rows == null) return;
    state = {
      for (final MapEntry(key: label, value: row) in rows.entries)
        if (!labels.contains(label)) label: row,
    };
  }
}

/// The labels whose filters let one title in, by id. Nothing is looked up
/// while there is no label with filters.
final labelsByRuleProvider = FutureProvider.autoDispose.family<Set<String>, String>((ref, item) async {
  final rules = ref.watch(
    labelsProvider.select((book) => _Rules({for (final label in book.labels) label.id: ?label.rule})),
  );
  if (rules.byLabel.isEmpty) return const {};
  final asked = {for (final rule in rules.byLabel.values) ...rule.labels, for (final rule in rules.byLabel.values) ...rule.notLabels};
  if (asked.isNotEmpty) ref.watch(labelsProvider.select((book) => _Titles(book, asked.toList())));
  listenToUserData(ref, (update) {
    if (update.byId.containsKey(item)) ref.invalidateSelf();
  });
  final libraries = ref.watch(labelLibrariesProvider);
  final fact = await _factOf(ref, item, libraries);
  if (fact == null) return const {};
  final (title, library) = fact;
  return {
    for (final MapEntry(key: label, value: rule) in rules.byLabel.entries)
      if (rule.libraries.isEmpty || library == null || rule.libraries.contains(library))
        if (rule.matcherWith(inLabel: ref.read(labelsProvider).titlesIn, now: clock.now())(title)) label,
  };
});

/// What is known of [item], and the library it is in where that is known.
Future<(LabelFact, String?)?> _factOf(Ref ref, String item, List<ViewModel> libraries) async {
  final cache = ref.read(libraryCacheProvider);
  (LabelFact, String?)? kept() => switch (cache.entryFor(item)) {
    (final list, final entry) => (labelFactOf(list, entry, ref), list.libraryId),
    null => null,
  };
  if (kept() case final fact?) return fact;
  for (final library in libraries) {
    final list = await cache.passList(library);
    if (!ref.mounted) return null;
    if (list?[item] case final entry?) return (labelFactOf(list!, entry, ref), library.id);
  }
  final fact = await ref.read(_factsProvider).of(item);
  return fact == null ? null : (fact, null);
}

/// Titles asked of the server one by one, sent for together: a whole selection
/// is asked about at once.
final _factsProvider = Provider((ref) => _Facts(ref));

class _Facts {
  _Facts(this.ref);

  static const _perRequest = 100;

  final Ref ref;
  Map<String, Completer<LabelFact?>> _asked = {};

  Future<LabelFact?> of(String item) {
    if (_asked.isEmpty) Timer.run(_send);
    return (_asked[item] ??= Completer()).future;
  }

  Future<void> _send() async {
    final asked = _asked;
    _asked = {};
    for (final ids in asked.keys.slices(_perRequest)) {
      var found = const <String, LabelFact>{};
      try {
        final response = await ref
            .read(jellyApiProvider)
            .itemsGet(ids: ids, fields: labelTitleFields, enableTotalRecordCount: false, limit: ids.length);
        found = {for (final item in response.bodyOrThrow.items) item.id: LabelFact.of(item)};
      } catch (_) {}
      for (final id in ids) {
        asked[id]!.complete(found[id]);
      }
    }
  }
}

/// What was put in [labels] by hand; equal while that is the same.
class _Titles {
  _Titles(LabelBook book, List<String> labels) : _in = [for (final label in labels) book.titlesIn(label)];

  final List<Set<String>> _in;

  static const _equality = ListEquality<Set<String>>(SetEquality<String>());

  @override
  bool operator ==(Object other) => other is _Titles && _equality.equals(_in, other._in);

  @override
  int get hashCode => _equality.hash(_in);
}

class _Rules {
  const _Rules(this.byLabel);

  final Map<String, LabelRule> byLabel;

  @override
  bool operator ==(Object other) =>
      other is _Rules && const MapEquality<String, LabelRule>().equals(byLabel, other.byLabel);

  @override
  int get hashCode => const MapEquality<String, LabelRule>().hash(byLabel);
}

/// The genres the libraries have, by name, for choosing a label's filters.
final labelGenresProvider = FutureProvider.autoDispose<List<String>>((ref) async {
  final libraries = ref.watch(labelLibrariesProvider);
  final cache = ref.read(libraryCacheProvider);
  final genres = <String>{};
  for (final library in libraries) {
    final list = await cache.passList(library);
    if (!ref.mounted) return const [];
    if (list != null && list.complete) {
      for (final entry in list.entries) {
        genres.addAll(entry.genres);
      }
      continue;
    }
    try {
      final response = await ref.read(jellyApiProvider).genresGet(parentId: library.id);
      genres.addAll([for (final genre in response.body?.items ?? const <BaseItemDto>[]) ?genre.name]);
    } catch (_) {}
  }
  return genres.sortedBy((genre) => genre.toLowerCase());
});

/// The titles in any of [labels], by id: for a filter in a library. Null when
/// none of them is there any more, which is no filter. Fails when it cannot be
/// known: half of a label would look like all of it.
Future<Set<String>?> titlesInLabels(Ref ref, Iterable<String> labels) async {
  await ref.read(labelsProvider.notifier).loaded;
  Set<String>? found;
  for (final id in labels) {
    final book = ref.read(labelsProvider);
    final label = book.label(id);
    if (label == null) continue;
    final inside = <String>{for (final entry in book.contents(id)) entry.key};
    if (label.rule case final rule?) {
      final query = labelMatchesProvider(labelQueryOf(label, rule));
      // Held while it is read: nothing else may be showing this label.
      final hold = ref.listen(query, (_, _) {});
      try {
        final matches = await ref.read(query.notifier).whole();
        if (matches.failed) throw StateError('what is in a label could not be looked up');
        for (final title in matches.titles) {
          if (book.mark(id, title.id) == null) inside.add(title.id);
        }
      } finally {
        hold.close();
      }
    }
    (found ??= {}).addAll(inside);
  }
  return found;
}
