// An item picked out of a provider with watchEveryCopy rebuilds for a new
// copy of the same item - which a plain select does not, items comparing by
// id - and still not for a write that leaves the item alone.

import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/providers/every_copy.dart';

ItemBaseModel _film({bool played = false}) => ItemBaseModel(
  name: 'Film',
  id: 'film',
  overview: const OverviewModel(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: UserData(played: played),
  canDownload: null,
  canDelete: null,
  jellyType: null,
);

/// What plays, as the playback model holds it: no == of its own.
class _Playing {
  _Playing(this.item, this.tick);

  final ItemBaseModel item;
  final int tick;
}

final _playing = StateProvider<_Playing>((ref) => _Playing(_film(), 0));

void main() {
  testWidgets(
    'a new copy of the item rebuilds, a write that keeps it does not',
    (tester) async {
      final seen = <bool>[];
      final plain = <bool>[];
      await tester.pumpWidget(
        ProviderScope(
          child: Column(
            children: [
              Consumer(
                builder: (context, ref, _) {
                  seen.add(
                    ref
                        .watchEveryCopy(_playing, (value) => value.item)
                        .userData
                        .played,
                  );
                  return const SizedBox();
                },
              ),
              Consumer(
                builder: (context, ref, _) {
                  plain.add(
                    ref
                        .watch(_playing.select((value) => value.item))
                        .userData
                        .played,
                  );
                  return const SizedBox();
                },
              ),
            ],
          ),
        ),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(Column)),
      );
      final notifier = container.read(_playing.notifier);

      notifier.state = _Playing(_film(played: true), 0);
      await tester.pump();
      expect(seen, [false, true]);
      expect(plain, [
        false,
      ], reason: 'what a plain select does: the copy is the same film');

      notifier.state = _Playing(notifier.state.item, 1);
      await tester.pump();
      expect(seen, [false, true], reason: 'the same item again is no change');
    },
  );
}
