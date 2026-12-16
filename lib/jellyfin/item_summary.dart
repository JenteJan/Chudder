import 'dart:convert';
import 'dart:typed_data';

import 'package:chudder/jellyfin/jellyfin_json_converter.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';

/// An item as a whole-library load needs it: which one, what it is called,
/// and what kind of thing it is.
///
/// Those loads - every id a Random order deals from, every title the fuzzy
/// search compares against - are thousands of items without a limit. Turned
/// into full models, with images and user data and all, they kept the UI
/// thread busy for tens of milliseconds for three fields each.
class ItemSummary {
  const ItemSummary({required this.id, required this.name, this.type, this.favourite = false});

  factory ItemSummary.fromDto(BaseItemDto item) => ItemSummary(
    id: item.id ?? '',
    name: item.name ?? '',
    type: item.type,
    favourite: item.userData?.isFavorite ?? false,
  );

  factory ItemSummary.fromModel(ItemBaseModel item) =>
      ItemSummary(id: item.id, name: item.name, type: item.jellyType, favourite: item.userData.isFavourite);

  final String id;
  final String name;
  final BaseItemKind? type;

  /// Marked a favourite - known only where the load asked for user data.
  final bool favourite;

  /// What [ItemBaseModel.type] says of the model the same item becomes.
  FladderItemType get fladderType => switch (type) {
    BaseItemKind.photo => FladderItemType.photo,
    BaseItemKind.video => FladderItemType.video,
    BaseItemKind.photoalbum => FladderItemType.photoAlbum,
    BaseItemKind.folder || BaseItemKind.collectionfolder || BaseItemKind.aggregatefolder => FladderItemType.folder,
    BaseItemKind.episode => FladderItemType.episode,
    BaseItemKind.movie => FladderItemType.movie,
    BaseItemKind.series => FladderItemType.series,
    BaseItemKind.person => FladderItemType.person,
    BaseItemKind.season => FladderItemType.season,
    BaseItemKind.boxset => FladderItemType.boxset,
    BaseItemKind.book => FladderItemType.book,
    BaseItemKind.playlist => FladderItemType.playlist,
    BaseItemKind.musicalbum => FladderItemType.musicAlbum,
    BaseItemKind.musicartist => FladderItemType.musicArtist,
    BaseItemKind.audio => FladderItemType.audio,
    _ => FladderItemType.baseType,
  };

  @override
  bool operator ==(Object other) =>
      other is ItemSummary && other.id == id && other.name == name && other.type == type && other.favourite == favourite;

  @override
  int get hashCode => Object.hash(id, name, type, favourite);

  @override
  String toString() => 'ItemSummary($id, $name, $type${favourite ? ', favourite' : ''})';
}

/// The summaries in an `/Items` response body, read straight from its bytes.
///
/// Meant to run on a background isolate: it touches nothing but its argument,
/// so none of the generated client - whose decoder registry starts out empty
/// in a fresh isolate - is needed there. Items without an id are left out.
List<ItemSummary> parseItemSummaries(Uint8List bytes) {
  Object? decoded;
  try {
    decoded = utf8JsonDecoder.convert(bytes);
  } on FormatException {
    // Not valid UTF-8: as much of it as reads.
    decoded = json.decode(utf8.decode(bytes, allowMalformed: true));
  }
  final items = decoded is Map ? decoded['Items'] : null;
  if (items is! List) return const [];
  final summaries = <ItemSummary>[];
  for (final item in items) {
    if (item is! Map) continue;
    final id = item['Id'];
    if (id is! String || id.isEmpty) continue;
    final name = item['Name'];
    final userData = item['UserData'];
    summaries.add(
      ItemSummary(
        id: id,
        name: name is String ? name : '',
        type: baseItemKindNullableFromJson(item['Type']),
        favourite: userData is Map && userData['IsFavorite'] == true,
      ),
    );
  }
  return summaries;
}
