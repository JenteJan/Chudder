// A fetch of the libraries that is under way when the account is switched
// belongs to the account that left.
import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/views_provider.dart';

class _Service implements JellyService {
  /// One for each time the list of libraries was asked for.
  final lists = <Completer<String?>>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString();
    if (name.contains('usersUserIdViewsGet')) {
      final list = Completer<String?>();
      lists.add(list);
      return list.future.then((id) => id == null
          ? throw Exception('refused')
          : Response(
              http.Response('', 200),
              BaseItemDtoQueryResult(
                items: [BaseItemDto(id: id, name: id, serverId: 's', collectionType: CollectionType.movies)],
              ),
            ));
    }
    if (name.contains('usersUserIdItemsLatestGet')) {
      return Future.value(Response(http.Response('', 200), const <BaseItemDto>[]));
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

class _Online extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.wifi;
}

void main() {
  late _Service service;
  late ProviderContainer container;

  setUp(() {
    service = _Service();
    container = ProviderContainer(overrides: [
      jellyApiProvider.overrideWith(() => _Api(service)),
      connectivityStatusProvider.overrideWith(_Online.new),
    ]);
    addTearDown(container.dispose);
  });

  List<String> shown() => container.read(viewsProvider).views.map((view) => view.id).toList();

  test('libraries of other kinds shown or hidden: the list is asked for again', () async {
    final notifier = container.read(viewsProvider.notifier);
    final settings = container.read(clientSettingsProvider.notifier);
    void showAll(bool value) => settings.state = settings.state.copyWith(showAllCollectionTypes: value);

    showAll(true);
    await pumpEventQueue();
    expect(service.lists, isEmpty, reason: 'nobody has asked for the libraries yet');

    final first = notifier.fetchViews();
    await pumpEventQueue();
    showAll(false);
    await pumpEventQueue();
    expect(service.lists, hasLength(1), reason: 'the one under way goes first');
    service.lists[0].complete('a');
    await first;
    await pumpEventQueue();
    expect(service.lists, hasLength(2));
    service.lists[1].complete('b');
    await pumpEventQueue();
    expect(shown(), ['b']);

    showAll(true);
    await pumpEventQueue();
    expect(service.lists, hasLength(3));
  });

  test('the next account asks for its own libraries, and the old answer is not shown', () async {
    final notifier = container.read(viewsProvider.notifier);
    final old = notifier.fetchViews();
    final waiting = notifier.dashboardViewList();
    await pumpEventQueue();
    notifier.clear();

    final own = notifier.fetchViews();
    await pumpEventQueue();
    expect(service.lists, hasLength(2));

    service.lists[0].complete('old');
    await old;
    expect(await waiting, isEmpty);
    expect(shown(), isEmpty);
    expect(container.read(viewsProvider).loaded, isFalse);
    // The old one being done does not make room for a third.
    unawaited(notifier.fetchViews());
    await pumpEventQueue();
    expect(service.lists, hasLength(2));

    service.lists[1].complete('own');
    await own;
    expect(shown(), ['own']);
  });

  test('nor does an old answer that comes last, or fails', () async {
    final notifier = container.read(viewsProvider.notifier);
    final first = notifier.fetchViews();
    await pumpEventQueue();
    notifier.clear();
    final second = notifier.fetchViews();
    await pumpEventQueue();
    notifier.clear();
    final own = notifier.fetchViews();
    await pumpEventQueue();

    service.lists[2].complete('own');
    await own;
    service.lists[0].complete('old');
    service.lists[1].complete(null);
    await Future.wait([first, second]);
    expect(shown(), ['own']);
    expect(notifier.lastFetchAnswered, isTrue);
  });
}
