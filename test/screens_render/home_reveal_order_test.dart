// Home fills in from the top on the television: the banner and the rows to
// carry on with come before the Latest rows, even when the server answers
// the Latest rows first - which it usually does, Next up being the slowest
// thing it is asked. The page used to build itself bottom first, the banner
// landing on top of rows already there and the remote's selection left down
// in a Latest row.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/shared/media/detailed_banner.dart';
import 'package:chudder/theme/button_look.dart';

import 'harness/screen_app.dart';

/// Next up and Resume take two seconds, the Latest rows a tenth of one.
Duration? _slowTop(String endpoint, Map<Symbol, dynamic> args) =>
    switch (endpoint) {
      'showsNextUpGet' || 'userItemsResumeGet' => const Duration(seconds: 2),
      'usersUserIdItemsLatestGet' => const Duration(milliseconds: 100),
      _ => null,
    };

void main() {
  testWidgets(
    'the banner comes before the Latest rows, and takes the selection',
    (tester) async {
      final r = ScreenRender(
        tester,
        look: ButtonLook.values.first,
        size: ScreenSize.tv,
      );
      try {
        r.cat.responseDelay = _slowTop;
        final banner = find.byType(DetailedBanner);
        final latest = find.textContaining('Recently added in');

        // Every frame from the first: a Latest row is never there without the
        // banner over it.
        final seen = <String>[];
        void look(String when) {
          final hasBanner = banner.evaluate().isNotEmpty;
          final hasLatest = latest.hitTestable().evaluate().isNotEmpty;
          if (hasLatest && !hasBanner) {
            seen.add('Latest rows without the banner $when');
          }
        }

        await r.open('/dashboard');
        look('once the page opened');
        for (var i = 0; i < 30 && banner.evaluate().isEmpty; i++) {
          await tester.pump(const Duration(milliseconds: 100));
          look('at ${i * 100} ms');
        }
        await r.settle();
        look('once settled');

        expect(seen, isEmpty);
        expect(banner, findsOneWidget, reason: 'the banner came');

        final focused = FocusManager.instance.primaryFocus?.context;
        expect(
          focused?.findAncestorWidgetOfExactType<DetailedBanner>(),
          isNotNull,
          reason:
              'the remote starts on the banner, not on a row that was there before it',
        );

        // Under the banner, the Latest rows came too.
        expect(
          await r.scrollTo(latest),
          isTrue,
          reason: 'and the Latest rows under it',
        );
      } finally {
        await r.close();
      }
      expect(r.problems, isEmpty);
    },
  );
}
