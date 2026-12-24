import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/item_summary.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/library_index_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/user_provider.dart';

class _FakeJellyService implements JellyService {
  final asked = <Invocation>[];
  bool fails = false;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    asked.add(invocation);
    if (invocation.memberName == #itemSummariesGet) {
      if (fails) return Future<List<ItemSummary>>.error(StateError('out of reach'));
      return Future<List<ItemSummary>>.value(const [
        ItemSummary(id: '1', name: 'Inglourious Basterds', type: BaseItemKind.movie),
        ItemSummary(id: '2', name: '  ', type: BaseItemKind.movie),
        ItemSummary(id: '3', name: 'The Wire', type: BaseItemKind.series),
      ]);
    }
    return super.noSuchMethod(invocation);
  }
}

class _FakeJellyApi extends JellyApi {
  _FakeJellyApi(this.service);
  final JellyService service;
  @override
  JellyService build() => service;
}

AccountModel _account(String id, {String name = 'someone'}) => AccountModel(
  name: name,
  id: id,
  avatar: '',
  lastUsed: DateTime(2026),
  credentials: CredentialsModel(),
);

class _Account extends User {
  @override
  AccountModel? build() => _account('one');

  void become(String id, {String name = 'someone'}) => state = _account(id, name: name);
}

void main() {
  test('the fuzzy index is built from summaries, not from full items', () async {
    final service = _FakeJellyService();
    final container = ProviderContainer(overrides: [jellyApiProvider.overrideWith(() => _FakeJellyApi(service))]);
    addTearDown(container.dispose);

    final index = await container.read(libraryIndexProvider.future);

    expect(index.entries.map((entry) => entry.id), ['1', '3'], reason: 'a blank name cannot be matched');
    expect(index.bestMatches('inglorious'), ['1']);
    expect(service.asked.map((call) => call.memberName), [#itemSummariesGet]);
    expect(service.asked.single.namedArguments[#limit], 10000);
  });

  ProviderContainer containerFor(_FakeJellyService service) {
    final container = ProviderContainer(
      // As the app has it: nothing is tried again behind its back.
      retry: (_, _) => null,
      overrides: [
        jellyApiProvider.overrideWith(() => _FakeJellyApi(service)),
        userProvider.overrideWith(_Account.new),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('an index that could not be read is asked for again by the next search', () async {
    final service = _FakeJellyService()..fails = true;
    final container = containerFor(service);
    await expectLater(container.read(libraryIndexProvider.future), throwsStateError);
    await pumpEventQueue();

    service.fails = false;
    expect((await container.read(libraryIndexProvider.future)).entries, hasLength(2));
    expect(service.asked, hasLength(2));
  });

  test('another account has another index, and the same one keeps it', () async {
    final service = _FakeJellyService();
    final container = containerFor(service);
    await container.read(libraryIndexProvider.future);
    final account = container.read(userProvider.notifier) as _Account;

    account.become('one', name: 'renamed');
    await container.read(libraryIndexProvider.future);
    expect(service.asked, hasLength(1));

    account.become('two');
    await container.read(libraryIndexProvider.future);
    expect(service.asked, hasLength(2));
  });

  test('a large library is compared in an isolate, with the same answer', () async {
    final index = LibraryIndex([
      for (var i = 0; i < LibraryIndex.worthAnIsolate; i++) LibraryIndexEntry(id: '$i', name: 'Film number $i'),
      const LibraryIndexEntry(id: 'hit', name: 'Inglourious Basterds'),
    ]);
    expect(await index.closestTo('inglorious'), ['hit']);
    expect(await index.closestTo('nubmer', limit: 5), index.bestMatches('nubmer', limit: 5));
  });
}
