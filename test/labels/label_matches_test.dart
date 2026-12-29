// The titles a label's filters let in, as the server sends them: a page at a
// time, none skipped, brought up to date, and nothing taken for all there is
// while the server is silent.

import 'dart:async';

import 'package:chopper/chopper.dart' as chopper;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/labels/label_contents.dart';
import 'package:chudder/models/labels/label_rule.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/labels/label_items_provider.dart';
import 'package:chudder/providers/labels/label_matches_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/labels/labels_storage.dart';
import 'package:chudder/providers/library_cache/library_cache.dart';
import 'package:chudder/providers/library_cache/library_entry.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/settled_offline_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/user_provider.dart';

class _Library {
  final Map<String, BaseItemDto> films = {};
  final List<List<String>> asked = [];

  /// Where each page of titles that was asked for starts, and its size.
  final List<(int, int)> pages = [];
  final List<ItemSortBy> sorts = [];
  bool down = false;

  void add(int from, int to, {bool played = false, int minutes = 90, DateTime? added}) {
    for (var i = from; i < to; i++) {
      films['f$i'] = film('f$i', played: played, minutes: minutes, added: added);
    }
  }
}

BaseItemDto film(String id, {String? name, bool played = false, int year = 2000, int minutes = 90, String? tmdb, DateTime? added}) =>
    BaseItemDto(
      id: id,
      name: name ?? 'Film $id',
      type: BaseItemKind.movie,
      productionYear: year,
      dateCreated: added,
      runTimeTicks: minutes * 60 * 10000000,
      providerIds: {'Tmdb': ?tmdb},
      userData: UserItemDataDto(played: played, key: id, itemId: id),
    );

class _Service extends Fake implements JellyService {
  _Service(this.ref, this.library);
  @override
  final Ref ref;
  final _Library library;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      invocation.memberName == #itemsGet ? _answer(invocation.namedArguments) : super.noSuchMethod(invocation);

  Future<chopper.Response<ServerQueryResult>> _answer(Map<Symbol, dynamic> asked) async {
    final ids = asked[#ids] as List<String>?;
    if (ids != null) library.asked.add(ids);
    final start = asked[#startIndex] as int? ?? 0, limit = asked[#limit] as int;
    if (ids == null) {
      library.pages.add((start, limit));
      library.sorts.add((asked[#sortBy] as List<ItemSortBy>).first);
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
    if (library.down) throw Exception('no answer');
    final filters = asked[#filters] as List<ItemFilter>? ?? const [];
    final all = [
      for (final film in ids == null ? library.films.values : ids.map((id) => library.films[id]).nonNulls)
        if (!filters.contains(ItemFilter.isunplayed) || film.userData?.played != true)
          if (!filters.contains(ItemFilter.isplayed) || film.userData?.played == true) film,
    ];
    final page = all.skip(start).take(limit).toList();
    return chopper.Response(
      http.Response('', 200),
      ServerQueryResult(
        items: [for (final item in page) ItemBaseModel.fromBaseDto(item, ref)],
        sources: page,
        totalRecordCount: all.length,
      ),
    );
  }
}

class _Api extends JellyApi {
  _Api(this.library);
  final _Library library;
  @override
  JellyService build() => _Service(ref, library);
}

class _User extends User {
  @override
  AccountModel? build() => AccountModel(
    name: 'me',
    id: 'me',
    avatar: '',
    lastUsed: DateTime(2026),
    credentials: CredentialsModel(serverId: 'server'),
  );
}

class _Net extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.wifi;
  void set(ConnectionState now) => state = now;
}

class _Settled extends SettledOffline {
  @override
  bool build() => false;
}

class _NoRemote implements LabelsRemote {
  @override
  Future<Map<String, Object?>?> read() async => null;
  @override
  Future<bool> write(Map<String, String> stored) async => false;
}

class _NoStorage implements LabelsStorage {
  @override
  Future<Map<String, Object?>?> read(String owner) async => null;
  @override
  Future<void> write(String owner, Map<String, String> stored) async {}
  @override
  Future<void> delete(String owner) async {}
  @override
  Future<void> setAside(String owner) async {}
}

/// A library of thousands kept whole on the device.
class _Kept extends Fake implements LibraryList {
  _Kept(int count) : entries = [for (var i = 0; i < count; i++) _entry(i)];
  static final _terms = LibraryTerms();
  static LibraryEntry _entry(int i, {int? year}) => LibraryEntry.fromServer({
    'Id': 'k$i',
    'Name': 'Film $i',
    'Type': 'Movie',
    'ProductionYear': year ?? 1950 + i % 70,
  }, _terms);
  @override
  final List<LibraryEntry> entries;
  @override
  bool get complete => true;
  @override
  LibraryTerms get terms => _terms;
  @override
  String? get serverId => 'server';
  @override
  String get libraryId => 'films';
}

class _Cache extends Fake implements LibraryCache {
  _Cache(this.list);
  _Kept list;
  final told = StreamController<String>.broadcast();
  @override
  Stream<String> get changes => told.stream;
  @override
  Future<LibraryList?> passList(ViewModel view) async => list;
  @override
  void opened(ViewModel view, {bool differs = false}) {}
}

late _Library library; // ignore: library_private_types_in_public_api
late ProviderContainer container;

LabelsNotifier get labels => container.read(labelsProvider.notifier);
LabelItems get pool => container.read(labelItemsProvider.notifier);
Future<void> settle([int ms = 60]) => Future<void>.delayed(Duration(milliseconds: ms));

LabelView whole(String id) => (id: id, row: false);
LabelView row(String id) => (id: id, row: true);
LabelContents contents(LabelView view) => container.read(labelContentsProvider(view))!;
List<String> ids(LabelView view) => contents(view).items.map((item) => item.id).toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    library = _Library();
    container = ProviderContainer(
      overrides: [
        userProvider.overrideWith(_User.new),
        connectivityStatusProvider.overrideWith(_Net.new),
        settledOfflineProvider.overrideWith(_Settled.new),
        labelsRemoteProvider.overrideWithValue(_NoRemote()),
        labelsStorageProvider.overrideWithValue(_NoStorage()),
        jellyApiProvider.overrideWith(() => _Api(library)),
      ],
    );
    addTearDown(container.dispose);
    container.listen(labelsProvider, (_, _) {});
  });

  final unwatched = LabelRule().withWatched(LabelRuleWatched.unwatched);
  LabelMatches matches(String id) =>
      container.read(labelMatchesProvider(labelQueryOf(labels.state.label(id)!, labels.state.label(id)!.rule!)));
  LabelMatcher matcher(String id) => container.read(
    labelMatchesProvider(labelQueryOf(labels.state.label(id)!, labels.state.label(id)!.rule!)).notifier,
  );
  void hear(String id, UserData data) => container.read(userDataUpdatesProvider.notifier).note(id, data);
  void nowPlayed(String id) {
    library.films[id] = film(id, played: true);
    hear(id, const UserData(played: true));
  }

  Future<String> shown({LabelRule? rule}) async {
    final id = labels.create('Mooi', rule: rule ?? unwatched);
    container.listen(labelContentsProvider(whole(id)), (_, _) {});
    // Home is waited for a moment, for what it showed last time.
    await settle(500);
    return id;
  }

  test('a page at a time, and none skipped when titles went out meanwhile', () async {
    library.add(0, 500);
    final id = await shown();
    expect(library.pages, [(0, LabelMatcher.firstPage)]);
    expect(matches(id).total, 500);
    for (var i = 0; i < 5; i++) {
      nowPlayed('f$i');
    }
    await settle();
    expect(matches(id).titles, hasLength(LabelMatcher.firstPage - 5));
    // The server is asked again before anything is added.
    await settle(2200);
    final all = await matcher(id).whole();
    expect({for (final title in all.titles) title.id}, {for (var i = 5; i < 500; i++) 'f$i'});
  });

  test('one that starts to fit comes in', () async {
    library
      ..add(0, 10)
      ..add(10, 12, played: true);
    final id = await shown(rule: LabelRule().withWatched(LabelRuleWatched.watched));
    expect(matches(id).titles, hasLength(2));
    nowPlayed('f3');
    await settle(2200);
    expect({for (final title in matches(id).titles) title.id}, {'f3', 'f10', 'f11'});
  });

  test('what the server does not know is looked for until some is found', () async {
    library
      ..add(0, 700, minutes: 120)
      ..add(700, 710, minutes: 50);
    final id = await shown(rule: LabelRule().withMinutes(60));
    expect(matches(id).titles, isEmpty);
    expect(matches(id).more, isTrue);
    await matcher(id).more();
    expect(matches(id).titles, hasLength(10));
    expect(matches(id).more, isFalse);
  });

  test('in another label: asked for by name, and what comes in there comes in here', () async {
    library.add(0, 400);
    final kids = labels.create('Kinderen');
    labels.setItems(kids, ['f1', 'f2'], inside: true);
    final id = await shown(rule: LabelRule().withLabels([kids]));
    expect(ids(whole(id)).toSet(), {'f1', 'f2'});
    expect(library.pages, isEmpty, reason: 'only those are asked for');
    labels.setItems(kids, ['f3'], inside: true);
    await settle(2200);
    expect(ids(whole(id)).toSet(), {'f1', 'f2', 'f3'});
    labels.setItems(kids, ['f1', 'f2', 'f3'], inside: false);
    await settle(2200);
    expect(matches(id).titles, isEmpty);
    expect(matches(id).loading, isFalse);
  });

  test('not in another label', () async {
    library.add(0, 10);
    final kids = labels.create('Kinderen');
    labels.setItems(kids, ['f1'], inside: true);
    final id = await shown(rule: LabelRule().withNotLabels([kids]));
    expect(matches(id).titles, hasLength(9));
    labels.setItems(kids, ['f2'], inside: true);
    await settle(2200);
    expect(ids(whole(id)), isNot(contains('f2')));
  });

  test('added lately: the newest first, and no further than the first too old', () async {
    final now = DateTime.now();
    library
      ..add(0, 3, added: now.subtract(const Duration(days: 2)))
      ..add(3, 900, added: now.subtract(const Duration(days: 60)));
    final id = await shown(rule: LabelRule().withDays(7));
    expect(library.sorts.first, ItemSortBy.datecreated);
    expect(matches(id).titles, hasLength(3));
    expect(matches(id).more, isFalse);
    expect(library.pages, hasLength(1));
  });

  test('turned off, all of it stays, also what no longer fits', () async {
    library.add(0, 300);
    final id = await shown();
    final all = await matcher(id).whole();
    labels.stopFilling(id, unwatched, [for (final title in all.titles) title.id]);
    nowPlayed('f1');
    await settle();
    expect(labels.state.contents(id), hasLength(300));
    labels.setRule(id, unwatched);
    expect(labels.state.contents(id), isEmpty);
    await settle(500);
    expect(matches(id).titles.map((title) => title.id), isNot(contains('f1')));
  });

  test('emptied, and put back', () {
    labels.setItems(kWatchLaterId, ['f1', 'f2'], inside: true);
    final undo = labels.empty(kWatchLaterId);
    expect(labels.state.contents(kWatchLaterId), isEmpty);
    expect(labels.state.takenOut(kWatchLaterId), isEmpty, reason: 'filters may let them in later');
    undo();
    expect(labels.state.contents(kWatchLaterId), hasLength(2));
  });

  test('no answer is told, and asked again once there is a connection', () async {
    library
      ..add(0, 100)
      ..down = true;
    final id = await shown();
    expect(contents(whole(id)).failed, isTrue);
    expect(contents(whole(id)).loading, isFalse);
    await expectLater(titlesInLabels(container.read(_refProvider), [id]), throwsStateError);
    library.down = false;
    final net = container.read(connectivityStatusProvider.notifier) as _Net;
    net.set(ConnectionState.offline);
    await settle(20);
    net.set(ConnectionState.wifi);
    await settle();
    expect(contents(whole(id)).failed, isFalse);
    expect(await titlesInLabels(container.read(_refProvider), [id]), hasLength(100));
  });

  test('gone for a moment as it is looked up: not taken for all there is', () async {
    library.add(0, 100);
    final net = container.read(connectivityStatusProvider.notifier) as _Net;
    net.set(ConnectionState.offline);
    final id = await shown();
    expect(library.pages, isEmpty);
    expect(contents(whole(id)).failed, isTrue);
    net.set(ConnectionState.wifi);
    await settle();
    expect(contents(whole(id)).marked, 100);
  });

  test('Home brings its rows with filters up to date too', () async {
    library.add(0, 5);
    final id = await shown();
    library.add(5, 8);
    container.listen(labelContentsProvider(row(id)), (_, _) {});
    await settle(500);
    library.add(8, 10);
    await pool.refreshHome();
    await settle();
    expect(contents(row(id)).marked, 10);
    expect(library.pages.last, (0, LabelMatcher.firstPage));
  });

  test('on Home at random, the same all day, until another order is chosen', () async {
    library.add(0, 500);
    final id = labels.create('Mooi', rule: unwatched);
    expect(labels.state.label(id)!.homeSort, LabelSort.daily);
    expect(labels.state.label(id)!.sort, LabelSort.added, reason: 'its page has an order of its own');
    container.listen(labelContentsProvider(row(id)), (_, _) {});
    await settle(500);
    expect(library.sorts, [ItemSortBy.random]);
    final drawn = ids(row(id));
    expect(drawn, hasLength(kLabelRowItems));
    await pool.refreshHome();
    await settle();
    expect(library.sorts, hasLength(1), reason: 'the server would draw others');
    expect(ids(row(id)), drawn);

    labels.setHomeSort(id, LabelSort.name);
    await settle(500);
    expect(library.sorts.last, ItemSortBy.sortname);
    expect(labels.state.label(id)!.sort, LabelSort.added);
    labels.setRule(id, null);
    expect(labels.state.label(id)!.homeSort, LabelSort.added, reason: 'filled by hand it goes by its page');
  });

  test('taken out and put back, the filters decide again', () async {
    library.add(0, 5);
    final id = await shown();
    labels.setItems(id, ['f1'], inside: false)();
    expect(ids(whole(id)), contains('f1'));
    nowPlayed('f1');
    await settle();
    expect(ids(whole(id)), isNot(contains('f1')), reason: 'it was never put in by hand');
  });

  test('a row asks for no more of what was put in by hand than it shows', () async {
    library.add(0, 2000);
    final id = labels.create('Veel', rule: LabelRule().withWatched(LabelRuleWatched.watched));
    labels.setItems(id, [for (var i = 0; i < 2000; i++) 'f$i'], inside: true);
    container.listen(labelContentsProvider(row(id)), (_, _) {});
    await settle(200);
    expect(contents(row(id)).items, hasLength(kLabelRowItems));
    expect(contents(row(id)).marked, 2000);
    expect(library.asked, hasLength(1));
  });

  test('a whole selection is asked about in a few requests', () async {
    library.add(0, 300);
    final id = labels.create('Mooi', rule: unwatched);
    for (var i = 0; i < 300; i++) {
      container.listen(labelsOfItemProvider('f$i'), (_, _) {});
    }
    await Future.wait([for (var i = 0; i < 300; i++) container.read(labelsByRuleProvider('f$i').future)]);
    await settle(0);
    expect(library.asked, hasLength(3));
    expect(container.read(labelsOfItemProvider('f299')).single.id, id);
  });

  test('a library of thousands on the device leaves room for a frame, and hears what changes meanwhile', () async {
    final cache = _Cache(_Kept(20000));
    addTearDown(cache.told.close);
    final films = ViewModel(
      name: 'Films',
      id: 'films',
      serverId: 'server',
      dateCreated: DateTime(2020),
      canDelete: false,
      canDownload: false,
      parentId: '',
      collectionType: CollectionType.movies,
      playAccess: PlayAccess.full,
      recentlyAdded: const [],
      childCount: 0,
      imageData: null,
      path: null,
    );
    container = ProviderContainer(
      overrides: [
        userProvider.overrideWith(_User.new),
        connectivityStatusProvider.overrideWith(_Net.new),
        settledOfflineProvider.overrideWith(_Settled.new),
        labelsRemoteProvider.overrideWithValue(_NoRemote()),
        labelsStorageProvider.overrideWithValue(_NoStorage()),
        jellyApiProvider.overrideWith(() => _Api(library)),
        libraryCacheProvider.overrideWithValue(cache),
        labelLibrariesProvider.overrideWithValue([films]),
      ],
    );
    addTearDown(container.dispose);
    container.listen(labelsProvider, (_, _) {});
    final id = labels.create('Oud', rule: LabelRule({'z': 1959}));
    container.listen(labelContentsProvider(whole(id)), (_, _) {});
    // How often others had their turn before it was all worked out.
    var turns = 0;
    while (matches(id).loading && turns < 100000) {
      await Future<void>.delayed(Duration.zero);
      turns++;
    }
    expect(library.pages, isEmpty, reason: 'the device answers');
    expect(turns, greaterThan(2));
    expect(matches(id).titles, hasLength([for (final film in cache.list.entries) if (film.year! <= 1959) film].length));

    // Other films while it is gone through once more.
    cache.told.add('films');
    await settle(160);
    cache.list = _Kept(500);
    cache.told.add('films');
    await settle(900);
    expect(matches(id).titles, hasLength([for (final film in cache.list.entries) if (film.year! <= 1959) film].length));
  });
}

final _refProvider = Provider((ref) => ref);
