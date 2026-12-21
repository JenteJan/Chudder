// A settings row whose control is a field (a number, an address) is marked
// as a picker's row is: the look's one wash under the mouse anywhere on it,
// and its focus mark on the whole row while the field has the selection. The
// field draws no ring of its own there, its box turns over on spotlight's lit
// row, and a press anywhere on the row puts the selection in the field.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/shared/input_fields.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/widgets/shared/focus_ring.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_field_row.dart';

Future<void> _pump(
  WidgetTester tester, {
  ButtonLook look = ButtonLook.classic,
  Brightness brightness = Brightness.dark,
  InputDevice input = InputDevice.pointer,
  Widget? field,
}) async {
  tester.view.physicalSize = const Size(900, 600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final theme = FladderTheme.theme(FladderTheme.defaultScheme(brightness), DynamicSchemeVariant.tonalSpot, look: look);
  await tester.pumpWidget(
    ProviderScope(
      child: AdaptiveLayout(
        data: AdaptiveLayoutModel(
          viewSize: ViewSize.tablet,
          layoutMode: LayoutMode.dual,
          inputDevice: input,
          television: input == InputDevice.dPad,
          platform: TargetPlatform.windows,
          isDesktop: input != InputDevice.dPad,
          posterDefaults: const PosterDefaults(size: 350, ratio: 0.55),
          controller: const {},
          sideBarWidth: 0,
          topBarHeight: 0,
          statusBarHeight: 0,
        ),
        child: MaterialApp(
          theme: theme,
          darkTheme: theme,
          themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SettingsListTileEnum(
                  label: const Text('Banner information'),
                  current: 'Detailed',
                  itemBuilder: (context) => [
                    for (final name in ['Detailed', 'Next up'])
                      ItemActionButton(label: Text(name), selected: name == 'Detailed', action: () {}),
                  ],
                ),
                SettingsListTile(
                  label: const Text('Skip forward length'),
                  trailing: field ?? IntInputField(suffix: 'Seconds', value: 30, onChanged: (_) {}),
                ),
                SettingsListTileCheckbox(label: const Text('Wide cards'), value: true, onChanged: (_) {}),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// The look button drawing the row [label] is in.
Finder _row(String label) => find.ancestor(of: find.text(label), matching: find.byType(LookButton)).first;

/// The fill a [LookButton] paints, from its own box.
Color _fillOf(WidgetTester tester, Finder button) {
  final container = tester.widget<AnimatedContainer>(
    find.descendant(of: button, matching: find.byType(AnimatedContainer)).first,
  );
  return (container.decoration! as BoxDecoration).color!;
}

/// The focus mark painted over [button], if any.
LookFocusMarkPainter? _markOf(WidgetTester tester, Finder button) {
  for (final paint in tester.widgetList<CustomPaint>(find.descendant(of: button, matching: find.byType(CustomPaint)))) {
    if (paint.foregroundPainter is LookFocusMarkPainter) return paint.foregroundPainter! as LookFocusMarkPainter;
  }
  return null;
}

/// The stop the remote lands on in the field: the box round the text.
FocusNode _fieldStop(WidgetTester tester) => tester
    .widget<KeyboardListener>(
      find.descendant(of: find.byType(OutlinedTextField), matching: find.byType(KeyboardListener)),
    )
    .focusNode;

bool _fieldRing(WidgetTester tester) => tester
    .widgetList<FocusRing>(find.descendant(of: find.byType(OutlinedTextField), matching: find.byType(FocusRing)))
    .any((ring) => ring.visible);

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final (hi, lo) = la > lb ? (la, lb) : (lb, la);
  return (hi + 0.05) / (lo + 0.05);
}

/// The field row and the picker row, each focused by remote, both marked.
Future<(LookButton picker, LookButton field)> _focusBoth(WidgetTester tester) async {
  Focus.of(tester.element(find.text('Banner information'))).requestFocus();
  await tester.pumpAndSettle();
  final picker = tester.widget<LookButton>(_row('Banner information'));
  await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
  await tester.pumpAndSettle();
  return (picker, tester.widget<LookButton>(_row('Skip forward length')));
}

void main() {
  setUp(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional);
  tearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);

  for (final look in ButtonLook.values) {
    testWidgets('${look.name}: the field\'s row wears the picker row\'s focus mark, the field none', (tester) async {
      await _pump(tester, look: look, input: InputDevice.dPad);
      Focus.of(tester.element(find.text('Banner information'))).requestFocus();
      await tester.pumpAndSettle();
      final pickerFill = _fillOf(tester, _row('Banner information'));
      final pickerMark = _markOf(tester, _row('Banner information'));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(_fieldStop(tester).hasPrimaryFocus, isTrue, reason: 'down lands in the field');
      final row = _row('Skip forward length');
      expect(tester.widget<LookButton>(row).frame, isTrue, reason: 'the row round the field draws the mark');
      expect(_fillOf(tester, row), pickerFill, reason: 'the same fill as the focused picker row');
      final mark = _markOf(tester, row);
      expect(mark?.mark, pickerMark?.mark, reason: 'the same ring or glow');
      expect(mark?.ring, pickerMark?.ring);
      expect(_fieldRing(tester), isFalse, reason: 'no second ring round the field');
      expect(_markOf(tester, _row('Banner information')), isNull, reason: 'the picker row let go');
    });
  }

  testWidgets('glass grows the field\'s row as it grows a picker row', (tester) async {
    await _pump(tester, look: ButtonLook.glass, input: InputDevice.dPad);
    final (picker, field) = await _focusBoth(tester);
    expect(field.focusScale, isNotNull);
    expect(field.focusScale, picker.focusScale);
  });

  testWidgets('hovered anywhere, the field\'s row takes the picker row\'s one wash', (tester) async {
    for (final look in ButtonLook.values) {
      await _pump(tester, look: look);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.text('Banner information')));
      await tester.pumpAndSettle();
      final pickerWash = _fillOf(tester, _row('Banner information'));
      expect(pickerWash.a, greaterThan(0), reason: '${look.name}: the picker row is washed');
      await mouse.moveTo(tester.getCenter(find.text('Skip forward length')));
      await tester.pumpAndSettle();
      expect(_fillOf(tester, _row('Skip forward length')), pickerWash, reason: '${look.name}: on the words');
      expect(_fillOf(tester, _row('Banner information')).a, 0, reason: '${look.name}: one wash at a time');
      // Over the field itself, still the row's wash, and no ring.
      await mouse.moveTo(tester.getCenter(find.byType(OutlinedTextField)));
      await tester.pumpAndSettle();
      expect(_fillOf(tester, _row('Skip forward length')), pickerWash, reason: '${look.name}: on the field');
      expect(_markOf(tester, _row('Skip forward length')), isNull, reason: 'hover is no focus');
      await mouse.removePointer();
    }
  });

  testWidgets('a click on the row\'s words puts the selection in the field; the row is marked', (tester) async {
    await _pump(tester);
    final text = tester.widget<EditableText>(find.byType(EditableText)).focusNode;
    expect(text.hasFocus, isFalse);
    await tester.tapAt(tester.getTopLeft(find.text('Skip forward length')) + const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(text.hasFocus, isTrue, reason: 'the caret in the field');
    expect(tester.widget<LookButton>(_row('Skip forward length')).forceFocused, isTrue);
    expect(_markOf(tester, _row('Skip forward length')), isNotNull);
    expect(_fieldRing(tester), isFalse);
    // The field lets go, and the row's mark goes with it.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(_markOf(tester, _row('Skip forward length')), isNull);
  });

  testWidgets('a click in the field itself types there, once', (tester) async {
    await _pump(tester);
    await tester.tap(find.byType(EditableText));
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);
    await tester.enterText(find.byType(EditableText), '45');
    expect(find.text('45'), findsOneWidget);
  });

  for (final light in [false, true]) {
    testWidgets('spotlight: the field on a lit row turns over and stays readable${light ? ' (light)' : ''}', (
      tester,
    ) async {
      await _pump(
        tester,
        look: ButtonLook.spotlight,
        input: InputDevice.dPad,
        brightness: light ? Brightness.light : Brightness.dark,
      );
      await _focusBoth(tester);
      final look = ButtonLookData.of(tester.element(find.byType(OutlinedTextField)));
      final row = _row('Skip forward length');
      expect(_fillOf(tester, row), look.focusFill, reason: 'the row is lit');
      final box = tester
          .widgetList<AnimatedContainer>(
            find.descendant(of: find.byType(OutlinedTextField), matching: find.byType(AnimatedContainer)),
          )
          .map((c) => c.decoration)
          .whereType<BoxDecoration>()
          .firstWhere((d) => d.color != null)
          .color!;
      final ink = tester.widget<EditableText>(find.byType(EditableText)).style.color!;
      expect(box, look.focusContent, reason: "the row's ink as the box's fill");
      expect(_contrast(ink, box), greaterThan(7), reason: 'the value on its box');
      expect(_contrast(box, look.focusFill), greaterThan(7), reason: 'the box on the lit row');
    });
  }

  testWidgets('a field outside a settings row keeps its own ring', (tester) async {
    tester.view.physicalSize = const Size(600, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final theme = FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot);
    await tester.pumpWidget(
      ProviderScope(
        child: AdaptiveLayout(
          data: const AdaptiveLayoutModel(
            viewSize: ViewSize.tablet,
            layoutMode: LayoutMode.dual,
            inputDevice: InputDevice.dPad,
            television: true,
            platform: TargetPlatform.android,
            isDesktop: false,
            posterDefaults: PosterDefaults(size: 350, ratio: 0.55),
            controller: {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: MaterialApp(
            theme: theme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(
              body: Center(child: SizedBox(width: 300, child: OutlinedTextField(autoFocus: true))),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(LookFieldRow), findsNothing);
    expect(_fieldRing(tester), isTrue);
  });

  testWidgets('a row whose control is not a field is never marked by the row', (tester) async {
    await _pump(
      tester,
      field: TextButton(onPressed: () {}, child: const Text('Reset')),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('Skip forward length')));
    await tester.pumpAndSettle();
    expect(_fillOf(tester, _row('Skip forward length')).a, 0);
    Focus.of(tester.element(find.text('Reset'))).requestFocus();
    await tester.pumpAndSettle();
    expect(tester.widget<LookButton>(_row('Skip forward length')).forceFocused, isFalse);
  });
}
