// A drop-down setting opened by remote starts on one of its choices.
//
// The video player's choices marked none as the current one, and only a
// marked choice took the focus: the sheet opened with nothing selected, and
// the remote's presses went nowhere anyone could see.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/widgets/shared/item_actions.dart';

import 'dpad_walk.dart';

void main() {
  for (final marked in [false, true]) {
    testWidgets('the choices open on ${marked ? 'the marked one' : 'the first'}', (tester) async {
      String? picked;
      await pumpDpad(
        tester,
        child: Center(
          child: SettingsListTileEnum(
            autoFocus: true,
            label: const Text('Video player'),
            current: 'Default',
            itemBuilder: (context) => [
              for (final name in ['Default', 'Native', 'MPV'])
                ItemActionButton(
                  selected: marked && name == 'Native',
                  label: Text(name),
                  action: () => picked = name,
                ),
            ],
          ),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final focused = FocusManager.instance.primaryFocus?.context;
      expect(focused, isNotNull);
      expect(find.descendant(of: find.byWidget(focused!.widget), matching: find.text(marked ? 'Native' : 'Default')),
          findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(picked, marked ? 'MPV' : 'Native');
    });
  }

  // The choice in use far down a long list: the selection starts on it, and
  // it is in sight - it used to be neither, the rows below the fold not built.
  testWidgets('a long list opens on its marked choice, scrolled into sight', (tester) async {
    await pumpDpad(
      tester,
      child: Center(
        child: SettingsListTileEnum(
          autoFocus: true,
          label: const Text('Subtitles'),
          current: 'Track 36',
          itemBuilder: (context) => [
            for (var i = 1; i <= 40; i++)
              ItemActionButton(selected: i == 36, label: Text('Track $i'), action: () {}),
          ],
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final focused = FocusManager.instance.primaryFocus?.context;
    expect(focused, isNotNull);
    expect(find.descendant(of: find.byWidget(focused!.widget), matching: find.text('Track 36')), findsOneWidget,
        reason: 'the selection is not on the marked choice');
    final rect = FocusManager.instance.primaryFocus!.rect;
    final screen = Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(screen.contains(rect.center), isTrue, reason: 'the marked choice is out of sight: $rect');
  });
}
