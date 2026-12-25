// A library's groups are made once for the titles it shows, not on every build.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/screens/library_search/widgets/library_views.dart';

void main() {
  test('made again only for other titles or another way of grouping', () {
    final films = [
      for (final id in ['a', 'b', 'c'])
        ItemBaseModel.fromBaseDto(BaseItemDto(id: id, name: id, type: BaseItemKind.movie), null),
    ];
    final groups = LibraryGroups();
    var made = 0;
    Map<String, List<ItemBaseModel>> ask(List<ItemBaseModel> items, {Object by = 'genres'}) => groups.of(items, by, () {
      made++;
      return {'all': items};
    });

    final first = ask(films);
    expect(ask(films), same(first));
    expect(ask(films.toList()), same(first), reason: 'the same titles in a new list');
    expect(made, 1);

    ask(films, by: 'tags');
    expect(made, 2);
    ask(films.take(2).toList(), by: 'tags');
    expect(made, 3);
    final marked = [films.first.copyWith(name: 'z'), films[1]];
    expect(ask(marked, by: 'tags')['all'], same(marked));
    expect(made, 4);
  });
}
