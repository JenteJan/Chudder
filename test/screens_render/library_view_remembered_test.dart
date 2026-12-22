// A library's grid, list or masonry was picked anew after every start of the
// app. It is a setting now, shared by the account's devices of one kind.

import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/models/settings/library_view_type.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/library_search/widgets/library_views.dart';

void main() {
  testWidgets('a pick is remembered, what a music page asks for is not', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    late WidgetRef ref;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
        child: Consumer(
          builder: (context, widgetRef, _) {
            ref = widgetRef;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(ref.read(libraryViewTypeProvider), LibraryViewTypes.grid);

    pickLibraryViewType(ref, LibraryViewTypes.masonry);
    expect(ref.read(libraryViewTypeProvider), LibraryViewTypes.masonry);
    // Stored a second after the last change.
    await tester.pump(const Duration(seconds: 2));
    expect(jsonDecode(preferences.getString('clientSettings')!)['libraryViewType'], 'masonry');

    // The music page's tracks: a list, for now.
    ref.read(libraryViewTypeProvider.notifier).state = LibraryViewTypes.list;
    expect(ref.read(clientSettingsProvider).libraryViewType, LibraryViewTypes.masonry);
    pickLibraryViewType(ref, LibraryViewTypes.masonry);
    expect(ref.read(libraryViewTypeProvider), LibraryViewTypes.masonry, reason: 'the pick that was remembered already');

    // Picked on another device, it arrives with the settings.
    ref.read(clientSettingsProvider.notifier).setLibraryViewType(LibraryViewTypes.list);
    expect(ref.read(libraryViewTypeProvider), LibraryViewTypes.list);
    await tester.pump(const Duration(seconds: 2));
  });

  test('settings stored before there was a choice open as a grid', () {
    final older = Map<String, dynamic>.from(jsonDecode(jsonEncode(ClientSettingsModel.defaultModel().toJson())))
      ..remove('libraryViewType');
    expect(ClientSettingsModel.fromJson(older).libraryViewType, LibraryViewTypes.grid);
  });
}
