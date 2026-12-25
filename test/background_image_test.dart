// The picture behind the library page: a film's or a show's own backdrop comes
// with the list, and the server is only asked where it does not.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/widgets/navigation_scaffold/components/background_image.dart';

import 'providers/details_other/fake_jelly_service.dart';

ItemBaseModel _item(String id, BaseItemKind type, {String? parentId, bool backdrop = true}) =>
    fakeItem(id, type, parentId: parentId).copyWith(
      images: ImagesData(
        primary: ImageData(path: '', key: '$id-poster'),
        backDrop: [if (backdrop) ImageData(path: '', key: '$id-backdrop')],
      ),
    );

void main() {
  late FakeJellyService service;

  Future<void> show(WidgetTester tester, ItemBaseModel item) async {
    SharedPreferences.setMockInitialValues({});
    service = FakeJellyService();
    final container = fakeContainer(service, [
      sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
    ]);
    addTearDown(container.dispose);
    container
        .read(clientSettingsProvider.notifier)
        .update((settings) => settings.copyWith(backgroundImage: BackgroundType.enabled));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: BackgroundImage(items: [item])),
      ),
    );
    await tester.pump();
    // The settings are written a moment after they change.
    await tester.pump(const Duration(seconds: 3));
  }

  Iterable<Object?> asked() => service.named('usersUserIdItemsItemIdGet').map((call) => call.arg<String>('itemId'));

  for (final type in [BaseItemKind.movie, BaseItemKind.series]) {
    testWidgets('a ${type.value} with a backdrop asks nothing', (tester) async {
      await show(tester, _item('one', type));
      expect(asked(), isEmpty);
      expect(tester.widget<FladderImage>(find.byType(FladderImage)).image?.key, 'one-backdrop');
    });
  }

  testWidgets('one without is asked for', (tester) async {
    await show(tester, _item('one', BaseItemKind.movie, backdrop: false));
    expect(asked(), ['one']);
  });

  testWidgets('an episode is asked for, it may have its show\'s', (tester) async {
    await show(tester, _item('two', BaseItemKind.episode, parentId: 'show'));
    expect(asked(), ['two']);
  });
}
