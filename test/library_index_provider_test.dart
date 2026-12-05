import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/item_summary.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/library_index_provider.dart';
import 'package:chudder/providers/service_provider.dart';

class _FakeJellyService implements JellyService {
  final asked = <Invocation>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    asked.add(invocation);
    if (invocation.memberName == #itemSummariesGet) {
      return Future<List<ItemSummary>>.value(const [
        ItemSummary(id: '1', name: 'Inglourious Basterds', type: BaseItemKind.movie),
        ItemSummary(id: '2', name: '  ', type: BaseItemKind.movie),
        ItemSummary(id: '3', name: 'The Wire', type: BaseItemKind.series),
      ]);
    }
    return super.noSuchMethod(invocation);
  }
}

class _FakeJellyApi extends JellyApi {
  _FakeJellyApi(this.service);
  final JellyService service;
  @override
  JellyService build() => service;
}

void main() {
  test('the fuzzy index is built from summaries, not from full items', () async {
    final service = _FakeJellyService();
    final container = ProviderContainer(overrides: [jellyApiProvider.overrideWith(() => _FakeJellyApi(service))]);
    addTearDown(container.dispose);

    final index = await container.read(libraryIndexProvider.future);

    expect(index.entries.map((entry) => entry.id), ['1', '3'], reason: 'a blank name cannot be matched');
    expect(index.bestMatches('inglorious'), ['1']);
    expect(service.asked.map((call) => call.memberName), [#itemSummariesGet]);
    expect(service.asked.single.namedArguments[#limit], 10000);
  });
}
