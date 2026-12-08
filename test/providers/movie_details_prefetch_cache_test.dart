import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/fake/fake_jellyfin_open_api.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/items/movie_details_prefetch_provider.dart';
import 'package:chudder/providers/service_provider.dart';

class _Server extends JellyService {
  _Server(Ref ref) : super(ref, FakeJellyfinOpenApi());

  final List<String> requests = [];

  @override
  Future<Response<ItemBaseModel>> usersUserIdItemsItemIdGet({String? itemId}) async {
    requests.add(itemId!);
    final dto = BaseItemDto(id: itemId, name: 'Film $itemId', type: BaseItemKind.movie);
    return Response(http.Response('', 200), ItemBaseModel.fromBaseDto(dto, ref));
  }
}

class _Api extends JellyApi {
  _Api(this.server);
  final _Server Function(Ref ref) server;
  @override
  JellyService build() => server(ref);
}

void main() {
  late _Server server;
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer(
      overrides: [jellyApiProvider.overrideWith(() => _Api((ref) => server = _Server(ref)))],
    );
    container.listen(jellyApiProvider, (_, _) {});
  });

  tearDown(() => container.dispose());

  test('a film prefetched once is kept and not asked for again', () async {
    final cache = container.read(movieDetailsPrefetchProvider);
    await cache.prefetch('a');
    await cache.prefetch('a');
    expect(cache.of('a')?.name, 'Film a');
    expect(server.requests, ['a']);
  });

  test('past its capacity the film opened longest ago goes, a film opened since stays', () async {
    final cache = container.read(movieDetailsPrefetchProvider);
    const capacity = MovieDetailsPrefetchCache.capacity;
    for (var i = 0; i < capacity; i++) {
      await cache.prefetch('$i');
    }
    // Opened again: now the most recent.
    expect(cache.of('0'), isNotNull);
    await cache.prefetch('new');

    expect(cache.of('0'), isNotNull);
    expect(cache.of('1'), isNull);
    expect(cache.of('new'), isNotNull);
    expect(server.requests, hasLength(capacity + 1));

    // The one that went is asked for again when it is next prefetched.
    await cache.prefetch('1');
    expect(server.requests.last, '1');
    expect(cache.of('1'), isNotNull);
  });
}
