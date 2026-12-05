// On a television the details page opens on the play button on the artwork.
// Down from it is the play button at the start of the row of buttons under
// the chips: the remote went to the last genre or studio chip on the line,
// the one nearest the artwork button's middle, and skipped the row.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/shared/media/components/media_play_button.dart';

import 'harness/screen_app.dart';

void main() {
  for (final id in ['movie-0', 'show-0']) {
    renderScreen('details_artwork_down_$id', sizes: [ScreenSize.tv], (r) async {
      await r.open('/details?id=$id');
      await r.settle(rounds: 8);
      final plays = find.byType(MediaPlayButton);
      expect(plays, findsNWidgets(2), reason: 'one on the artwork, one in the row');
      bool holds(Finder button) {
        final focused = FocusManager.instance.primaryFocus?.context;
        if (focused == null) return false;
        return find.descendant(of: button, matching: find.byWidget(focused.widget)).evaluate().isNotEmpty;
      }

      // Which is which by where they stand: the artwork's is the higher.
      final ordered = [plays.at(0), plays.at(1)]
        ..sort((a, b) => r.tester.getTopLeft(a).dy.compareTo(r.tester.getTopLeft(b).dy));
      final (artwork, row) = (ordered[0], ordered[1]);
      expect(holds(artwork), isTrue, reason: 'the page opens on the artwork play button');

      await press(r, LogicalKeyboardKey.arrowDown);
      expect(holds(row), isTrue, reason: 'down lands on ${FocusManager.instance.primaryFocus}');
    });
  }
}
