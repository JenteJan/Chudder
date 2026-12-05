// Back with a search typed in empties the field first; only back from an
// empty field leaves the page.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/screens/settings/settings_search.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';

import 'dpad_walk.dart';

void main() {
  testWidgets('back empties the search, then leaves', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final heard = <String>[];
    late NavigatorState navigator;
    await tester.pumpWidget(
      ProviderScope(
        child: AdaptiveLayout(
          data: dpadLayout(
            const Size(1600, 900),
          ).copyWith(inputDevice: InputDevice.pointer, isDesktop: true),
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) {
                navigator = Navigator.of(context);
                return const Scaffold(body: Text('Home'));
              },
            ),
          ),
        ),
      ),
    );
    navigator.push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SettingsSearchField(
              controller: controller,
              onChanged: (value) => setState(() => heard.add(value)),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'dark');
    await tester.pump();

    // Back, as the remote's back and the app's back button send it.
    await navigator.maybePop();
    await tester.pumpAndSettle();
    expect(controller.text, isEmpty, reason: 'the search is still typed in');
    expect(heard.last, '', reason: 'the results never heard it was cleared');
    expect(
      find.text('Home'),
      findsNothing,
      reason: 'back left the page with a search typed in',
    );

    await navigator.maybePop();
    await tester.pumpAndSettle();
    expect(
      find.text('Home'),
      findsOneWidget,
      reason: 'back from an empty field should leave',
    );
  });
}
