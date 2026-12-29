// Wave 3 of the shared widgets, by remote: buttons that wait keep the
// remote's place, a settings page has one gutter, a sheet with a header of
// its own keeps the television's close on its line, the metadata editor's
// fields keep what is typed, and in glass a focused chosen row is the chosen
// pane with the glow round it - not a grey slab.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/metadata/edit_screens/edit_fields.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/settings/player_settings_page.dart';
import 'package:chudder/screens/settings/quick_connect_window.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/settings_scaffold.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/button_group.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
import '../helpers/look_capture.dart';
import 'dpad_fakes.dart';
import 'dpad_walk.dart';

/// An administrator whose quick-connect codes wait until [answer].
class _SlowQuickConnect extends AdminUser {
  static final calls = <Completer<Response<bool>>>[];

  @override
  Future<Response<bool>> quickConnect(String pin) {
    final completer = Completer<Response<bool>>();
    calls.add(completer);
    return completer.future;
  }
}

FocusNode _focused() => FocusManager.instance.primaryFocus!;

void main() {
  testWidgets('quick connect: the remote stays on Log in while the code is checked, a second press does nothing', (
    tester,
  ) async {
    _SlowQuickConnect.calls.clear();
    await openDpad(
      tester,
      openQuickConnectDialog,
      overrides: [userProvider.overrideWith(_SlowQuickConnect.new), videoPlayerProvider.overrideWith(IdlePlayer.new)],
    );
    final login = find.byType(LookDialogAction);
    expect(login, findsOneWidget);
    focusNodeIn(login).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 200));
    expect(_SlowQuickConnect.calls, hasLength(1));
    expect(find.descendant(of: login, matching: find.byType(LookSpinner)), findsOneWidget);
    expect(focusNodeIn(login).hasFocus, isTrue, reason: 'the button kept the selection while it waits');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 200));
    expect(_SlowQuickConnect.calls, hasLength(1), reason: 'a second press while it waits sends nothing');

    _SlowQuickConnect.calls.single.complete(Response(http.Response('', 400), false));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.descendant(of: login, matching: find.byType(LookSpinner)), findsNothing);
    expect(focusNodeIn(login).hasFocus, isTrue);
    // Another try goes through once the first is answered.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 200));
    expect(_SlowQuickConnect.calls, hasLength(2));
    _SlowQuickConnect.calls.last.complete(Response(http.Response('', 400), false));
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('a dialog\'s secondary action is the look\'s secondary button at the dialog\'s size', (tester) async {
    await pumpDpad(
      tester,
      child: Center(
        child: LookDialogAction.secondary(label: 'Browse', onTap: () {}),
      ),
    );
    final button = find.byType(LookButton);
    expect(tester.widget<LookButton>(button).role, LookRole.secondary);
    expect(tester.getSize(button).height, LookDialogAction.height);
  });

  testWidgets('the metadata editor: an "add" field keeps what is typed, and empties once added', (tester) async {
    late StateSetter rebuild;
    // The editor adds to the lists it is given, as it does to the server's.
    final fields = <String, dynamic>{
      'Genres': <String>['Drama'],
      'Name': 'Film',
    };
    await pumpDpad(
      tester,
      child: StatefulBuilder(
        builder: (context, setState) {
          rebuild = setState;
          return EditFields(fields: fields, json: const {});
        },
      ),
    );
    await tester.tap(find.byTooltip('Show more'));
    await tester.pump(const Duration(milliseconds: 300));
    final add = find.descendant(of: find.widgetWithText(OutlinedTextField, 'Add'), matching: find.byType(TextField));
    expect(add, findsOneWidget);
    final controller = tester.widget<TextField>(add).controller!;
    controller.text = 'Comedy';
    rebuild(() {});
    await tester.pump();
    expect(tester.widget<TextField>(add).controller, same(controller), reason: 'one controller for the field, kept');
    expect(controller.text, 'Comedy');
    await lookCaptureAfter(tester, 'metadata');
    // Added, the field is empty for the next one.
    tester.widget<OutlinedTextField>(find.widgetWithText(OutlinedTextField, 'Add')).onSubmitted!('Comedy');
    await tester.pump();
    expect(controller.text, isEmpty);
  });

  testWidgets('player settings: an account with no user settings yet shows the page, without the skip lengths', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await pumpDpad(
      tester,
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs), ...playerFakes],
      child: Consumer(builder: (context, ref, _) => ListView(children: [for (final category in buildPlayerSettingsCategories(context, ref)) ...category.items])),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Skip forward length'), findsNothing);
    expect(find.text('Skip back length'), findsNothing);
  });

  group('settings page gutter', () {
    Widget page(BuildContext context) => Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 2,
          child: SettingsScaffold(
            key: const Key('list'),
            label: 'Settings',
            showBackButton: false,
            items: [
              SettingsListTile(label: const Text('Chudder'), selected: true, icon: Icons.tv, onTap: () {}),
              SettingsListTile(label: const Text('Profile'), icon: Icons.person, onTap: () {}),
              SettingsListTile(label: const Text('Player'), icon: Icons.play_arrow, onTap: () {}),
            ],
          ),
        ),
        Expanded(
          flex: 3,
          child: SettingsScaffold(
            key: const Key('page'),
            label: 'Chudder',
            showBackButton: false,
            items: [
              ...settingsListGroup(context, const Text('Group'), [
                SettingsListTileCheckbox(label: const Text('A setting'), value: true, onChanged: (_) {}),
                SettingsListTile(label: const Text('Another'), onTap: () {}),
              ]),
              SettingsListTile(key: const Key('loose'), label: const Text('A loose row'), onTap: () {}),
            ],
          ),
        ),
      ],
    );

    Future<void> check(WidgetTester tester, Size size) async {
      await pumpDpad(
        tester,
        size: size,
        child: Builder(builder: page),
      );
      final context = tester.element(find.byKey(const Key('page')));
      final gutter = SettingsScaffold.gutterOf(context);
      expect(gutter, AdaptiveLayout.viewSizeOf(context) >= ViewSize.desktop ? 24 : 16);
      for (final pane in ['list', 'page']) {
        final paneRect = tester.getRect(find.byKey(Key(pane)));
        final rows = find.descendant(of: find.byKey(Key(pane)), matching: find.byType(FocusButton));
        expect(rows, findsWidgets);
        for (final row in rows.evaluate()) {
          final rect = tester.getRect(find.byWidget(row.widget));
          // Within a glass group's hairline, a pixel further in.
          expect(rect.left - paneRect.left, closeTo(gutter, 1), reason: 'every $pane row starts one gutter in');
          expect(paneRect.right - rect.right, closeTo(gutter, 1), reason: 'and ends one gutter short');
        }
      }
      await lookCaptureAfter(tester, 'settings');
    }

    testWidgets('two panes on a television', (tester) => check(tester, tvSize));
    testWidgets('two panes on a laptop', (tester) => check(tester, const Size(1280, 800)));
  });

  group('a sheet with a header of its own', () {
    Future<void> open(WidgetTester tester) => openDpad(
      tester,
      (context) => showLookModalBottomSheet<void>(
        context: context,
        builder: (context) => LookSheet(
          header: const LookPanelHeader(title: 'Cast to', subtitle: 'Looking for devices'),
          child: ListView(
            shrinkWrap: true,
            children: [LookTile(title: const Text('Living room'), onTap: () {})],
          ),
        ),
      ),
    );

    testWidgets('on a television: the close at the end of the header\'s line, every stop reachable', (tester) async {
      await open(tester);
      final header = tester.getRect(find.byType(LookPanelHeader));
      final close = tester.getRect(find.byType(LookCloseButton));
      expect(close.center.dy, closeTo(header.center.dy, 1), reason: 'on the header\'s line');
      expect(close.left, greaterThanOrEqualTo(header.right - LookPanelHeader.endInset - 1));
      final walk = await walkDpad(tester);
      walk.expectAllReachable(within: find.byType(LookSheet));
      await lookCaptureAfter(tester, 'sheets');
    });
  });

  group('glass focus marks', () {
    Widget glassApp(Widget child) {
      final theme = FladderTheme.theme(
        FladderTheme.defaultScheme(Brightness.dark),
        DynamicSchemeVariant.tonalSpot,
        look: ButtonLook.glass,
      );
      return ProviderScope(
        child: AdaptiveLayout(
          data: dpadLayout(tvSize),
          child: MaterialApp(
            theme: theme,
            darkTheme: theme,
            themeMode: ThemeMode.dark,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: child),
          ),
        ),
      );
    }

    Color fillOf(WidgetTester tester, Finder button) {
      final box = tester.widget<AnimatedContainer>(
        find.descendant(of: button, matching: find.byType(AnimatedContainer)).first,
      );
      return (box.decoration! as BoxDecoration).color!;
    }

    testWidgets('a focused chosen row is the chosen pane with the glow, not the pane plus a wash', (tester) async {
      tester.view.physicalSize = tvSize;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        glassApp(
          Column(
            children: [
              LookChoiceRow(key: const Key('chosen'), title: 'Chosen', selected: true, autofocus: false, onTap: () {}),
              LookChoiceRow(key: const Key('other'), title: 'Other', selected: false, autofocus: false, onTap: () {}),
            ],
          ),
        ),
      );
      final chosen = find.descendant(of: find.byKey(const Key('chosen')), matching: find.byType(LookButton));
      final other = find.descendant(of: find.byKey(const Key('other')), matching: find.byType(LookButton));
      final look = ButtonLookData.of(tester.element(chosen));
      final restChosen = fillOf(tester, chosen);
      expect(restChosen, look.rowSelectedFill);

      focusNodeIn(chosen).requestFocus();
      await tester.pumpAndSettle();
      expect(fillOf(tester, chosen), restChosen, reason: 'focus adds the glow ring only');

      focusNodeIn(other).requestFocus();
      await tester.pumpAndSettle();
      expect(fillOf(tester, other), Colors.transparent, reason: 'a focused row is the glow on the page');
      expect(_focused(), focusNodeIn(other));
    });

    testWidgets('a switched-on mark in glass is the main action\'s pair: solid fill, dark inside', (tester) async {
      await tester.pumpWidget(glassApp(const Center(child: LookStateMark(kind: LookMarkKind.checkbox, value: true))));
      final context = tester.element(find.byType(LookStateMark));
      final look = ButtonLookData.of(context);
      expect(LookStateMark.onColor(context), look.primaryFill);
      final tick = tester.widget<Icon>(find.byIcon(Icons.check_rounded));
      expect(tick.color, look.primaryContent);
    });
  });

  // Every toggle, mark and chosen control in the current look, at rest,
  // focused, and focused while chosen - for the eye (captures), and so a
  // remote reaches them all.
  testWidgets('toggles, marks and chosen controls: on, off, chosen and focused', (tester) async {
    final values = <String, bool>{'switch': true, 'box': true, 'radio': true};
    await pumpDpad(
      tester,
      size: const Size(1100, 900),
      child: StatefulBuilder(
        builder: (context, setState) => ListView(
          padding: const EdgeInsets.all(24),
          children: [
            LookTile.toggle(title: const Text('Switch on'), value: values['switch']!, onTap: () {}),
            LookTile.toggle(title: const Text('Switch off'), value: false, onTap: () {}),
            LookTile.checkbox(title: const Text('Box on'), value: values['box'], onTap: () {}),
            LookTile.checkbox(title: const Text('Box off'), value: false, onTap: () {}),
            LookTile.radio(title: const Text('Radio on'), value: values['radio']!, onTap: () {}),
            LookTile.radio(title: const Text('Radio off'), value: false, onTap: () {}),
            LookTile(title: const Text('Selected tile'), selected: true, onTap: () {}),
            SettingsListTileCheckbox(label: const Text('Setting on'), value: true, onChanged: (_) {}),
            SettingsListTileCheckbox(label: const Text('Setting off'), value: false, onChanged: (_) {}),
            LookChoiceRow(title: 'Chosen row', selected: true, autofocus: false, onTap: () {}),
            LookChoiceRow(title: 'Other row', selected: false, autofocus: false, onTap: () {}),
            const SizedBox(height: 12),
            LookChoiceChips<int>(options: const {0: 'Chosen chip', 1: 'Other chip'}, selected: 0, onSelected: (_) {}),
            const SizedBox(height: 12),
            SizedBox(
              height: 40,
              child: ExpressiveButtonGroup<int>(
                options: const [
                  ButtonGroupOption(value: 0, child: Text('Chosen')),
                  ButtonGroupOption(value: 1, child: Text('Segment')),
                ],
                selectedValues: const {0},
                onSelected: (_) {},
              ),
            ),
          ],
        ),
      ),
    );
    await lookCaptureAfter(tester, 'toggles');
    for (final label in ['Switch on', 'Box on', 'Chosen row', 'Selected tile', 'Chosen chip', 'Chosen', 'Setting on']) {
      final control = find.ancestor(of: find.text(label), matching: find.byType(FocusButton)).first;
      focusNodeIn(control).requestFocus();
      await tester.pump(const Duration(milliseconds: 300));
      await lookCaptureAfter(tester, 'toggles');
    }
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(ListView));
  });
}
