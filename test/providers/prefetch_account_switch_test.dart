// What was fetched ahead for one account - its progress, its next episode -
// is not what the next account's pages open on.
import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/fake/fake_jellyfin_open_api.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/person_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/items/movie_details_prefetch_provider.dart';
import 'package:chudder/providers/items/person_details_prefetch_provider.dart';
import 'package:chudder/providers/items/series_next_up_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/user_provider.dart';

class _Server extends JellyService {
  _Server(Ref ref) : super(ref, FakeJellyfinOpenApi());

  Completer<void>? hold;

  @override
  Future<Response<ItemBaseModel>> usersUserIdItemsItemIdGet({String? itemId}) async {
    await hold?.future;
    final dto = BaseItemDto(id: itemId, name: 'Item', type: BaseItemKind.movie);
    return Response(http.Response('', 200), ItemBaseModel.fromBaseDto(dto, ref));
  }
}

class _Api extends JellyApi {
  _Api(this.server);
  final _Server Function(Ref ref) server;
  @override
  JellyService build() => server(ref);
}

class _Me extends User {
  @override
  AccountModel? build() => _account('one');
  @override
  set userState(AccountModel? account) => state = account;
}

AccountModel _account(String id) => AccountModel(
      name: id,
      id: id,
      avatar: '',
      lastUsed: DateTime(2026),
      credentials: CredentialsModel(serverId: 'server'),
    );

void main() {
  late _Server server;
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer(
      overrides: [
        jellyApiProvider.overrideWith(() => _Api((ref) => server = _Server(ref))),
        userProvider.overrideWith(_Me.new),
      ],
    );
    container.listen(jellyApiProvider, (_, _) {});
  });

  tearDown(() => container.dispose());

  /// As the app switches: signed out, then the other account.
  void signInAs(String id) {
    container.read(userProvider.notifier).clear();
    container.read(userProvider.notifier).userState = _account(id);
  }

  test('a film prefetched for one account is not there for the next', () async {
    await container.read(movieDetailsPrefetchProvider).prefetch('film');
    expect(container.read(movieDetailsPrefetchProvider).of('film'), isNotNull);
    signInAs('two');
    expect(container.read(movieDetailsPrefetchProvider).of('film'), isNull);
  });

  test('nor is one still on its way at the switch, not even to join', () async {
    server.hold = Completer<void>();
    final request = container.read(movieDetailsPrefetchProvider).prefetch('film');
    signInAs('two');
    expect(container.read(movieDetailsPrefetchProvider).inFlight('film'), isNull);
    server.hold!.complete();
    await request;
    expect(container.read(movieDetailsPrefetchProvider).of('film'), isNull);
  });

  test("a show's next episode and a person's page are the account's own too", () {
    final episode = EpisodeModel.fromBaseDto(
      const BaseItemDto(id: 'episode', seriesId: 'show', type: BaseItemKind.episode),
      container.read(Provider((ref) => ref)),
    );
    final person = ItemBaseModel.fromBaseDto(
      const BaseItemDto(id: 'person', type: BaseItemKind.person),
      container.read(Provider((ref) => ref)),
    ) as PersonModel;
    container.read(seriesNextUpProvider).remember('show', episode);
    container.read(personDetailsPrefetchProvider).remember(person);
    signInAs('two');
    expect(container.read(seriesNextUpProvider).of('show'), isNull);
    expect(container.read(personDetailsPrefetchProvider).of('person'), isNull);
  });

  test('the account itself changing something keeps what is there', () async {
    await container.read(movieDetailsPrefetchProvider).prefetch('film');
    container.read(userProvider.notifier).userState = _account('one').copyWith(name: 'New name');
    expect(container.read(movieDetailsPrefetchProvider).of('film'), isNotNull);
  });
}
