// The settings search over the real settings pages: a row is found by the
// choices it offers, not only the one it is on, and English always works
// besides the app's own language.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/syncing/sync_settings_model.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/screens/settings/settings_search.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';

import 'dpad/dpad_walk.dart';

void main() {
  late WidgetRef ref;
  late BuildContext page;

  Future<void> pump(WidgetTester tester, Locale locale) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          syncProvider.overrideWith((ref) => _NoSync()),
        ],
        child: AdaptiveLayout(
          data: dpadLayout(
            const Size(1600, 900),
          ).copyWith(inputDevice: InputDevice.pointer, isDesktop: true),
          child: MaterialApp(
            locale: locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Consumer(
              builder: (context, widgetRef, _) {
                ref = widgetRef;
                page = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );
  }

  List<String> titles(String query) => searchSettings(
    page,
    ref,
    query,
    setState: (VoidCallback fn) => fn(),
    nextUpDaysEditor: TextEditingController(),
  ).map((hit) => hit.title).toList();

  testWidgets(
    'a choice the row is not on finds it: "dark" with the theme on System',
    (tester) async {
      await pump(tester, const Locale('en'));
      final english = lookupAppLocalizations(const Locale('en'));
      expect(titles('dark'), contains(english.mode));
      expect(titles('light'), contains(english.mode));
    },
  );

  testWidgets(
    'in Dutch, both "donker" and "dark" find the theme, and the row reads in Dutch',
    (tester) async {
      await pump(tester, const Locale('nl'));
      final dutch = lookupAppLocalizations(const Locale('nl'));
      expect(titles('donker'), contains(dutch.mode));
      expect(
        titles('dark'),
        contains(dutch.mode),
        reason: 'English does not work besides Dutch',
      );
      expect(
        titles('theme mode'),
        contains(dutch.mode),
        reason: 'an English title does not count',
      );
      // The page itself is never left in English.
      expect(titles('thema'), isNotEmpty);
      expect(
        Localizations.of<AppLocalizations>(page, AppLocalizations)!.localeName,
        'nl',
      );
    },
  );
}

/// Downloads with nothing in them.
class _NoSync extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _NoSync() : super(SyncSettingsModel());

  @override
  String? get savePath => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
