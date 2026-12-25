import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/providers/items/collection_details_provider.dart';

import 'fake_jelly_service.dart';

void main() {
  late FakeJellyService service;
  late ProviderContainer container;

  setUp(() {
    service = FakeJellyService();
    container = fakeContainer(service);
  });

  tearDown(() => container.dispose());

  test('a collection\'s entries come without their cast, which fills in from its own request', () async {
    final provider = collectionDetailsProvider('boxset');
    container.listen(provider, (_, _) {});

    final done = container.read(provider.notifier).fetch(null);
    await settle();

    final queries = service.named('itemsGet').toList();
    expect(queries, hasLength(2));
    final children = queries.firstWhere((call) => !call.arg<List<ItemFields>>('fields')!.contains(ItemFields.people));
    final cast = queries.firstWhere((call) => call.arg<List<ItemFields>>('fields')!.contains(ItemFields.people));
    expect(children.arg<List<ItemFields>>('fields'), contains(ItemFields.providerids));
    // The similar row does not wait for the entries either.
    expect(service.named('itemsItemIdSimilarGet'), hasLength(1));

    ItemBaseModel withCast(String id, List<String> people) => fakeItem(id, BaseItemKind.movie).copyWith(
          overview: OverviewModel(people: [for (final person in people) Person(id: person, name: person)]),
        );

    service.itemGet().completer.complete(okResponse(fakeItem('boxset', BaseItemKind.boxset)));
    children.completer.complete(queryResult([fakeItem('a', BaseItemKind.movie), fakeItem('b', BaseItemKind.movie)]));
    await settle();
    expect(container.read(provider).children.map((e) => e.id), ['a', 'b']);
    expect(container.read(provider).loading, isFalse);
    expect(container.read(provider).recurringCast, isEmpty);

    cast.completer.complete(queryResult([
      withCast('a', ['star', 'one-off']),
      withCast('b', ['star']),
    ]));
    service
        .named('itemsItemIdSimilarGet')
        .first
        .completer
        .complete(okResponse(const BaseItemDtoQueryResult(items: [])));
    await settle();
    // Empty for the boxset, so the newest entry is asked instead.
    final fallback = service.named('itemsItemIdSimilarGet').last;
    expect(fallback.arg<String>('itemId'), 'b');
    fallback.completer.complete(okResponse(const BaseItemDtoQueryResult(items: [])));
    await done;

    final details = container.read(provider);
    expect(details.recurringCast.map((e) => e.id), ['star']);
    expect(details.children.first.overview.people.map((e) => e.id), ['star', 'one-off']);
    // Still the same kind of item, for the page they open.
    expect(details.children.first.type, FladderItemType.movie);
  });

  test('a refresh asks for the cast again only for an entry it does not know', () async {
    final provider = collectionDetailsProvider('boxset');
    container.listen(provider, (_, _) {});

    bool asksCast(FakeCall call) => call.arg<List<ItemFields>>('fields')!.contains(ItemFields.people);

    /// Fetches with [ids] in the collection; how often the cast was asked for.
    Future<int> fetch(List<String> ids) async {
      service.calls.clear();
      final done = container.read(provider.notifier).fetch(null);
      final answered = <FakeCall>{};
      for (var i = 0; i < 6; i++) {
        await settle();
        for (final call in service.calls.toList()) {
          if (!answered.add(call)) continue;
          switch (call.member) {
            case 'itemsGet':
              call.completer.complete(
                queryResult([
                  for (final id in ids)
                    asksCast(call)
                        ? fakeItem(id, BaseItemKind.movie).copyWith(
                            overview: OverviewModel(people: [Person(id: 'star', name: 'star')]),
                          )
                        : fakeItem(id, BaseItemKind.movie),
                ]),
              );
            case 'itemsItemIdSimilarGet':
              call.completer.complete(okResponse(const BaseItemDtoQueryResult(items: [])));
            default:
              call.completer.complete(okResponse(fakeItem(call.arg<String>('itemId')!, BaseItemKind.boxset)));
          }
        }
      }
      await done;
      expect(container.read(provider).recurringCast.map((e) => e.id), ['star']);
      return service.named('itemsGet').where(asksCast).length;
    }

    expect(await fetch(['a', 'b']), 1);
    expect(await fetch(['a', 'b']), 0);
    expect(await fetch(['a', 'b', 'c']), 1);
    expect(container.read(provider).children.last.overview.people, isNotEmpty);
  });
}
