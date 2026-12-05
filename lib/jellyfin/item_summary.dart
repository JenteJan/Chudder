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
  const ItemSummary({required this.id, required this.name, this.type});

  factory ItemSummary.fromDto(BaseItemDto item) =>
      ItemSummary(id: item.id ?? '', name: item.name ?? '', type: item.type);

  factory ItemSummary.fromModel(ItemBaseModel item) => ItemSummary(id: item.id, name: item.name, type: item.jellyType);

  final String id;
  final String name;
  final BaseItemKind? type;

  @override
  bool operator ==(Object other) => other is ItemSummary && other.id == id && other.name == name && other.type == type;

  @override
  int get hashCode => Object.hash(id, name, type);

  @override
  String toString() => 'ItemSummary($id, $name, $type)';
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
    summaries.add(
      ItemSummary(id: id, name: name is String ? name : '', type: baseItemKindNullableFromJson(item['Type'])),
    );
  }
  return summaries;
}
