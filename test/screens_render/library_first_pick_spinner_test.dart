// The Library tab, picking a library for the first time: its rows load
// under the app's own spinner in the middle of the page, not under the
// pull-to-refresh indicator.
//
// The pick went through the refresh indicator, which drops from the top of
// the page and landed over the label of the picker card the choice was just
// made on.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/library/library_screen.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';

import 'harness/screen_app.dart';

void main() {
  testWidgets(
    'a library picked for the first time loads under the page spinner, clear of the picker',
    (tester) async {
      final r = ScreenRender(
        tester,
        look: ButtonLook.values.first,
        size: ScreenSize.desktop,
      );
      try {
        await r.open('/libraries');
        r.cat.responseDelay = (endpoint, args) => const Duration(seconds: 1);

        await tester.tap(find.byKey(const Key('lib-shows')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          find.byType(RefreshProgressIndicator),
          findsNothing,
          reason: 'no pull indicator drops in',
        );
        final pageSpinner = find.descendant(
          of: find.byType(LookSpinnerOverlay),
          matching: find.byType(LookSpinner),
        );
        expect(
          pageSpinner,
          findsNothing,
          reason: 'nothing to say on a quick load',
        );

        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(RefreshProgressIndicator), findsNothing);
        expect(
          pageSpinner,
          findsOneWidget,
          reason: 'a slow load shows the page spinner',
        );
        final spinner = tester.getRect(pageSpinner);
        final picker = tester.getRect(find.byType(LibraryRow));
        expect(
          spinner.overlaps(picker),
          isFalse,
          reason: 'the spinner stays clear of the picker and its labels',
        );

        await r.settle(rounds: 20);
        expect(pageSpinner, findsNothing, reason: 'gone once the rows are in');
      } finally {
        await r.close();
      }
      expect(r.problems, isEmpty);
    },
  );
}
