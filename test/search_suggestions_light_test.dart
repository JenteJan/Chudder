// Search suggestions rank names first and fetch only the winners whole. The
// ranking they come out of must be the one whole items got: the same ids in
// the same order, for any pool.

import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/item_summary.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/person_model.dart';
import 'package:chudder/util/search_relevance.dart';

/// The ranking as it was before it read candidates, kept here as the
/// reference: whole models, compared field by field.
List<ItemBaseModel> _rankedBefore(List<ItemBaseModel> items, String query) {
  final trimmed = query.trim().toLowerCase();
  if (trimmed.isEmpty || items.length < 2) return items;
  final wordBreak = RegExp(r"[\s\-:_/\()\[\]{}.,!?'’–—]+");
  int nameTier(String name) {
    final value = name.trim().toLowerCase();
    if (value == trimmed) return 0;
    if (value.startsWith(trimmed)) return 1;
    if (value.split(wordBreak).any((word) => word.startsWith(trimmed))) return 2;
    if (value.contains(trimmed)) return 3;
    return 4;
  }

  int typeTier(ItemBaseModel item) {
    if (item.isStudio) return 2;
    return switch (item.type) {
      FladderItemType.movie || FladderItemType.series => 0,
      FladderItemType.boxset || FladderItemType.playlist || FladderItemType.book => 1,
      FladderItemType.person || FladderItemType.musicArtist => 2,
      FladderItemType.musicAlbum || FladderItemType.photoAlbum || FladderItemType.tvchannel => 3,
      FladderItemType.season => 4,
      FladderItemType.episode || FladderItemType.audio || FladderItemType.musicVideo => 5,
      _ => 6,
    };
  }

  int appearances(ItemBaseModel item) => item is PersonModel ? item.libraryItemCount : 0;

  return items.sorted((a, b) {
    final aName = nameTier(a.name);
    final bName = nameTier(b.name);
    final visible = (aName == 4 ? 1 : 0).compareTo(bName == 4 ? 1 : 0);
    if (visible != 0) return visible;
    final type = typeTier(a).compareTo(typeTier(b));
    if (type != 0) return type;
    final name = aName.compareTo(bName);
    if (name != 0) return name;
    final byAppearances = appearances(b).compareTo(appearances(a));
    if (byAppearances != 0) return byAppearances;
    if (a.userData.isFavourite != b.userData.isFavourite) return a.userData.isFavourite ? -1 : 1;
    final byLength = a.name.length.compareTo(b.name.length);
    if (byLength != 0) return byLength;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
}

const _kinds = [
  BaseItemKind.movie,
  BaseItemKind.series,
  BaseItemKind.episode,
  BaseItemKind.season,
  BaseItemKind.boxset,
  BaseItemKind.book,
  BaseItemKind.playlist,
  BaseItemKind.musicalbum,
  BaseItemKind.musicartist,
  BaseItemKind.audio,
  BaseItemKind.studio,
  BaseItemKind.tvchannel,
  BaseItemKind.folder,
  BaseItemKind.photo,
  BaseItemKind.video,
  BaseItemKind.musicvideo,
];

const _words = ['the', 'alien', 'aliens', 'jack', 'night', 'star', 'wars', 'a', 'jackal', 'stargate', 'jo', 'man'];

void main() {
  test('a summary says the same kind the whole model does, for every kind there is', () {
    var checked = 0;
    for (final kind in BaseItemKind.values) {
      final dto = BaseItemDto(id: 'x', name: 'n', type: kind);
      final ItemBaseModel model;
      try {
        model = ItemBaseModel.fromBaseDto(dto, null);
      } catch (_) {
        continue; // A kind no list can hold without a ref.
      }
      final summary = ItemSummary.fromDto(dto);
      expect(summary.fladderType, model.type, reason: '$kind');
      expect(summary.type == BaseItemKind.studio, model.isStudio, reason: '$kind');
      checked++;
    }
    expect(checked, greaterThan(30));
  });

  test('names ranked come out in the order whole items did', () {
    final random = Random(7);
    for (var round = 0; round < 200; round++) {
      final query = ['a', 'jack', 'star', 'al', 'the', 'jo', 'night'][round % 7];
      final names = <String>{};
      while (names.length < 40 + random.nextInt(120)) {
        final words = List.generate(1 + random.nextInt(3), (_) => _words[random.nextInt(_words.length)]);
        names.add(random.nextBool() ? words.join(' ') : words.join(': '));
      }
      final dtos = [
        for (final (i, name) in names.indexed)
          BaseItemDto(
            id: 'id$i',
            name: name,
            type: _kinds[random.nextInt(_kinds.length)],
            userData: UserItemDataDto(isFavorite: random.nextInt(5) == 0),
          ),
      ];
      final models = [for (final dto in dtos) ItemBaseModel.fromBaseDto(dto, null)];
      final before = _rankedBefore(models, query).map((item) => item.id).toList();

      final summaries = [for (final dto in dtos) ItemSummary.fromDto(dto)];
      final after = rankBySearch(summaries, query, SearchCandidate.ofSummary).map((item) => item.id).toList();
      expect(after, before, reason: 'round $round, "$query"');
      expect(models.rankedFor(query).map((item) => item.id).toList(), before, reason: 'round $round, models');
    }
  });

  test('favourites survive the trip through the bytes a pool comes in', () {
    final bytes = Uint8List.fromList(
      '{"Items":[{"Id":"a","Name":"A","Type":"Movie","UserData":{"IsFavorite":true}},{"Id":"b","Name":"B"}]}'.codeUnits,
    );
    expect(parseItemSummaries(bytes), const [
      ItemSummary(id: 'a', name: 'A', type: BaseItemKind.movie, favourite: true),
      ItemSummary(id: 'b', name: 'B'),
    ]);
  });
}
