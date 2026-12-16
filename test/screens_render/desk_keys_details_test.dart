// A film's page on a desktop steered with the arrow keys: one play button, in
// the action row. The artwork's own play button is a television's, and at a
// desk the two read as two Resume buttons.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/shared/media/components/media_play_button.dart';

import 'harness/screen_app.dart';

void main() {
  renderScreen('desk_keys_details', sizes: [ScreenSize.deskKeys, ScreenSize.tv], (r) async {
    await r.open('/details?id=movie-0');
    await r.settle(rounds: 8);

    final plays = find.byType(MediaPlayButton);
    if (r.size == ScreenSize.tv) {
      expect(plays, findsNWidgets(2), reason: 'a television keeps the artwork play button');
    } else {
      expect(plays, findsOneWidget, reason: 'a desk with the arrow keys showed two play buttons');
      // And the one there is still where the selection starts.
      final focused = FocusManager.instance.primaryFocus?.context;
      expect(focused, isNotNull);
      expect(
        find.descendant(of: plays, matching: find.byWidget(focused!.widget)),
        findsOneWidget,
        reason: 'the page does not open on the play button',
      );
    }
  });
}
