// The number fields of the settings (skip lengths, buffer, downloads at once)
// keep what is typed into them through a rebuild of the page, and show a new
// value that comes from elsewhere. They made a new text controller with
// every build, so a rebuild while typing put the old number back.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/shared/input_fields.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';

import '../dpad/dpad_walk.dart';

void main() {
  testWidgets('typed digits survive a rebuild, and a new value shows', (tester) async {
    late StateSetter rebuild;
    var value = 30;
    final theme = FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot);
    // At a keyboard: a remote has to open a field before it types.
    await tester.pumpWidget(
      ProviderScope(
        child: AdaptiveLayout(
          data: dpadLayout(const Size(800, 600)).copyWith(inputDevice: InputDevice.pointer, television: false),
          child: MaterialApp(
            theme: theme,
            home: Material(
              child: Center(
                child: StatefulBuilder(
                  builder: (context, setState) {
                    rebuild = setState;
                    return IntInputField(value: value, suffix: 'Seconds');
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('30'), findsOneWidget);

    await tester.enterText(find.byType(EditableText), '45');
    rebuild(() {});
    await tester.pump();
    expect(find.text('45'), findsOneWidget, reason: 'still what was typed');

    // Set elsewhere while nobody types here.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    rebuild(() => value = 10);
    await tester.pump();
    expect(find.text('10'), findsOneWidget);
  });
}
