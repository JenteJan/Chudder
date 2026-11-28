// Spinners and progress bars take the look's light: glass is white on a faint
// track (it was the accent), spotlight keeps its accent, and every look has
// round ends.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';

ThemeData _theme(ButtonLook look) =>
    FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot, look: look);

void main() {
  test('glass spinners are white on a faint track', () {
    final p = _theme(ButtonLook.glass).progressIndicatorTheme;
    expect(p.color, Colors.white);
    expect(p.circularTrackColor!.a, lessThan(0.2));
  });

  test('spotlight spinners use the accent', () {
    final t = _theme(ButtonLook.spotlight);
    expect(t.progressIndicatorTheme.color, t.colorScheme.primary);
  });

  for (final look in ButtonLook.values) {
    test('${look.name} spinners have round ends', () {
      expect(_theme(look).progressIndicatorTheme.strokeCap, StrokeCap.round);
    });
  }

  testWidgets('the app spinner takes the look colour', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: _theme(ButtonLook.glass), home: const Center(child: LookSpinner())));
    final paint = tester.widget<CustomPaint>(
      find.descendant(of: find.byType(LookSpinner), matching: find.byType(CustomPaint)),
    );
    // ignore: avoid_dynamic_calls
    expect((paint.painter as dynamic).color, Colors.white);
    await tester.pumpWidget(const SizedBox());
  });

  test('no stock indeterminate spinners outside the shared one', () {
    // A spinner without progress is the app's LookSpinner; the stock one
    // stays only where it shows a real value.
    final offenders = <String>[];
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final text = file.readAsStringSync();
      for (final m in RegExp(r'CircularProgressIndicator(\.adaptive)?\(').allMatches(text)) {
        final args = text.substring(m.end, (m.end + 300).clamp(0, text.length));
        if (!RegExp(r'\bvalue:').hasMatch(args)) offenders.add('${file.path}:${m.start}');
      }
    }
    expect(offenders, isEmpty);
  });
}
