// A settings page is one list made from every setting it shows: a row that
// comes out as it was is left as it was, and still does what its newest
// widget says when pressed.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import 'dpad/dpad_walk.dart';

void main() {
  late StateSetter rebuild;

  Future<void> show(WidgetTester tester, List<Widget> Function() rows) => pumpDpad(
        tester,
        child: Material(
          child: StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return ListView(children: rows());
            },
          ),
        ),
      );

  /// The rows' buttons, by title, as they are in the tree now.
  Widget button(WidgetTester tester, String title) =>
      tester.widget(find.ancestor(of: find.text(title), matching: find.byType(LookButton)).first);

  testWidgets('pressing one switch leaves the rows beside it as they were', (tester) async {
    final on = {'One': false, 'Two': false};
    await show(tester, () => [
          for (final title in on.keys)
            SettingsListTileCheckbox(
              label: Text(title),
              value: on[title]!,
              onChanged: (value) => rebuild(() => on[title] = value!),
            ),
        ]);
    final (one, two) = (button(tester, 'One'), button(tester, 'Two'));
    focusNodeIn(find.widgetWithText(SettingsListTile, 'One')).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(on, {'One': true, 'Two': false});
    expect(button(tester, 'One'), isNot(same(one)), reason: 'its switch moved');
    expect(button(tester, 'Two'), same(two), reason: 'nothing about it changed');
  });

  testWidgets('a kept row does what its newest widget says', (tester) async {
    var pressed = '';
    var version = 'old';
    await show(tester, () {
      final now = version;
      return [SettingsListTile(label: const Text('Row'), onTap: () => pressed = now)];
    });
    final before = button(tester, 'Row');
    rebuild(() => version = 'new');
    await tester.pump();
    expect(button(tester, 'Row'), same(before));
    await tester.tap(find.byType(SettingsListTile));
    await tester.pumpAndSettle();
    expect(pressed, 'new');
  });

  testWidgets('a value that changes shows, and the choices are the newest', (tester) async {
    var value = 'a';
    var choices = ['a', 'b'];
    await show(tester, () => [
          Builder(
            builder: (context) => SettingsListTileEnum.choice<String>(
              context,
              label: const Text('Pick'),
              value: value,
              choices: choices,
              labelOf: (_, choice) => 'choice $choice',
              onChanged: (choice) => rebuild(() => value = choice),
            ),
          ),
        ]);
    expect(find.text('choice a'), findsOneWidget);
    rebuild(() => choices = ['a', 'b', 'c']);
    await tester.pump();
    focusNodeIn(find.widgetWithText(SettingsListTile, 'Pick')).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    Focus.of(tester.element(find.text('choice c'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(value, 'c');
    expect(find.descendant(of: find.byType(EnumBox), matching: find.text('choice c')), findsOneWidget);
  });

  testWidgets('a line under the title, a mark or being switched off are not kept from showing', (tester) async {
    var sub = 'before';
    var off = false;
    await show(tester, () => [
          SettingsListTile(label: const Text('Row'), subLabel: Text(sub), enabled: !off, onTap: off ? null : () {}),
        ]);
    rebuild(() => sub = 'after');
    await tester.pump();
    expect(find.text('after'), findsOneWidget);
    final before = button(tester, 'Row');
    rebuild(() => off = true);
    await tester.pump();
    expect(button(tester, 'Row'), isNot(same(before)));
  });
}
