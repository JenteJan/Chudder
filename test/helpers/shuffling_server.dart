import 'dart:math';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/jellyfin/item_summary.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/service_provider.dart';

final _refProvider = Provider<Ref>((ref) => ref);

/// Libraries of items behind the item requests, as the server answers them:
/// asked for a random order, it deals a new one at every request.
class ShufflingServer implements JellyService {
  ShufflingServer(this.random, Map<String, List<BaseItemDto>> libraries) : _dtos = libraries;

  final Random random;
  final Map<String, List<BaseItemDto>> _dtos;
  late final container = ProviderContainer(overrides: [jellyApiProvider.overrideWith(() => _Api(this))]);
  late final Map<String, List<ItemBaseModel>> libraries = {
    for (final MapEntry(:key, :value) in _dtos.entries)
      key: [for (final dto in value) ItemBaseModel.fromBaseDto(dto, container.read(_refProvider))],
  };

  /// How likely a request is to fail.
  double failing = 0;

  /// The arguments of every request for items, and of every one for ids alone.
  final asked = <Map<Symbol, dynamic>>[];
  final askedForIds = <Map<Symbol, dynamic>>[];

  void _mayFail() {
    if (random.nextDouble() < failing) throw Exception('connection lost');
  }

  Response<ServerQueryResult> _page(List<ItemBaseModel> all, Map<Symbol, dynamic> args) {
    final from = args[#startIndex] as int? ?? 0;
    final limit = args[#limit] as int? ?? all.length;
    return Response(
      http.Response('', 200),
      ServerQueryResult(items: all.skip(from).take(limit).toList(), totalRecordCount: all.length),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final args = invocation.namedArguments;
    switch (invocation.memberName) {
      case #itemsGet:
        asked.add(args);
        return Future(() {
          _mayFail();
          if (args[#ids] case final List<String> ids) {
            // In an order of its own.
            final found = libraries.values.expand((items) => items).where((item) => ids.contains(item.id));
            return _page({for (final item in found) item.id: item}.values.toList()..shuffle(random), const {});
          }
          final all = [...libraries[args[#parentId]]!];
          if ((args[#sortBy] as List?)?.contains(ItemSortBy.random) == true) all.shuffle(random);
          return _page(all, args);
        });
      case #playlistsPlaylistIdItemsGet:
        asked.add(args);
        return Future(() {
          _mayFail();
          return _page(libraries[args[#playlistId]]!, args);
        });
      case #itemSummariesGet:
        askedForIds.add(args);
        return Future(() {
          _mayFail();
          return libraries[args[#parentId]]!.map(ItemSummary.fromModel).toList();
        });
    }
    return super.noSuchMethod(invocation);
  }
}

class _Api extends JellyApi {
  _Api(this.service);
  final JellyService service;
  @override
  JellyService build() => service;
}
