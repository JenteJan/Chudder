// A settings row's value: one line in its own box, beside the title while it
// takes at most 45% of the row, on a line of its own under the description
// when it is wider. On a phone a picker's description runs the full width
// under the title line; a wide row keeps the description beside the box.
// On spotlight's lit row the box turns over, so its value stays readable.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/settings_row_layout.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';

Future<void> pumpRow(
  WidgetTester tester,
  Widget row, {
  double width = 360,
  ButtonLook look = ButtonLook.glass,
  InputDevice input = InputDevice.touch,
  Brightness brightness = Brightness.dark,
}) async {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final theme = FladderTheme.theme(FladderTheme.defaultScheme(brightness), DynamicSchemeVariant.tonalSpot, look: look);
  await tester.pumpWidget(
    ProviderScope(
      child: AdaptiveLayout(
        data: AdaptiveLayoutModel(
          viewSize: width < 600 ? ViewSize.phone : ViewSize.tablet,
          layoutMode: width < 600 ? LayoutMode.single : LayoutMode.dual,
          inputDevice: input,
          television: input == InputDevice.dPad,
          platform: TargetPlatform.android,
          isDesktop: false,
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
            body: Align(alignment: Alignment.topCenter, child: row),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Widget picker(String value, {String description = 'Information to show in home banner', bool autoFocus = false}) =>
    SettingsListTileEnum(
      label: const Text('Banner information'),
      subLabel: Text(description),
      current: value,
      autoFocus: autoFocus,
      itemBuilder: (context) => [
        for (final name in [value, 'Next up'])
          ItemActionButton(label: Text(name), selected: name == value, action: () {}),
      ],
    );

Rect rectOf(WidgetTester tester, Finder finder) => tester.getRect(finder);

Finder box() => find.byType(EnumBox);

double contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final (hi, lo) = la > lb ? (la, lb) : (lb, la);
  return (hi + 0.05) / (lo + 0.05);
}

/// The fill a [LookButton] paints, from its own box.
Color fillOf(WidgetTester tester, Finder button) {
  final container = tester.widget<AnimatedContainer>(
    find.descendant(of: button, matching: find.byType(AnimatedContainer)).first,
  );
  return (container.decoration! as BoxDecoration).color!;
}

void main() {
  testWidgets('a long value moves under the description and stays on one line', (tester) async {
    await pumpRow(tester, picker('Last watched'));
    final value = rectOf(tester, box());
    final description = rectOf(tester, find.text('Information to show in home banner'));
    final title = rectOf(tester, find.text('Banner information'));
    expect(value.top, greaterThanOrEqualTo(description.bottom), reason: 'the box is under the description');
    expect(value.left, moreOrLessEquals(title.left, epsilon: 0.5), reason: 'from the start of the row');
    final paragraph = tester.renderObject<RenderParagraph>(find.text('Last watched'));
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(paragraph.size.height, lessThan(paragraph.text.style!.fontSize! * 2), reason: 'the value wrapped');
    // The title has the row to itself.
    expect(title.height, lessThan(30));
  });

  testWidgets('a short value stays beside the title, the description under both on a phone', (tester) async {
    await pumpRow(tester, picker('Off'));
    final value = rectOf(tester, box());
    final title = rectOf(tester, find.text('Banner information'));
    final description = rectOf(tester, find.text('Information to show in home banner'));
    expect(value.left, greaterThan(title.right), reason: 'beside the title');
    expect(value.center.dy, lessThan(description.top), reason: 'on the title line');
    expect(description.top, greaterThanOrEqualTo(value.bottom - 0.5), reason: 'the description runs under the box');
  });

  testWidgets('on a wide row the description stays beside the box, as before', (tester) async {
    await pumpRow(tester, picker('Off'), width: 900);
    final value = rectOf(tester, box());
    final description = rectOf(tester, find.text('Information to show in home banner'));
    expect(description.right, lessThan(value.left));
    expect(value.top, lessThan(description.bottom));
  });

  testWidgets('a value wider than the whole row is cut short, on one line', (tester) async {
    await pumpRow(tester, picker('A value far too long for any phone row at all'));
    final paragraph = tester.renderObject<RenderParagraph>(find.text('A value far too long for any phone row at all'));
    expect(paragraph.didExceedMaxLines, isTrue, reason: 'ellipsis');
    expect(paragraph.size.height, lessThan(paragraph.text.style!.fontSize! * 2));
    expect(rectOf(tester, box()).right, lessThanOrEqualTo(360 - 16 + 0.5));
  });

  testWidgets('a field that fills its room: its own line on a phone, beside its words on a wide row, '
      'whatever is typed in it', (tester) async {
    final controller = TextEditingController(text: 'x');
    addTearDown(controller.dispose);
    Widget field() => SettingsListTile(
      label: const Text('Cache path'),
      subLabel: const Text('Where the server keeps its cache'),
      trailing: TextField(controller: controller),
    );
    SettingsRowPlacement? placement() =>
        tester.renderObject<RenderSettingsRowBody>(find.byType(SettingsRowBody)).placement;
    await pumpRow(tester, field());
    expect(placement(), SettingsRowPlacement.below);
    controller.text = '/a/much/longer/path/to/the/cache';
    await tester.pump();
    expect(placement(), SettingsRowPlacement.below);
    await pumpRow(tester, field(), width: 900);
    expect(placement(), SettingsRowPlacement.beside);
    controller.text = 'x';
    await tester.pump();
    expect(placement(), SettingsRowPlacement.beside, reason: 'typing does not move it');
    expect(rectOf(tester, find.byType(TextField)).width, closeTo((900 - 32) * 0.5, 1));
  });

  testWidgets('right to left: the box at the start of its line is on the right', (tester) async {
    await pumpRow(tester, Directionality(textDirection: TextDirection.rtl, child: picker('Last watched')));
    final value = rectOf(tester, box());
    final title = rectOf(tester, find.text('Banner information'));
    expect(value.right, moreOrLessEquals(title.right, epsilon: 0.5));
    await pumpRow(tester, Directionality(textDirection: TextDirection.rtl, child: picker('Off')));
    expect(rectOf(tester, box()).left, moreOrLessEquals(16, epsilon: 0.5), reason: 'the end of the title line');
  });

  test('the rule: switches beside, a narrow row its title line, a wide control below', () {
    SettingsRowPlacement at(double width, double control, {bool isSwitch = false}) =>
        SettingsRowLayout.placementFor(width: width, controlWidth: control, isSwitch: isSwitch);
    expect(at(300, 60, isSwitch: true), SettingsRowPlacement.beside);
    expect(
      SettingsRowLayout.placementFor(width: 300, controlWidth: 10, controlFills: true),
      SettingsRowPlacement.below,
    );
    expect(at(300, 120), SettingsRowPlacement.titleLine);
    expect(at(300, 140), SettingsRowPlacement.below);
    expect(at(600, 140), SettingsRowPlacement.beside);
    expect(at(600, 280), SettingsRowPlacement.beside, reason: 'a wide row keeps half of it for the control');
    expect(at(600, 310), SettingsRowPlacement.below);
    expect(at(419, 100), SettingsRowPlacement.titleLine);
    expect(at(420, 100), SettingsRowPlacement.beside);
  });

  testWidgets('a switch row keeps its switch beside the title and description on a phone', (tester) async {
    await pumpRow(
      tester,
      SettingsListTileCheckbox(
        label: const Text('Wide cards'),
        subLabel: const Text('Landscape artwork instead of posters, a longer line'),
        value: true,
        onChanged: (_) {},
      ),
    );
    final description = rectOf(tester, find.text('Landscape artwork instead of posters, a longer line'));
    final row = tester.renderObject<RenderSettingsRowBody>(find.byType(SettingsRowBody));
    expect(row.placement, SettingsRowPlacement.beside);
    expect(description.right, lessThan(360 - 16 - 40));
  });

  testWidgets('a dependent on a narrow row stands in a little, with a line at the start', (tester) async {
    await pumpRow(tester, SettingsWithDependents(parent: picker('Off'), show: true, dependents: [picker('On')]));
    final titles = find.text('Banner information');
    final parent = rectOf(tester, titles.first);
    final dependent = rectOf(tester, titles.last);
    expect(dependent.left - parent.left, SettingsWithDependents.narrowIndent);
    final line = find.descendant(
      of: find.byType(SettingsWithDependents),
      matching: find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.painter.runtimeType.toString() == '_DependentsLine',
      ),
    );
    expect(line, findsOneWidget, reason: 'the line at the start of the dependents');
  });

  testWidgets('a dependent on a wide row stands in further, with the same line', (tester) async {
    await pumpRow(
      tester,
      SettingsWithDependents(parent: picker('Off'), show: true, dependents: [picker('On')]),
      width: 900,
    );
    final titles = find.text('Banner information');
    expect(rectOf(tester, titles.last).left - rectOf(tester, titles.first).left, SettingsWithDependents.indent);
    final line = find.descendant(
      of: find.byType(SettingsWithDependents),
      matching: find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.painter.runtimeType.toString() == '_DependentsLine',
      ),
    );
    expect(line, findsOneWidget, reason: 'wide rows show the line too');
  });

  for (final light in [false, true]) {
    testWidgets('spotlight: the value box on a lit row turns over and stays readable${light ? ' (light)' : ''}', (
      tester,
    ) async {
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
      await pumpRow(
        tester,
        picker('Detailed', autoFocus: true),
        width: 900,
        look: ButtonLook.spotlight,
        input: InputDevice.dPad,
        brightness: light ? Brightness.light : Brightness.dark,
      );
      final context = tester.element(box());
      final look = ButtonLookData.of(context);
      final rowButton = find.ancestor(of: box(), matching: find.byType(LookButton)).first;
      expect(fillOf(tester, rowButton), look.focusFill, reason: 'the row is lit');
      final valueButton = find.descendant(of: box(), matching: find.byType(LookButton));
      final fill = fillOf(tester, valueButton);
      final ink = tester.renderObject<RenderParagraph>(find.text('Detailed')).text.style!.color!;
      expect(fill, look.focusContent, reason: "the row's ink as the box's fill");
      expect(contrast(ink, fill), greaterThan(7), reason: 'the value on its box');
      expect(contrast(fill, look.focusFill), greaterThan(7), reason: 'the box on the lit row');
    });
  }

  testWidgets('classic and glass rows keep their own value box when focused', (tester) async {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
    for (final look in [ButtonLook.classic, ButtonLook.glass]) {
      await pumpRow(tester, picker('Detailed', autoFocus: true), width: 900, look: look, input: InputDevice.dPad);
      final data = ButtonLookData.of(tester.element(box()));
      final valueButton = find.descendant(of: box(), matching: find.byType(LookButton));
      expect(fillOf(tester, valueButton), data.secondaryFill, reason: look.name);
    }
  });
}
