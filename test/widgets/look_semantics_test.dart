// A screen reader hears what the rows' marks show: a switch on or off, a
// checkbox ticked, the chosen one of a set. The marks are pictures kept out
// of its way, so the row itself has to say it.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

import '../dpad/dpad_walk.dart';

void main() {
  testWidgets('switches, checkboxes and choices say their state', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpDpad(
      tester,
      child: Material(
        child: Column(
          children: [
            SettingsListTileCheckbox(label: const Text('Sync'), value: true, onChanged: (_) {}),
            LookTile.toggle(title: const Text('Blur'), value: false, onTap: () {}),
            LookTile.checkbox(title: const Text('Tick'), value: true, onTap: () {}),
            LookTile.radio(title: const Text('One'), value: true, onTap: () {}),
            LookChoiceRow(title: 'English', selected: true, onTap: () {}),
          ],
        ),
      ),
    );
    SemanticsNode of(String text) => tester.getSemantics(
      find
          .ancestor(
            of: find.text(text),
            matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.button == true),
          )
          .first,
    );

    expect(of('Sync'), isSemantics(hasToggledState: true, isToggled: true));
    expect(of('Blur'), isSemantics(hasToggledState: true, isToggled: false));
    expect(of('Tick'), isSemantics(hasCheckedState: true, isChecked: true));
    expect(of('One'), isSemantics(hasCheckedState: true, isChecked: true, isInMutuallyExclusiveGroup: true));
    expect(of('English'), isSemantics(hasSelectedState: true, isSelected: true));
    semantics.dispose();
  });
}
