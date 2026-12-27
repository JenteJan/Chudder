// Photos changed while they are looked at: the last one deleted leaves the one
// before it, and the heart is on when the server has it so.

import 'package:flutter/material.dart' hide ConnectionState;

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/photos_model.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/models/syncing/sync_settings_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/screens/photo_viewer/photo_viewer_controls.dart';
import 'package:chudder/screens/photo_viewer/photo_viewer_screen.dart';
import 'package:chudder/util/themes_data.dart';

import '../dpad/dpad_fakes.dart';
import '../dpad/dpad_walk.dart';

class _Service implements JellyService {
  int status = 200;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #usersUserIdFavoriteItemsItemIdPost) {
      return Future.value(Response<UserItemDataDto>(
        http.Response('', status),
        status == 200 ? const UserItemDataDto(isFavorite: true) : null,
      ));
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

class _Net extends ConnectivityStatus {
  _Net(this.state0);
  final ConnectionState state0;
  @override
  ConnectionState build() => state0;
}

class _NoSync extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _NoSync() : super(SyncSettingsModel());
  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _photos = [
  for (final id in ['a', 'b', 'c'])
    ItemBaseModel.fromBaseDto(BaseItemDto(id: id, name: 'Photo $id', type: BaseItemKind.photo, canDelete: true), null)
        as PhotoModel,
];

void main() {
  Future<_Service> open(WidgetTester tester, {ConnectionState net = ConnectionState.wifi}) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final service = _Service();
    await pumpDpad(
      tester,
      overrides: [
        ...playerFakes,
        sharedPreferencesProvider.overrideWithValue(preferences),
        jellyApiProvider.overrideWith(() => _Api(service)),
        connectivityStatusProvider.overrideWith(() => _Net(net)),
        syncProvider.overrideWith((ref) => _NoSync()),
      ],
      child: ThemesData(
        light: ThemeData.light(),
        dark: ThemeData.dark(),
        child: PhotoViewerScreen(items: [..._photos], selected: 'c'),
      ),
    );
    return service;
  }

  PhotoViewerControls controls(WidgetTester tester) =>
      tester.widget<PhotoViewerControls>(find.byType(PhotoViewerControls));

  testWidgets('the last photo deleted: the one before it is shown', (tester) async {
    await open(tester);
    expect(controls(tester).photo.id, 'c');
    final viewer = tester.state(find.byType(PhotoViewerScreen)) as dynamic;
    viewer.removePhoto(_photos.last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(controls(tester).photo.id, 'b');
  });

  for (final (what, status, net, liked) in [
    ('the server has it', 200, ConnectionState.wifi, true),
    ('the server refuses', 403, ConnectionState.wifi, false),
    ('there is no connection', 200, ConnectionState.offline, false),
  ]) {
    testWidgets('a long press on a photo when $what', (tester) async {
      (await open(tester, net: net)).status = status;
      final viewer = tester.state(find.byType(PhotoViewerScreen)) as dynamic;
      await viewer.markAsFavourite(controls(tester).photo, value: true);
      await tester.pump(const Duration(milliseconds: 300));
      expect(controls(tester).photo.userData.isFavourite, liked);
      await tester.pump(const Duration(seconds: 10));
    });
  }

  testWidgets('a favourite from the menu lights the heart', (tester) async {
    await open(tester);
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    controls(tester).openOptions();
    await settle();
    final entry = find.textContaining('avorite').last;
    await tester.dragUntilVisible(entry, find.byType(ListView).last, const Offset(0, -80));
    await settle();
    await tester.tap(entry);
    await settle();
    expect(controls(tester).photo.userData.isFavourite, isTrue);
    await tester.pump(const Duration(seconds: 10));
  });
}
