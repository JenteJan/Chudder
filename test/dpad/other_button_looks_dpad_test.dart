// The button looks outside the player and the browsing pages: the "Button
// style" setting itself, and the dialogs, sheets and rows that follow the
// look. Each is pumped under Classic, Glass and Spotlight, checked to build
// without overflowing, and walked with a remote.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/look_capture.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_theme.dart';
import 'package:chudder/screens/settings/widgets/button_look_picker.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';

import 'dpad_walk.dart';

Future<ProviderContainer> _pump(WidgetTester tester, ButtonLook look, Widget child, {Size size = tvSize}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final theme = FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot, look: look);
  final container = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWithValue(prefs)]);
  addTearDown(container.dispose);
  await loadLookCaptureFonts(tester);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: AdaptiveLayout(
        data: dpadLayout(size),
        child: MaterialApp(
          theme: theme,
          darkTheme: theme,
          themeMode: ThemeMode.dark,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: child),
        ),
      ),
    ),
  );
  await lookCaptureAfter(tester, 'other');
  await _settle(tester);
  return container;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

/// Puts the remote's selection on the first thing it can land on.
Future<void> _focusFirst(WidgetTester tester) async {
  if (FocusManager.instance.primaryFocus?.context?.widget is! Focus ||
      FocusManager.instance.primaryFocus == FocusManager.instance.rootScope) {
    final first = FocusManager.instance.rootScope.traversalDescendants.firstWhere((node) => node.canRequestFocus);
    first.requestFocus();
  }
  await _settle(tester);
}

void main() {
  for (final look in ButtonLook.values) {
    group(look.name, () {
      testWidgets('the theme section: every row and the three looks are in reach, and a card picks its look',
          (tester) async {
        final container = await _pump(
          tester,
          look,
          Consumer(builder: (context, ref, _) => ListView(children: buildClientSettingsTheme(context, ref))),
        );
        expect(tester.takeException(), isNull);
        expect(find.byType(ButtonLookPicker), findsOneWidget);
        for (final each in ButtonLook.values) {
          expect(find.text(each.name[0].toUpperCase() + each.name.substring(1)), findsOneWidget);
        }

        await _focusFirst(tester);
        final walk = await walkDpad(tester);
        walk.expectAllReachable(within: find.byType(ListView));

        // Land on the Spotlight card (or Glass, when Spotlight is the look)
        // and press select.
        final target = look == ButtonLook.spotlight ? ButtonLook.glass : ButtonLook.spotlight;
        final label = target == ButtonLook.glass ? 'Glass' : 'Spotlight';
        focusNodeIn(find.ancestor(of: find.text(label), matching: find.byType(FocusButton)).first).requestFocus();
        await _settle(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await _settle(tester);
        expect(container.read(clientSettingsProvider).buttonLook, target);
        // The setting is written after a moment's pause.
        await tester.pump(const Duration(seconds: 2));
      });

      testWidgets('the theme section stacks the looks on a phone without overflowing', (tester) async {
        await _pump(
          tester,
          look,
          Consumer(builder: (context, ref, _) => ListView(children: buildClientSettingsTheme(context, ref))),
          size: const Size(380, 1600),
        );
        expect(tester.takeException(), isNull);
        final cards = ['Classic', 'Glass', 'Spotlight'].map((name) => tester.getTopLeft(find.text(name))).toList();
        expect(cards[0].dy < cards[1].dy && cards[1].dy < cards[2].dy, isTrue, reason: 'stacked');
      });

      testWidgets('the confirm dialog is a panel of the look with a danger button in reach', (tester) async {
        late BuildContext page;
        await _pump(tester, look, Builder(builder: (context) {
          page = context;
          return const SizedBox.expand();
        }));
        var accepted = false;
        showDefaultAlertDialog(page, 'Delete it?', 'It cannot be undone.', (context) {
          accepted = true;
          Navigator.of(context).pop();
        }, 'Delete', (context) => Navigator.of(context).pop(), 'Cancel');
        await _settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.byType(LookAlertDialog), findsOneWidget);
        if (look != ButtonLook.classic) expect(find.byType(LookPanel), findsOneWidget);
        final danger = find.byWidgetPredicate((w) => w is LookButton && w.role == LookRole.danger);
        expect(danger, findsOneWidget);

        final walk = await walkDpad(tester);
        walk.expectStartsInside(find.byType(LookAlertDialog));
        walk.expectAllReachable(within: find.byType(LookAlertDialog));

        focusNodeIn(danger).requestFocus();
        await _settle(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await _settle(tester);
        expect(accepted, isTrue);
      });

      testWidgets('a sheet of item actions: rows and chips in the look, every one in reach', (tester) async {
        late BuildContext page;
        await _pump(tester, look, Builder(builder: (context) {
          page = context;
          return const SizedBox.expand();
        }));
        var played = 0;
        showBottomSheetPill(
          context: page,
          content: (context, controller) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ItemActionButton(
                label: const Text('Play'),
                icon: const Icon(Icons.play_arrow),
                selected: true,
                action: () => played++,
              ).toListItem(context, useIcons: true),
              ItemActionButton(label: const Text('Mark watched'), icon: const Icon(Icons.check), action: () {})
                  .toListItem(context, useIcons: true),
              ItemActionButton(
                label: const Text('Remove'),
                icon: const Icon(Icons.delete),
                foregroundColor: Theme.of(context).colorScheme.error,
                action: () {},
              ).toListItem(context, useIcons: true),
              Wrap(spacing: 8, children: [
                ItemActionButton(label: const Text('S1'), selected: true, action: () {})
                    .toGroupButton(context, useIcons: false, shouldPop: false),
                ItemActionButton(label: const Text('S2'), action: () {})
                    .toGroupButton(context, useIcons: false, shouldPop: false),
              ]),
              const SizedBox(height: 16),
            ],
          ),
        );
        await _settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.byType(LookPanel), findsOneWidget);
        final walk = await walkDpad(tester);
        // ignore: avoid_print
        walk.expectAllReachable(within: find.byType(LookPanel));

        // The selected row takes the selection on a remote; select plays.
        expect(FocusManager.instance.primaryFocus, isNotNull);
        focusNodeIn(find.ancestor(of: find.text('Play'), matching: find.byType(LookButton)).first).requestFocus();
        await _settle(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await _settle(tester);
        expect(played, 1);
      });

      testWidgets('look tiles: checkbox, switch and radio rows are each one stop that toggles', (tester) async {
        var checked = false;
        var toggled = false;
        var picked = 0;
        await _pump(
          tester,
          look,
          StatefulBuilder(
            builder: (context, setState) => ListView(
              children: [
                LookTile.checkbox(
                  value: checked,
                  title: const Text('Check'),
                  onTap: () => setState(() => checked = !checked),
                ),
                LookTile.toggle(
                  value: toggled,
                  title: const Text('Toggle'),
                  subtitle: const Text('A hint'),
                  onTap: () => setState(() => toggled = !toggled),
                ),
                for (var i = 0; i < 2; i++)
                  LookTile.radio(value: picked == i, title: Text('Pick $i'), onTap: () => setState(() => picked = i)),
                LookTile(danger: true, title: const Text('Delete'), onTap: () {}),
              ],
            ),
          ),
        );
        await _focusFirst(tester);
        final walk = await walkDpad(tester);
        walk.expectAllReachable(within: find.byType(ListView));
        expect(walk.reached.where((n) => n.context != null).length, greaterThanOrEqualTo(5));

        for (final label in ['Check', 'Toggle', 'Pick 1']) {
          focusNodeIn(find.ancestor(of: find.text(label), matching: find.byType(LookButton)).first).requestFocus();
          await _settle(tester);
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
          await _settle(tester);
        }
        expect(checked, isTrue);
        expect(toggled, isTrue);
        expect(picked, 1);
      });
    });
  }
}
