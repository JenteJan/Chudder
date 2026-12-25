import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/collections_provider.dart';
import 'package:chudder/providers/item_membership_provider.dart';

import 'details_other/fake_jelly_service.dart';

/// Which collections hold a film is looked up as its page opens. It used to be
/// a request per collection all at once, each answered in full, landing as
/// the page's poster settled.
void main() {
  late FakeJellyService service;
  late ProviderContainer container;
  late DateTime now;
  late MembershipCache cache;

  setUp(() {
    service = FakeJellyService();
    now = DateTime(2026, 11, 13, 12);
    container = fakeContainer(service, [
      membershipCacheProvider.overrideWith((ref) => MembershipCache(ref, now: () => now)),
    ]);
    cache = container.read(membershipCacheProvider);
  });

  tearDown(() => container.dispose());

  Iterable<FakeCall> children() => service.named('usersUserIdItemsGet').where((call) => call.arg<String>('parentId') != null);

  /// Answers the two listings with [boxSets] collections and no playlists.
  Future<void> answerListings(int boxSets) async {
    await settle();
    final listings = service.named('usersUserIdItemsGet').where((call) => call.arg<String>('parentId') == null).toList();
    for (final listing in listings) {
      if (listing.completer.isCompleted) continue;
      final kinds = listing.arg<List<BaseItemKind>>('includeItemTypes') ?? const [];
      listing.completer.complete(okResponse(BaseItemDtoQueryResult(items: [
        if (kinds.contains(BaseItemKind.boxset))
          for (var i = 0; i < boxSets; i++) BaseItemDto(id: 'set$i', name: 'Set $i', type: BaseItemKind.boxset),
      ])));
    }
    await settle();
  }

  Future<void> answerChildren() async {
    while (true) {
      final open = children().where((call) => !call.completer.isCompleted).toList();
      if (open.isEmpty) return;
      for (final call in open) {
        final id = call.arg<String>('parentId')!;
        call.completer.complete(okResponse(BaseItemDtoQueryResult(items: [
          if (id == 'set3') const BaseItemDto(id: 'film'),
        ])));
      }
      await settle();
      await settle();
    }
  }

  test('asks a few collections at a time, for their ids only', () async {
    final answer = cache.collectionsOf('film');
    await answerListings(20);

    expect(children(), hasLength(6));
    for (final call in children()) {
      expect(call.arg<bool>('enableImages'), isFalse);
      expect(call.arg<bool>('enableUserData'), isFalse);
      expect(call.arg<List<ItemFields>>('fields'), isEmpty);
    }
    await answerChildren();
    expect(children(), hasLength(20));
    expect((await answer).map((collection) => collection.id), ['set3']);
  });

  test('the lists of them are asked for by name only, and no further than the first too many', () async {
    final answer = cache.collectionsOf('film');
    await answerListings(MembershipCache.maxLookups + 1);
    expect(await answer, isEmpty);

    final listings = service.named('usersUserIdItemsGet').toList();
    expect(listings, hasLength(2));
    for (final listing in listings) {
      expect(listing.arg<int>('limit'), MembershipCache.maxLookups + 1);
      expect(listing.arg<bool>('enableImages'), isFalse);
      expect(listing.arg<bool>('enableUserData'), isFalse);
      expect(listing.arg<List<ItemFields>>('fields'), isEmpty);
    }
    expect(cache.knownCollectionsOf('film'), isNull, reason: 'too many to look in');
  });

  group('the collections dialog', () {
    Map<String, bool?> ticks() => {
          for (final entry in container.read(collectionsProvider).collections.entries) entry.key.id: entry.value,
        };

    test('takes what the page behind it looked up, and its refresh asks again', () async {
      final page = cache.collectionsOf('film');
      await answerListings(20);
      await answerChildren();
      await page;
      final asked = children().length;

      container.listen(collectionsProvider, (_, _) {});
      final dialog = container.read(collectionsProvider.notifier);
      final opened = dialog.setItems([fakeItem('film', BaseItemKind.movie)]);
      await answerListings(21);
      await answerChildren();
      await opened;
      expect(ticks(), {for (var i = 0; i < 21; i++) 'set$i': i == 3});
      expect(children().skip(asked).map((call) => call.arg<String>('parentId')), ['set20'], reason: 'made since');

      final again = dialog.setItems([fakeItem('film', BaseItemKind.movie)], refresh: true);
      await answerListings(21);
      await answerChildren();
      await again;
      expect(children().skip(asked), hasLength(22));
      expect(ticks()['set3'], isTrue);
    });

    test('looks for itself when nothing is known, and stops when it is closed', () async {
      final open = container.listen(collectionsProvider, (_, _) {});
      final dialog = container.read(collectionsProvider.notifier).setItems([fakeItem('film', BaseItemKind.movie)]);
      await answerListings(100);
      expect(children(), hasLength(6));
      open.close();
      await settle();
      await answerChildren();
      await dialog;
      expect(children(), hasLength(6));
    });
  });

  test('a page opened once the answer is old gets it at once, and the refresh happens behind it', () async {
    final first = cache.collectionsOf('film');
    await answerListings(4);
    await answerChildren();
    await first;
    final asked = service.calls.length;

    now = now.add(MembershipCache.maxAge + const Duration(minutes: 1));
    // Answered without anything coming back from the server.
    expect((await cache.collectionsOf('film')).map((collection) => collection.id), ['set3']);
    expect(service.calls.length, greaterThan(asked), reason: 'the refresh went out');
  });

  test('a change forgets the answer, and the next page waits for a new one', () async {
    final first = cache.collectionsOf('film');
    await answerListings(4);
    await answerChildren();
    await first;

    cache.invalidate();
    expect(cache.knownCollectionsOf('film'), isNull);
    var answered = false;
    final next = cache.collectionsOf('film').then((value) {
      answered = true;
      return value;
    });
    await settle();
    expect(answered, isFalse);
    await answerListings(4);
    await answerChildren();
    expect((await next).map((collection) => collection.id), ['set3']);
  });

  test('a collection that cannot be read is unknown, and the rest still answer', () async {
    Future<ItemMembership> ask(String itemId) async {
      final answer = cache.membershipOf(itemId);
      await answerListings(4);
      while (true) {
        final open = children().where((call) => !call.completer.isCompleted).toList();
        if (open.isEmpty) break;
        for (final call in open) {
          final id = call.arg<String>('parentId')!;
          if (id == 'set1') {
            call.completer.completeError(Exception('server error'));
          } else {
            call.completer.complete(okResponse(BaseItemDtoQueryResult(items: [
              if (id == 'set3') const BaseItemDto(id: 'film'),
            ])));
          }
        }
        await settle();
        await settle();
      }
      return answer;
    }

    // In a collection that was read: in one.
    expect((await ask('film')).inCollection, isTrue);
    // In none that were read, but one was not: unknown, not "in none".
    expect((await cache.membershipOf('other')).inCollection, isNull);
    expect((await cache.collectionsOf('film')).map((collection) => collection.id), ['set3']);
  });

  test('a changed collection is the only one read again', () async {
    final first = cache.collectionsOf('film');
    await answerListings(20);
    await answerChildren();
    await first;
    final asked = service.calls.length;

    final change = cache.collectionChanged('set1');
    // A page that opens meanwhile waits for it rather than showing the old.
    final next = cache.collectionsOf('film');
    await settle();
    expect(service.calls, hasLength(asked + 1));
    expect(service.calls.last.arg<String>('parentId'), 'set1');
    service.calls.last.completer.complete(
      okResponse(const BaseItemDtoQueryResult(items: [BaseItemDto(id: 'film')])),
    );
    expect(await change, {'film'});
    expect((await next).map((collection) => collection.id), unorderedEquals(['set1', 'set3']));
    expect(service.calls, hasLength(asked + 1));
  });
}
