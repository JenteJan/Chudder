// The titles in labels: asked for once and together, kept when the server is
// silent, never taken out of a label because it did not know them, and shown
// in the label's own order.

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
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/labels/label_items_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/labels/labels_storage.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/settled_offline_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/user_provider.dart';

class _Library {
  final Map<String, BaseItemDto> films = {};
  final List<List<String>> asked = [];
  final List<String> searched = [];
  bool down = false;
  int atOnce = 0, mostAtOnce = 0;

  void add(int from, int to, {bool played = false}) {
    for (var i = from; i < to; i++) {
      films['f$i'] = film('f$i', played: played, year: 1900 + i % 100, minutes: 200 - i % 150);
    }
  }
}

BaseItemDto film(String id, {String? name, bool played = false, int year = 2000, int minutes = 90, String? tmdb}) =>
    BaseItemDto(
      id: id,
      name: name ?? 'Film $id',
      type: BaseItemKind.movie,
      productionYear: year,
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
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName != #itemsGet) return super.noSuchMethod(invocation);
    final ids = invocation.namedArguments[#ids] as List<String>?;
    return _answer(ids, invocation.namedArguments[#searchTerm] as String?);
  }

  Future<chopper.Response<ServerQueryResult>> _answer(List<String>? ids, String? search) async {
    ids != null ? library.asked.add(ids) : library.searched.add(search!);
    library.mostAtOnce = library.mostAtOnce > ++library.atOnce ? library.mostAtOnce : library.atOnce;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    library.atOnce--;
    if (library.down) throw Exception('no answer');
    final found = ids != null
        ? [for (final id in ids) ?library.films[id]]
        : library.films.values.where((film) => film.name == search).toList();
    return chopper.Response(
      http.Response('', 200),
      ServerQueryResult(items: [for (final item in found) ItemBaseModel.fromBaseDto(item, ref)], sources: found),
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

  test('without labels nothing is asked of the server', () async {
    container.listen(homeLabelsProvider, (_, _) {});
    await settle();
    expect(library.asked, isEmpty);
    expect(container.read(homeLabelsProvider), const HomeLabels([], settled: true));
  });

  test('every row on Home goes in one request, each title once', () async {
    library.add(0, 20);
    final other = labels.create('Samen');
    labels.setItems(kWatchLaterId, ['f1', 'f2', 'f3'], inside: true);
    labels.setItems(other, ['f2', 'f3', 'f4'], inside: true);
    container.listen(homeLabelsProvider, (_, _) {});
    await settle();
    expect(library.asked, hasLength(1));
    expect(library.asked.single.toSet(), {'f1', 'f2', 'f3', 'f4'});
    expect(library.asked.single, hasLength(4));
    expect(container.read(homeLabelsProvider).ids, containsAll([kWatchLaterId, other]));
    expect(container.read(homeLabelsProvider).settled, isTrue);
  });

  test('a tap changes the row of its label and no other', () async {
    library.add(0, 20);
    final other = labels.create('Samen');
    labels.setItems(kWatchLaterId, ['f1'], inside: true);
    labels.setItems(other, ['f2'], inside: true);
    var home = 0, mine = 0, theirs = 0;
    container.listen(homeLabelsProvider, (_, _) => home++);
    container.listen(labelContentsProvider(row(kWatchLaterId)), (_, _) => mine++);
    container.listen(labelContentsProvider(row(other)), (_, _) => theirs++);
    await settle();
    home = mine = theirs = 0;
    pool.seed([ItemBaseModel.fromBaseDto(library.films['f5']!, container.read(_refProvider))]);
    final requests = library.asked.length;
    labels.setItems(kWatchLaterId, ['f5'], inside: true);
    expect(ids(row(kWatchLaterId)), ['f5', 'f1'], reason: 'the same moment');
    await settle();
    expect((home, theirs), (0, 0));
    expect(mine, 1);
    expect(library.asked.length, requests, reason: 'the card was here already');
  });

  test('a large label comes in requests of a hundred, three at a time', () async {
    library.add(0, 1000);
    labels.setItems(kWatchLaterId, [for (var i = 0; i < 1000; i++) 'f$i'], inside: true);
    container.listen(labelContentsProvider(whole(kWatchLaterId)), (_, _) {});
    await settle(300);
    expect(library.asked, hasLength(10));
    expect(library.asked.expand((ids) => ids).toSet(), hasLength(1000));
    expect(library.mostAtOnce, 3);
    expect(contents(whole(kWatchLaterId)).items, hasLength(1000));
    expect(contents(whole(kWatchLaterId)).complete, isTrue);
  });

  test('a row asks for what it shows, and goes on past what has been watched', () async {
    library
      ..add(0, 400)
      ..add(400, 500, played: true);
    labels.setItems(kWatchLaterId, [for (var i = 0; i < 400; i++) 'f$i'], inside: true);
    container.listen(labelContentsProvider(row(kWatchLaterId)), (_, _) {});
    await settle();
    expect(library.asked, hasLength(1));
    expect(library.asked.single, hasLength(kLabelRowRequest));
    expect(contents(row(kWatchLaterId)).items, hasLength(kLabelRowItems));
    expect(contents(row(kWatchLaterId)).more, isTrue);

    labels.setItems(kWatchLaterId, [for (var i = 400; i < 500; i++) 'f$i'], inside: true);
    await settle(150);
    expect(contents(row(kWatchLaterId)).items, hasLength(kLabelRowItems));
    expect(contents(row(kWatchLaterId)).items.every((item) => !item.userData.played), isTrue);
    expect(library.asked.length, lessThan(6));
  });

  test('watched leaves Watch later in the same moment, and stays in others', () async {
    library.add(0, 3);
    final other = labels.create('Samen');
    labels.setItems(kWatchLaterId, ['f0', 'f1'], inside: true);
    labels.setItems(other, ['f0', 'f1'], inside: true);
    container.listen(labelContentsProvider(whole(kWatchLaterId)), (_, _) {});
    container.listen(labelContentsProvider(whole(other)), (_, _) {});
    await settle();
    container.read(userDataUpdatesProvider.notifier).note('f0', UserData(played: true, lastPlayed: DateTime.now()));
    expect(ids(whole(kWatchLaterId)), ['f1']);
    expect(contents(whole(kWatchLaterId)).watched.single.id, 'f0');
    expect(ids(whole(other)), hasLength(2));
  });

  test('put in though already watched, it stays until watched once more', () async {
    library.films['f0'] = film('f0', played: true);
    labels.setItems(kWatchLaterId, ['f0'], inside: true, seen: {'f0'});
    container.listen(labelContentsProvider(whole(kWatchLaterId)), (_, _) {});
    await settle();
    expect(ids(whole(kWatchLaterId)), ['f0']);
    container
        .read(userDataUpdatesProvider.notifier)
        .note('f0', UserData(played: true, lastPlayed: DateTime.now().add(const Duration(hours: 2))));
    expect(ids(whole(kWatchLaterId)), isEmpty);
  });

  test('no answer: what is there stays, the rest can be asked again', () async {
    library.add(0, 4);
    labels.setItems(kWatchLaterId, ['f0', 'f1'], inside: true);
    container.listen(labelContentsProvider(whole(kWatchLaterId)), (_, _) {});
    await settle();
    library.down = true;
    await pool.refresh(['f0', 'f1']);
    labels.setItems(kWatchLaterId, ['f2'], inside: true);
    await settle();
    expect(ids(whole(kWatchLaterId)).toSet(), {'f0', 'f1'});
    expect(contents(whole(kWatchLaterId)).failed, isTrue);
    final asked = library.asked.length;
    await settle();
    expect(library.asked.length, asked, reason: 'not over and over');
    library.down = false;
    pool.retry();
    await settle();
    expect(ids(whole(kWatchLaterId)), hasLength(3));
    expect(contents(whole(kWatchLaterId)).failed, isFalse);
  });

  test('a connection that was gone for a moment asks again by itself', () async {
    library.add(0, 2);
    final net = container.read(connectivityStatusProvider.notifier) as _Net;
    net.set(ConnectionState.offline);
    labels.setItems(kWatchLaterId, ['f0'], inside: true);
    container.listen(labelContentsProvider(whole(kWatchLaterId)), (_, _) {});
    await settle();
    expect(library.asked, isEmpty);
    expect(contents(whole(kWatchLaterId)).failed, isTrue);
    net.set(ConnectionState.wifi);
    await settle();
    expect(ids(whole(kWatchLaterId)), ['f0']);
  });

  test('a title the server does not have stays in the label, out of sight', () async {
    library.add(0, 1);
    labels.setItems(kWatchLaterId, ['f0', 'gone'], inside: true);
    container.listen(labelContentsProvider(whole(kWatchLaterId)), (_, _) {});
    await settle();
    expect(ids(whole(kWatchLaterId)), ['f0']);
    expect(contents(whole(kWatchLaterId)).complete, isTrue);
    expect(container.read(labelsProvider).contains(kWatchLaterId, 'gone'), isTrue);
    expect(library.searched, isEmpty, reason: 'nothing is known to look for');
  });

  test('a film back under another id is found by its catalogue number, a namesake is not', () async {
    library.films['old'] = film('old', name: 'Dune', tmdb: '438631');
    labels.setItems(kWatchLaterId, ['old'], inside: true);
    container.listen(labelContentsProvider(whole(kWatchLaterId)), (_, _) {});
    await settle();
    library.films
      ..remove('old')
      ..['other'] = film('other', name: 'Dune', tmdb: '841')
      ..['new'] = film('new', name: 'Dune', tmdb: '438631');
    await pool.refresh(['old']);
    await settle();
    expect(library.searched, ['Dune']);
    expect(ids(whole(kWatchLaterId)), ['new']);
    expect(container.read(labelsProvider).contains(kWatchLaterId, 'old'), isFalse);
  });

  test('the orders, and a day has one of its own', () async {
    library.films
      ..['a'] = film('a', name: 'Zee', year: 1990, minutes: 50)
      ..['b'] = film('b', name: 'aap', year: 2020, minutes: 150)
      ..['c'] = film('c', name: 'Maan', year: 2005, minutes: 0);
    labels.setItems(kWatchLaterId, ['a', 'b', 'c'], inside: true);
    container.listen(labelContentsProvider(whole(kWatchLaterId)), (_, _) {});
    await settle();
    List<String> by(LabelSort sort) {
      labels.setSort(kWatchLaterId, sort);
      return ids(whole(kWatchLaterId));
    }

    expect(by(LabelSort.name), ['b', 'c', 'a']);
    expect(by(LabelSort.newest), ['b', 'c', 'a']);
    expect(by(LabelSort.shortest), ['a', 'b', 'c'], reason: 'an unknown length goes last');
    final today = by(LabelSort.daily);
    expect(today.toSet(), {'a', 'b', 'c'});
    LabelContents on(DateTime day) => LabelContents.of(
      container.read(labelsProvider),
      contents(whole(kWatchLaterId)).label,
      container.read(labelItemsProvider),
      day,
    );
    final orders = {for (var day = 1; day < 15; day++) on(DateTime(2026, 5, day)).items.map((item) => item.id).join()};
    expect(orders.length, greaterThan(2));
    expect(on(DateTime(2026, 5, 1, 9)), on(DateTime(2026, 5, 1, 23)));
  });

  test('closing a large label lets go of what no row shows', () async {
    library.add(0, 600);
    labels.setItems(kWatchLaterId, [for (var i = 0; i < 600; i++) 'f$i'], inside: true);
    container.listen(homeLabelsProvider, (_, _) {});
    final page = container.listen(labelContentsProvider(whole(kWatchLaterId)), (_, _) {});
    await settle(200);
    expect(container.read(labelItemsProvider).items, hasLength(600));
    page.close();
    await container.pump();
    pool.trim();
    await settle();
    expect(container.read(labelItemsProvider).items.length, lessThan(100));
    expect(contents(row(kWatchLaterId)).items, hasLength(kLabelRowItems));
  });

  test('what the server says anew of a title is seen, and the same again is no news', () async {
    library.add(0, 3);
    final mine = labels.create('Samen');
    labels.setItems(mine, ['f1', 'f2'], inside: true);
    var told = 0;
    container.listen(labelContentsProvider(row(mine)), (_, _) => told++);
    await settle();
    told = 0;
    await pool.refresh(['f1', 'f2']);
    await settle();
    expect(told, 0);
    library.films['f1'] = film('f1', played: true);
    await pool.refresh(['f1', 'f2']);
    await settle();
    expect(told, 1);
    expect(contents(row(mine)).items.firstWhere((item) => item.id == 'f1').userData.played, isTrue);
  });

  test('a server that fails is not asked for the whole of a large label', () async {
    library.add(0, 1000);
    library.down = true;
    labels.setItems(kWatchLaterId, [for (var i = 0; i < 1000; i++) 'f$i'], inside: true);
    container.listen(homeLabelsProvider, (_, _) {});
    await settle(200);
    expect(library.asked, hasLength(1));
    expect(container.read(homeLabelsProvider).settled, isTrue);
  });

  test('a row in an order of its own is fetched once, a daily one only as far as it shows', () async {
    library.add(0, 600);
    final byName = labels.create('Op naam', sort: LabelSort.name);
    labels.setItems(byName, [for (var i = 0; i < 600; i++) 'f$i'], inside: true);
    container.listen(homeLabelsProvider, (_, _) {});
    await settle(300);
    expect(library.asked, hasLength(5));
    pool.trim();
    await settle(100);
    expect(library.asked, hasLength(5), reason: 'nothing it needs was let go of');
    await pool.refreshHome();
    expect(library.asked, hasLength(6), reason: 'only what is on screen again');

    library.asked.clear();
    labels.setSort(byName, LabelSort.daily);
    final fresh = labels.create('Vandaag', sort: LabelSort.daily);
    library.add(600, 1200);
    labels.setItems(fresh, [for (var i = 600; i < 1200; i++) 'f$i'], inside: true);
    await settle(300);
    expect(library.asked, hasLength(1));
    expect(ids(row(fresh)), hasLength(kLabelRowItems));
    container.listen(labelContentsProvider(whole(fresh)), (_, _) {});
    await settle(300);
    expect(ids(whole(fresh)).take(kLabelRowItems), ids(row(fresh)), reason: 'the row is the top of the page');
  });
}

final _refProvider = Provider((ref) => ref);
