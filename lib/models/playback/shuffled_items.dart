import 'dart:math' as math;

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/util/list_extensions.dart';

/// One library, folder or playlist [ShuffledItems] deals from.
class ShuffleSource {
  ShuffleSource({required this.draw, required this.loadIds});

  /// [limit] of its items at random, in a new order at every call.
  final Future<List<ItemBaseModel>> Function(int limit) draw;

  /// The id of every item it holds.
  final Future<List<String>> Function() loadIds;

  bool _finished = false;

  /// Set once random draws bring mostly what was dealt before.
  bool _wantsIds = false;

  /// What was left when the ids were asked for, mixed, and how far into it
  /// the dealing is.
  List<String>? _rest;
  int _next = 0;
}

/// The items of one or more libraries mixed, a page at a time, each of them
/// once until there are none left.
///
/// The server deals a new random order at every request, so page two of it
/// holds part of page one again and never what fell in between. Here a page is
/// a fresh draw without what was dealt before, which starts at once and costs
/// the same in a library of any size. Once a draw brings mostly repeats a good
/// part of the library has been dealt, and the rest goes by its ids.
class ShuffledItems<T extends ItemBaseModel> {
  ShuffledItems({required this.sources, required this.loadByIds, math.Random? random})
      : _random = random ?? math.Random();

  final List<ShuffleSource> sources;

  /// The items for some ids, in any order; what is gone is left out.
  final Future<List<ItemBaseModel>> Function(List<String> ids) loadByIds;

  final math.Random _random;

  /// Everything a source answered with, also what is no [T].
  final _seen = <String>{};
  final _dealt = <T>[];
  Future<void> _dealing = Future.value();

  /// Whether nothing comes after the first [count] items.
  bool finishedAt(int count) => count >= _dealt.length && sources.every((source) => source._finished);

  /// The items from place [from] on, about [limit] of them. Empty only when
  /// there are no more. After a failure the same page can be asked for again.
  Future<List<T>> page(int from, int limit) {
    final page = _dealing.then((_) async {
      if (from < _dealt.length) return _dealt.skip(from).take(limit).toList();
      return _deal(limit);
    });
    _dealing = page.then<void>((_) {}, onError: (_) {});
    return page;
  }

  Future<List<T>> _deal(int limit) async {
    while (true) {
      final open = sources.where((source) => !source._finished).toList();
      if (open.isEmpty) return const [];
      final each = math.max(1, (limit / open.length).ceil());
      // Nothing is marked as dealt before every source has answered: a page
      // that failed is dealt again whole.
      final answers = await Future.wait(open.map((source) => _ask(source, each)));
      final items = <T>[];
      for (final (index, answer) in answers.indexed) {
        _take(open[index], answer, each, items);
      }
      if (items.isEmpty) continue;
      if (sources.length > 1) items.shuffle(_random);
      _dealt.addAll(items);
      return items;
    }
  }

  /// The next [limit] of [source]: a random draw, or [ids] of its rest.
  Future<({List<ItemBaseModel> items, List<String>? ids, int next})> _ask(ShuffleSource source, int limit) async {
    if (source._wantsIds && source._rest == null) {
      source._rest = (await source.loadIds()).where((id) => !_seen.contains(id)).toList()..shuffle(_random);
    }
    final rest = source._rest;
    if (rest == null) return (items: await source.draw(limit), ids: null, next: 0);
    final ids = <String>[];
    var next = source._next;
    while (next < rest.length && ids.length < limit) {
      final id = rest[next++];
      // Dealt since, from another library that holds it too.
      if (!_seen.contains(id)) ids.add(id);
    }
    return (items: ids.isEmpty ? const <ItemBaseModel>[] : await loadByIds(ids), ids: ids, next: next);
  }

  void _take(
    ShuffleSource source,
    ({List<ItemBaseModel> items, List<String>? ids, int next}) answer,
    int limit,
    List<T> into,
  ) {
    final found = answer.ids == null ? answer.items : answer.items.inOrderOf(answer.ids!);
    var fresh = 0;
    for (final item in found) {
      if (!_seen.add(item.id)) continue;
      fresh++;
      if (item is T) into.add(item);
    }
    if (answer.ids != null) {
      source._next = answer.next;
      source._finished = answer.next >= source._rest!.length;
    } else {
      // Fewer than asked for is all there is, and so is more: the downloads
      // answer whole when offline.
      source._finished = answer.items.length != limit;
      source._wantsIds = fresh * 2 <= answer.items.length;
    }
  }
}

extension on List<ItemBaseModel> {
  List<ItemBaseModel> inOrderOf(List<String> ids) {
    final byId = {for (final item in this) item.id: item};
    return ids.map((id) => byId[id]).nonNulls.toList();
  }
}

/// [ids] in requests of [perRequest], for [ShuffledItems.loadByIds].
Future<List<ItemBaseModel>> loadInGroups(
  List<String> ids,
  int perRequest,
  Future<List<ItemBaseModel>> Function(List<String> ids) load,
) async {
  final groups = [
    for (var at = 0; at < ids.length; at += perRequest) ids.sublist(at, math.min(at + perRequest, ids.length)),
  ];
  return [for (final items in await groups.mapConcurrent(3, load)) ...items];
}
