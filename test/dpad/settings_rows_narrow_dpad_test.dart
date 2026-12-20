// On a narrow screen a settings row's value box can sit on its title line or
// on a line of its own under the description. Either way the remote stops on
// the row, never on the box, and the row opens the choices.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/settings_row_layout.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/item_actions.dart';

import 'dpad_walk.dart';

void main() {
  testWidgets('a box under its description is no stop of its own; the row opens the choices', (tester) async {
    String? picked;
    SettingsListTileEnum row(String label, String value, {bool autoFocus = false}) => SettingsListTileEnum(
      label: Text(label),
      subLabel: const Text('Which unfinished episodes of a show the row keeps'),
      current: value,
      autoFocus: autoFocus,
      itemBuilder: (context) => [
        for (final name in [value, 'Every one'])
          ItemActionButton(selected: name == value, label: Text(name), action: () => picked = name),
      ],
    );
    await pumpDpad(
      tester,
      size: const Size(360, 640),
      child: ListView(
        children: [row('Home banner', 'Off', autoFocus: true), row('Half-watched episodes', 'Last watched by anyone')],
      ),
    );
    final placements = tester
        .renderObjectList<RenderSettingsRowBody>(find.byType(SettingsRowBody))
        .map((row) => row.placement)
        .toList();
    expect(placements, [SettingsRowPlacement.titleLine, SettingsRowPlacement.below]);

    bool focusIn(String label) {
      final focused = FocusManager.instance.primaryFocus!.context!;
      final inBox = focused.findAncestorWidgetOfExactType<EnumBox>() != null;
      return !inBox &&
          find.descendant(of: find.byWidget(focused.widget), matching: find.text(label)).evaluate().isNotEmpty;
    }

    expect(focusIn('Home banner'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(focusIn('Half-watched episodes'), isTrue, reason: 'down lands on the next row, not a box');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Every one'), findsOneWidget, reason: 'the row opened its choices');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(picked, 'Every one');
  });
}
