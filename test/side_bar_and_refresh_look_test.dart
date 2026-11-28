// The folded side bar's entries are circles in the pill looks, the folded bar
// is 72 wide, and the pulled-down spinner takes the look's light.

import 'package:flutter/material.dart' hide ConnectionState;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_button.dart';
import 'package:chudder/widgets/navigation_scaffold/components/side_navigation_bar.dart';
import 'package:chudder/widgets/shared/pull_to_refresh.dart';

class _Online extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.wifi;
}

ThemeData _theme(ButtonLook look) =>
    FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot, look: look);

Future<void> _pumpEntry(WidgetTester tester, ButtonLook look, {required bool expanded}) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: _theme(look),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: expanded ? SideNavigationRail.expandedWidth : SideNavigationRail.collapsedWidth,
              child: NavigationButton(
                label: 'Home',
                horizontal: true,
                expanded: expanded,
                selected: true,
                icon: const Icon(IconsaxPlusLinear.home),
                selectedIcon: const Icon(IconsaxPlusBold.home),
                onPressed: () {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Size _ground(WidgetTester tester) =>
    tester.getSize(find.descendant(of: find.byType(NavigationButton), matching: find.byType(AnimatedContainer)).first);

void main() {
  test('the folded bar is 72 wide', () {
    expect(SideNavigationRail.collapsedWidth, 72);
  });

  for (final look in [ButtonLook.glass, ButtonLook.spotlight]) {
    testWidgets('${look.name}: a folded entry is a 48 circle, an open one a full-width row', (tester) async {
      await _pumpEntry(tester, look, expanded: false);
      expect(_ground(tester), const Size.square(48));
      await _pumpEntry(tester, look, expanded: true);
      // In from the bar's edge as far as the folded circle is, (72 - 48) / 2 each side.
      expect(_ground(tester).width, SideNavigationRail.expandedWidth - 24);
    });
  }

  testWidgets('classic folds to a 48 square too', (tester) async {
    await _pumpEntry(tester, ButtonLook.classic, expanded: false);
    expect(_ground(tester), const Size.square(48));
  });

  for (final (look, expectWhite) in [
    (ButtonLook.glass, true),
    (ButtonLook.spotlight, false),
    (ButtonLook.classic, false),
  ]) {
    testWidgets('${look.name}: the pulled-down spinner', (tester) async {
      final theme = _theme(look);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [connectivityStatusProvider.overrideWith(_Online.new)],
          child: MaterialApp(
            theme: theme,
            home: Scaffold(
              body: PullToRefresh(
                refreshOnStart: false,
                onRefresh: () async {},
                child: (context) => ListView(children: const [SizedBox(height: 40)]),
              ),
            ),
          ),
        ),
      );
      final indicator = tester.widget<RefreshIndicator>(find.byType(RefreshIndicator));
      if (expectWhite) {
        expect(indicator.color, Colors.white);
        expect(indicator.backgroundColor, isNot(theme.colorScheme.primaryContainer));
      } else if (look == ButtonLook.spotlight) {
        expect(indicator.color, theme.colorScheme.primary);
      } else {
        expect(indicator.backgroundColor, theme.colorScheme.primaryContainer);
      }
    });
  }
}
