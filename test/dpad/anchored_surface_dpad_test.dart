// Menus, pickers and small forms hang off the control that opened them when a
// pointer is in hand: below it (above it near the foot of the window), no dim
// over the page, the selection inside on the chosen entry, Escape closing it
// and giving the selection back. A remote and a finger keep their dialogs and
// sheets, and so does a pointer with nothing to hang from or no room.

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/widgets/navigation_scaffold/components/playback_chrome_actions.dart';
import 'package:chudder/screens/video_player/components/player_side_panel.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/option_dialogue.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';

import 'dpad_walk.dart';

const _desk = Size(1600, 900);

/// [child] on a page of [size] with [input] in hand.
Future<void> _pump(
  WidgetTester tester, {
  required Widget child,
  Size size = _desk,
  InputDevice input = InputDevice.pointer,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final theme = FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot);
  await tester.pumpWidget(
    ProviderScope(
      child: AdaptiveLayout(
        data: dpadLayout(size).copyWith(inputDevice: input, television: input == InputDevice.dPad, isDesktop: input == InputDevice.pointer),
        child: MaterialApp(
          theme: theme,
          debugShowCheckedModeBanner: false,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: child),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// A button at [alignment] that runs [onTap].
Widget _button(String label, VoidCallback onTap, {Alignment alignment = Alignment.topLeft, Key? key}) => Align(
  alignment: alignment,
  child: Padding(
    padding: const EdgeInsets.all(40),
    child: LookButton(key: key, role: LookRole.secondary, onTap: onTap, child: Text(label)),
  ),
);

List<String> _picked = [];

Future<List<String>> _openThemes(BuildContext context) => openMultiSelectOptions<String>(
  context,
  label: 'Theme',
  selected: const ['Dark'],
  items: const ['System', 'Light', 'Dark', 'Black'],
  onChanged: (values) => _picked = values,
  itemBuilder: (type, selected, tap) => LookTile.radio(value: selected, title: Text(type), onTap: () => tap()),
);

String? _focusedText(WidgetTester tester) {
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null) return null;
  final texts = find.descendant(of: find.byWidget(focused.widget), matching: find.byType(Text));
  if (texts.evaluate().isEmpty) return null;
  return (texts.evaluate().first.widget as Text).data;
}

void main() {
  setUp(() => _picked = []);

  group('placement', () {
    AnchoredLayout layout(Rect anchor, {AnchoredSide prefer = AnchoredSide.below}) =>
        AnchoredLayout(anchor: anchor, width: 300, maxHeight: 500, prefer: prefer);
    const screen = Size(1000, 800);

    test('below the control, its start on the control\'s start', () {
      final place = layout(const Rect.fromLTWH(100, 100, 80, 40));
      expect(place.getPositionForChild(screen, const Size(300, 200)), const Offset(100, 146));
    });

    test('above the control when there is no room below', () {
      final place = layout(const Rect.fromLTWH(100, 700, 80, 40));
      final at = place.getPositionForChild(screen, const Size(300, 200));
      expect(at.dy + 200, lessThanOrEqualTo(700));
    });

    test('above when asked and it fits; below when it does not', () {
      final above = layout(const Rect.fromLTWH(100, 400, 80, 40), prefer: AnchoredSide.above);
      expect(above.getPositionForChild(screen, const Size(300, 200)).dy, 400 - 6 - 200);
      final low = layout(const Rect.fromLTWH(100, 50, 80, 40), prefer: AnchoredSide.above);
      expect(low.getPositionForChild(screen, const Size(300, 200)).dy, 96);
    });

    test('at the right edge it opens leftwards, its end on the control\'s end', () {
      final place = layout(const Rect.fromLTWH(900, 100, 80, 40));
      expect(place.getPositionForChild(screen, const Size(300, 200)).dx, 980 - 300);
    });

    test('never taller than the room on the larger side, never wider than the screen', () {
      final place = layout(const Rect.fromLTWH(100, 300, 80, 40));
      final constraints = place.getConstraintsForChild(BoxConstraints.loose(const Size(250, 800)));
      expect(constraints.maxWidth, 250 - 16);
      expect(constraints.maxHeight, 800 - 8 - 340 - 6);
    });
  });

  testWidgets('a picker opens by its button with a pointer, on the chosen entry, and Escape gives the selection back', (
    tester,
  ) async {
    final buttonKey = GlobalKey();
    await _pump(
      tester,
      child: Builder(builder: (context) => _button('Theme', () => _openThemes(context), key: buttonKey)),
    );
    // The selection on the button, as a keyboard user would have it.
    final buttonNode = focusNodeIn(find.byKey(buttonKey));
    buttonNode.requestFocus();
    await tester.pump();

    await tester.tap(find.text('Theme'));
    await tester.pumpAndSettle();

    final panel = find.byType(AnchoredPanel);
    expect(panel, findsOneWidget, reason: 'hangs off the button as a panel');
    expect(find.byType(Dialog), findsNothing, reason: 'not a dialog in the middle of the screen');
    expect(
      find.byType(ModalBarrier).evaluate().every((e) => (e.widget as ModalBarrier).color == null),
      isTrue,
      reason: 'nothing dims the page',
    );
    final button = tester.getRect(find.byKey(buttonKey));
    final rect = tester.getRect(panel);
    expect(rect.top, greaterThanOrEqualTo(button.bottom), reason: 'below its button');
    expect(rect.top - button.bottom, lessThan(16), reason: 'right by its button');
    expect((rect.left - button.left).abs(), lessThan(1), reason: 'lined up with its button');

    expect(_focusedText(tester), 'Dark', reason: 'the selection starts on the chosen theme');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(_focusedText(tester), 'Black');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_picked, ['Black']);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(panel, findsNothing, reason: 'Escape closes it');
    expect(FocusManager.instance.primaryFocus, buttonNode, reason: 'the selection is back on the button');
  });

  testWidgets('a click beside it closes it', (tester) async {
    await _pump(tester, child: Builder(builder: (context) => _button('Theme', () => _openThemes(context))));
    await tester.tap(find.text('Theme'));
    await tester.pumpAndSettle();
    expect(find.byType(AnchoredPanel), findsOneWidget);
    await tester.tapAt(const Offset(1200, 700));
    await tester.pumpAndSettle();
    expect(find.byType(AnchoredPanel), findsNothing);
  });

  testWidgets('near the foot of the window it opens above its button', (tester) async {
    final buttonKey = GlobalKey();
    await _pump(
      tester,
      child: Builder(
        builder: (context) =>
            _button('Theme', () => _openThemes(context), alignment: Alignment.bottomRight, key: buttonKey),
      ),
    );
    await tester.tap(find.text('Theme'));
    await tester.pumpAndSettle();
    final button = tester.getRect(find.byKey(buttonKey));
    final rect = tester.getRect(find.byType(AnchoredPanel));
    expect(rect.bottom, lessThanOrEqualTo(button.top), reason: 'above its button');
    expect(rect.right, lessThanOrEqualTo(_desk.width), reason: 'on the screen');
    expect((rect.right - button.right).abs(), lessThan(1), reason: 'its end on the button\'s end');
  });

  testWidgets('with nothing pressed (no anchor) a pointer gets the dialog', (tester) async {
    late BuildContext page;
    await _pump(
      tester,
      child: Builder(
        builder: (context) {
          page = context;
          return const SizedBox.expand();
        },
      ),
    );
    _openThemes(page);
    await tester.pumpAndSettle();
    expect(find.byType(AnchoredPanel), findsNothing);
    expect(find.byType(Dialog), findsOneWidget);
  });

  testWidgets('in a narrow window a pointer gets the dialog', (tester) async {
    await _pump(
      tester,
      size: const Size(560, 900),
      child: Builder(builder: (context) => _button('Theme', () => _openThemes(context))),
    );
    await tester.tap(find.text('Theme'));
    await tester.pumpAndSettle();
    expect(find.byType(AnchoredPanel), findsNothing);
    expect(find.byType(Dialog), findsOneWidget);
  });

  testWidgets('a remote keeps the dialog, starting on the chosen entry, and back closes it', (tester) async {
    await _pump(
      tester,
      input: InputDevice.dPad,
      size: tvSize,
      child: Builder(builder: (context) => _button('Theme', () => _openThemes(context))),
    );
    focusNodeIn(find.widgetWithText(LookButton, 'Theme')).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(AnchoredPanel), findsNothing);
    expect(find.byType(Dialog), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(Dialog));
    walk.expectAllReachable(within: find.byType(Dialog));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('the sheet of rows hangs off its button with a pointer and is a sheet by remote', (tester) async {
    var ran = 0;
    void open(BuildContext context) => showBottomSheetPill(
      context: context,
      title: 'More',
      content: (context, controller) => ListView(
        shrinkWrap: true,
        controller: controller,
        children: [
          ItemActionButton(label: const Text('One'), action: () => ran++),
          ItemActionButton(label: const Text('Two'), action: () => ran++),
        ].listTileItems(context),
      ),
    );
    final buttonKey = GlobalKey();
    await _pump(
      tester,
      child: Builder(builder: (context) => _button('More', () => open(context), key: buttonKey)),
    );
    await tester.tap(find.widgetWithText(LookButton, 'More'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    final rect = tester.getRect(find.byType(AnchoredPanel));
    expect(rect.top, greaterThanOrEqualTo(tester.getRect(find.byKey(buttonKey)).bottom));
    expect(_focusedText(tester), 'One', reason: 'the selection starts on the first row');
    await tester.tap(find.text('Two'));
    await tester.pumpAndSettle();
    expect(ran, 1);
    expect(find.byType(AnchoredPanel), findsNothing, reason: 'a row closes it');

    await _pump(
      tester,
      input: InputDevice.dPad,
      size: tvSize,
      child: Builder(builder: (context) => _button('More', () => open(context))),
    );
    focusNodeIn(find.widgetWithText(LookButton, 'More')).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(AnchoredPanel), findsNothing);
    expect(find.byType(BottomSheet), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(BottomSheet));
    walk.expectAllReachable(within: find.byType(BottomSheet));
  });

  testWidgets('a right click opens the menu at the point it landed on', (tester) async {
    await _pump(
      tester,
      child: Center(
        child: SizedBox(
          width: 400,
          height: 300,
          child: Builder(
            builder: (context) => LookButton(
              role: LookRole.secondary,
              onTap: () {},
              onSecondaryTapDown: (_) => showBottomSheetPill(
                context: context,
                content: (context, controller) => ListView(
                  shrinkWrap: true,
                  controller: controller,
                  children: [ItemActionButton(label: const Text('Remove'), action: () {})].listTileItems(context),
                ),
              ),
              child: const Text('Card'),
            ),
          ),
        ),
      ),
    );
    const point = Offset(700, 400);
    await tester.tapAt(point, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    final rect = tester.getRect(find.byType(AnchoredPanel));
    expect((rect.left - point.dx).abs(), lessThan(1));
    expect(rect.top - point.dy, inInclusiveRange(0, 10));
  });

  testWidgets('a picker\'s menu hangs off its box, on the chosen entry, and the keys work in it', (tester) async {
    String? picked;
    await _pump(
      tester,
      child: Align(
        alignment: Alignment.bottomLeft,
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: EnumBox(
            current: 'Medium',
            itemBuilder: (context) => [
              for (final name in ['Small', 'Medium', 'Large'])
                ItemActionButton(selected: name == 'Medium', label: Text(name), action: () => picked = name),
            ],
          ),
        ),
      ),
    );
    final box = tester.getRect(find.byType(EnumBox));
    await tester.tap(find.byType(EnumBox));
    await tester.pumpAndSettle();
    final menu = tester.getRect(find.text('Small').last);
    expect(menu.bottom, lessThanOrEqualTo(box.top), reason: 'above its box at the foot of the window');
    expect(_focusedText(tester), 'Medium');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(picked, 'Large');
  });

  testWidgets('a choice made in a menu opens what it opens from the menu\'s button', (tester) async {
    final buttonKey = GlobalKey();
    await _pump(
      tester,
      child: Builder(
        builder: (context) => Padding(
          padding: const EdgeInsets.all(40),
          child: Align(
            alignment: Alignment.topRight,
            child: KeyedSubtree(
              key: buttonKey,
              child: EnumBox(
                current: 'More',
                itemBuilder: (context) => [
                  ItemActionButton(label: const Text('Theme…'), action: () => _openThemes(context)),
                  ItemActionButton(label: const Text('Other'), action: () {}),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(EnumBox));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Theme…'));
    await tester.pumpAndSettle();
    final button = tester.getRect(find.byKey(buttonKey));
    final rect = tester.getRect(find.byType(AnchoredPanel));
    expect(rect.top, greaterThanOrEqualTo(button.bottom));
    expect((rect.right - button.right).abs(), lessThan(1), reason: 'by the menu\'s button at the right edge');
  });

  testWidgets('the player\'s quick choice sits above its button on the bar', (tester) async {
    final anchor = GlobalKey();
    late BuildContext page;
    await _pump(
      tester,
      child: Builder(
        builder: (context) {
          page = context;
          return Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: SizedBox(key: anchor, width: 44, height: 44),
            ),
          );
        },
      ),
    );
    showPlayerChoice(
      page,
      title: 'Speed',
      anchorKey: anchor,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final speed in ['0.5x', '1x', '2x'])
            LookTile.radio(value: speed == '1x', title: Text(speed), onTap: () {}),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final button = tester.getRect(find.byKey(anchor));
    final rect = tester.getRect(find.byType(AnchoredPanel));
    expect(rect.bottom, lessThanOrEqualTo(button.top));
    expect(rect.width, 340);
    expect(_focusedText(tester), '1x');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AnchoredPanel), findsNothing);
  });

  testWidgets('a dialog of the look draws itself as the panel in there', (tester) async {
    await _pump(
      tester,
      child: Builder(
        builder: (context) => _button(
          'Ask',
          () => showAnchoredDialog<void>(
            context: context,
            builder: (context) => LookAlertDialog(
              title: const Text('Rename'),
              content: const TextField(),
              actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Save'))],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ask'));
    await tester.pumpAndSettle();
    expect(find.byType(AnchoredPanel), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('Rename'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byType(AnchoredPanel), findsNothing);
  });

  // The player's own surfaces: SyncPlay and the cast picker (showChromeSheet)
  // and the episode and queue panels (showPlayerSidePanel) were sheets and
  // side panels over the picture even with a mouse.
  for (final kind in ['chrome sheet', 'side panel']) {
    for (final input in [InputDevice.pointer, InputDevice.dPad]) {
      testWidgets("the player's $kind: ${input == InputDevice.pointer ? 'by its button with a mouse' : 'as before on a remote'}",
          (tester) async {
        Future<void> open(BuildContext context) => kind == 'chrome sheet'
            ? showChromeSheet(
                context,
                name: 'test-sheet',
                header: (showClose) => PlayerSidePanelHeader(title: 'Group', subtitle: '', showClose: showClose),
                child: const Column(children: [Text('Entry one'), Text('Entry two')]),
              )
            : showPlayerSidePanel(
                context,
                builder: (context) => PlayerSidePanel(
                  header: const PlayerSidePanelHeader(title: 'Episodes', subtitle: ''),
                  child: ListView(children: const [Text('Entry one'), Text('Entry two')]),
                ),
              );
        await _pump(
          tester,
          input: input,
          child: Builder(
            builder: (context) => _button('Open', () => open(context), alignment: Alignment.bottomRight),
          ),
        );
        if (input == InputDevice.pointer) {
          await tester.tap(find.text('Open'));
        } else {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        }
        await tester.pumpAndSettle();
        expect(find.text('Entry one'), findsOneWidget);
        if (input == InputDevice.pointer) {
          expect(find.byType(AnchoredPanel), findsOneWidget, reason: 'not a panel by its button');
          final button = tester.getRect(find.text('Open'));
          final panel = tester.getRect(find.byType(AnchoredPanel));
          expect(panel.bottom, lessThanOrEqualTo(button.top), reason: 'not above its button at the foot: $panel');
          expect((panel.right - button.right).abs(), lessThan(80), reason: 'not by its button: $panel vs $button');
        } else {
          expect(find.byType(AnchoredPanel), findsNothing, reason: 'a remote keeps the sheet or the side panel');
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('Entry one'), findsNothing);
      });
    }
  }
}
