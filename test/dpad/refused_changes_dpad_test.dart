// What the server turns down is told and changes nothing on screen, and what
// a dialog offers to replace is what the server is asked to replace.

import 'package:flutter/material.dart' hide ConnectionState;

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/items/identify_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/collections/add_to_collection.dart';
import 'package:chudder/screens/metadata/refresh_metadata.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

class _Service implements JellyService {
  int status = 403;
  final asked = <(String, Map<Symbol, dynamic>)>[];

  Response<T> _answer<T>(T? body) => Response(http.Response('', status, reasonPhrase: 'Forbidden'), body);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString().replaceAll('Symbol("', '').replaceAll('")', '');
    asked.add((name, invocation.namedArguments));
    switch (name) {
      case 'usersUserIdFavoriteItemsItemIdPost' || 'usersUserIdPlayedItemsItemIdPost':
        return Future.value(_answer<UserItemDataDto>(null));
      case 'usersUserIdItemsGet':
        return Future.value(Response(http.Response('', 200), const BaseItemDtoQueryResult(items: [])));
      case 'collectionsPost' || 'itemsRemoteSearchApplyItemIdPost' || 'itemsItemIdRefreshPost':
        return Future.value(_answer<dynamic>(null));
    }
    return super.noSuchMethod(invocation);
  }

  Map<Symbol, dynamic> argsOf(String name) => asked.singleWhere((call) => call.$1 == name).$2;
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

final _film = ItemBaseModel.fromBaseDto(const BaseItemDto(id: 'film', name: 'Film', type: BaseItemKind.movie), null);

Future<List<Override>> _overrides(_Service service) async {
  SharedPreferences.setMockInitialValues({});
  return [
    ...playerFakes,
    sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
    jellyApiProvider.overrideWith(() => _Api(service)),
    connectivityStatusProvider.overrideWith(_Online.new),
  ];
}

void main() {
  testWidgets('a favourite and a watched mark the server refuses are told, and are no data', (tester) async {
    late WidgetRef ref;
    await openDpad(tester, (context) {
      FladderSnack.setContext(context);
      ref = context as WidgetRef;
      ref.read(localizationContextProvider.notifier).state = context;
    }, overrides: await _overrides(_Service()));

    final updates = <UserDataUpdate?>[];
    final listening = ref.listenManual(userDataUpdatesProvider, (_, next) => updates.add(next));
    addTearDown(listening.close);
    for (final change in [
      () => ref.read(userProvider.notifier).setAsFavorite(true, 'film'),
      () => ref.read(userProvider.notifier).markAsPlayed(true, 'film'),
    ]) {
      final response = await change();
      expect(response?.isSuccessful, isFalse);
      expect(response?.body, isNull, reason: 'read as an item never seen, it wiped the one on screen');
    }
    expect(updates, isEmpty);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('(403)'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a new collection that is refused says so and keeps the name typed', (tester) async {
    final service = _Service();
    await openDpad(tester, (context) {
      FladderSnack.setContext(context);
      addItemToCollection(context, [_film]);
    }, overrides: await _overrides(service));
    final field = find.byType(TextField);
    tester.widget<TextField>(field).controller!.text = 'Evenings';
    tester.widget<TextField>(field).onChanged!('Evenings');
    await tester.pump();

    Future<void> add() async {
      final button = find.byWidgetPredicate((widget) => widget is LookIconButton && widget.tooltip == 'Add');
      tester.widget<LookIconButton>(button).onTap!();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    await add();
    expect(find.textContaining('(403)'), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, 'Evenings');

    service.status = 200;
    await add();
    expect(find.textContaining('Evenings'), findsWidgets);
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('"Regenerate trickplay images" is asked of the server', (tester) async {
    final service = _Service()..status = 204;
    await openDpad(tester, (context) {
      FladderSnack.setContext(context);
      showRefreshPopup(context, 'film', 'Film');
    }, overrides: await _overrides(service));
    await tester.tap(find.text('Scan for new and updated files').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replace all metadata').last);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('trickplay'));
    await tester.pump();
    await tester.tap(find.text('Refresh').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(service.argsOf('itemsItemIdRefreshPost')[#replaceTrickplayImages], isTrue);
    await tester.pump(const Duration(seconds: 10));
  });

  for (final replace in [true, false]) {
    test('identifying asks to replace the images only when ticked ($replace)', () async {
      final service = _Service()..status = 204;
      final container = ProviderContainer(overrides: [jellyApiProvider.overrideWith(() => _Api(service))]);
      addTearDown(container.dispose);
      final provider = identifyProvider('film');
      container.listen(provider, (_, _) {});
      final notifier = container.read(provider.notifier);
      notifier.update((state) => state.copyWith(item: () => _film, replaceAllImages: replace));
      await notifier.setIdentity(const RemoteSearchResult(name: 'Film'));
      expect(service.argsOf('itemsRemoteSearchApplyItemIdPost')[#replaceAllImages], replace);
    });
  }
}
