// Last session's favourites: read back in order, and only ever the account's
// own.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/providers/favourites_snapshot.dart';
import 'package:chudder/providers/home_snapshot_provider.dart';
import 'package:chudder/providers/user_provider.dart';

AccountModel _account(String id) => AccountModel(
      name: id,
      id: id,
      avatar: '',
      lastUsed: DateTime(2026),
      credentials: CredentialsModel(serverId: 'server', url: 'https://media.example.com', token: 'secret'),
    );

class _Accounts extends User {
  @override
  AccountModel? build() => _account('alex');
  void change(String id) => state = _account(id);
}

const _items = [
  BaseItemDto(id: 'b', name: 'B', type: BaseItemKind.movie, path: '/films/b.mkv'),
  BaseItemDto(id: 'a', name: 'A', type: BaseItemKind.series),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late ProviderContainer container;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('favourites_snapshot');
    container = ProviderContainer(overrides: [
      userProvider.overrideWith(_Accounts.new),
      homeSnapshotDirectoryProvider.overrideWithValue(Future.value(dir)),
    ]);
  });
  tearDown(() {
    container.dispose();
    dir.deleteSync(recursive: true);
  });

  FavouritesSnapshot snapshot() => container.read(favouritesSnapshotProvider);
  void signInAs(String id) => (container.read(userProvider.notifier) as _Accounts).change(id);
  Future<List<String>?> names() async => (await snapshot().read())?.map((item) => item.name).toList();
  final alex = homeSnapshotOwner(_account('alex'));

  test('comes back as it was written, without paths or tokens', () async {
    expect(await names(), isNull);
    await snapshot().write(alex, _items);
    expect(await names(), ['B', 'A']);
    final text = (dir.listSync().single as File).readAsStringSync();
    expect(text, isNot(contains('b.mkv')));
    expect(text, isNot(contains('secret')));
  });

  test('is not another account\'s, nor kept for one that signed in meanwhile', () async {
    await snapshot().write(alex, _items);
    signInAs('sam');
    expect(await names(), isNull);
    await snapshot().write(alex, const []);
    expect(dir.listSync(), hasLength(1));
    signInAs('alex');
    expect(await names(), ['B', 'A']);
  });

  test('goes when the account is signed out, and a damaged one is none', () async {
    await snapshot().write(alex, _items);
    (dir.listSync().single as File).writeAsStringSync('{"schema":1,');
    expect(await names(), isNull);
    await snapshot().forget(_account('alex'));
    expect(dir.listSync(), isEmpty);
  });
}
