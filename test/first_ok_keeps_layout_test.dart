import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';

/// A remote's arrows count as a keyboard's until its OK says otherwise. That
/// OK opens a page, and must not build everything behind it again.
void main() {
  late SharedPreferences preferences;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
  });

  testWidgets('the first OK after the arrows leaves the layout alone', (tester) async {
    var layout = 0;
    var pad = 0;
    PadSource? source;
    final page = Column(
      children: [
        Builder(builder: (context) {
          AdaptiveLayout.of(context);
          layout++;
          return const SizedBox();
        }),
        Builder(builder: (context) {
          source = AdaptiveLayout.padSourceOf(context);
          pad++;
          return const SizedBox();
        }),
      ],
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWith((ref) => preferences)],
      child: MaterialApp(home: AdaptiveLayoutBuilder(child: (context) => page)),
    ));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(source, PadSource.keyboard);
    final (layoutBefore, padBefore) = (layout, pad);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(source, PadSource.controller);
    expect(pad, padBefore + 1);
    expect(layout, layoutBefore);
  });
}
