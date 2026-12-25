// A card asks for what its page needs while the selection is still on it. With
// an arrow key held down that was a request for every card passed.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/providers/items/item_prefetch_provider.dart';
import 'package:chudder/providers/items/person_details_prefetch_provider.dart';
import 'package:chudder/screens/shared/media/people_row.dart';

import 'dpad/dpad_walk.dart';

class _Prefetch extends PersonDetailsPrefetch {
  _Prefetch(super.ref);

  final asked = <String>[];

  @override
  void prefetch(String? id) => asked.add(id!);
}

void main() {
  testWidgets('held down, the arrow key asks only for the card it stops on', (tester) async {
    late _Prefetch prefetch;
    await pumpDpad(
      tester,
      overrides: [personDetailsPrefetchProvider.overrideWith((ref) => prefetch = _Prefetch(ref))],
      child: PeopleRow(
        contentPadding: EdgeInsets.zero,
        people: [for (var i = 0; i < 6; i++) Person(id: 'person $i', name: 'Person $i')],
      ),
    );
    ProviderScope.containerOf(tester.element(find.byType(PeopleRow))).read(personDetailsPrefetchProvider);
    final cards = tester.widgetList<PersonAvatar>(find.byType(PersonAvatar)).toList();
    for (final card in cards.take(4)) {
      card.onFocusChanged!(true);
      await tester.pump(const Duration(milliseconds: 80));
      card.onFocusChanged!(false);
    }
    expect(prefetch.asked, isEmpty);
    await tester.pump(ItemPrefetch.restBeforeFetch);
    expect(prefetch.asked, ['person 3']);

    // A pointer asks at once.
    cards.first.onHover!(true);
    expect(prefetch.asked.last, 'person 0');
  });
}
