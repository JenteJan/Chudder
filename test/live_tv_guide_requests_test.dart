// The guide's rows ask for their programmes together, and one request that
// fails leaves no row waiting for good.

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/live_tv_provider.dart';
import 'package:chudder/providers/service_provider.dart';

const _channels = 30;

class _Service extends JellyService {
  _Service(Ref ref) : super(ref, JellyfinOpenApi.create());

  final asked = <List<String>>[];
  bool fails = false;

  Response<BaseItemDtoQueryResult> _ok(List<BaseItemDto> items) =>
      Response(http.Response('', 200), BaseItemDtoQueryResult(items: items));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<Response<BaseItemDtoQueryResult>> liveTvChannelsGet({int? limit}) async =>
      _ok([for (var i = 0; i < _channels; i++) BaseItemDto(id: 'c$i', name: 'c$i', type: BaseItemKind.tvchannel)]);

  @override
  Future<Response<BaseItemDtoQueryResult>> liveTvChannelPrograms({
    required List<String> channelIds,
    DateTime? minStartDate,
    DateTime? maxStartDate,
    DateTime? minEndDate,
    DateTime? maxEndDate,
  }) async {
    asked.add(channelIds);
    if (fails) throw StateError('out of reach');
    return _ok([for (final id in channelIds) BaseItemDto(id: 'on-$id', channelId: id, name: 'on $id')]);
  }
}

class _Api extends JellyApi {
  @override
  JellyService build() => _Service(ref);
}

void main() {
  late ProviderContainer container;
  late _Service service;
  setUp(() async {
    container = ProviderContainer(overrides: [jellyApiProvider.overrideWith(_Api.new)]);
    service = container.read(jellyApiProvider) as _Service;
    container.read(liveTvProvider);
    await pumpEventQueue();
  });
  tearDown(() => container.dispose());

  test('rows that come into view together are one request, with the ones below them', () async {
    final notifier = container.read(liveTvProvider.notifier);
    final channels = container.read(liveTvProvider).channels;
    var changes = 0;
    container.listen(liveTvProvider, (_, _) => changes++);
    for (final channel in channels.take(8)) {
      notifier.wantPrograms(channel);
    }
    await pumpEventQueue();
    expect(service.asked, hasLength(1));
    expect(service.asked.single, [for (var i = 0; i < 20; i++) 'c$i']);
    expect(changes, 2);
    final state = container.read(liveTvProvider);
    expect(state.loadingChannelIds, isEmpty);
    for (final channel in state.channels.take(20)) {
      expect(channel.programs.map((program) => program.id), ['on-${channel.id}']);
    }

    // Already here: nothing is asked again. Further down: the rest.
    notifier.wantPrograms(channels[3]);
    notifier.wantPrograms(channels[25]);
    await pumpEventQueue();
    expect(service.asked, hasLength(2));
    expect(service.asked.last, ['c25', 'c26', 'c27', 'c28', 'c29']);
  });

  test('a request that fails leaves no row loading, and does not ask over and over', () async {
    service.fails = true;
    final notifier = container.read(liveTvProvider.notifier);
    final first = container.read(liveTvProvider).channels.first;
    notifier.wantPrograms(first);
    await pumpEventQueue();
    expect(container.read(liveTvProvider).loadingChannelIds, isEmpty);
    notifier.wantPrograms(first);
    await pumpEventQueue();
    expect(service.asked, hasLength(1));

    // The channels asked for again: so are their programmes.
    service.fails = false;
    await notifier.fetchDashboard();
    notifier.wantPrograms(first);
    await pumpEventQueue();
    expect(container.read(liveTvProvider).channels.first.programs, hasLength(1));
  });
}
