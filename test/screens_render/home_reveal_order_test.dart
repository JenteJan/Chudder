// Home fills in from the top on the television: the banner and the rows to
// carry on with come before the Latest rows, even when the server answers
// the Latest rows first - which it usually does, Next up being the slowest
// thing it is asked. The page used to build itself bottom first, the banner
// landing on top of rows already there and the remote's selection left down
// in a Latest row.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/screens/shared/media/poster_row.dart';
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

  testWidgets('the rows to browse wait for the Latest rows that go over them', (tester) async {
    final r = ScreenRender(tester, look: ButtonLook.values.first, size: ScreenSize.desktop);
    try {
      r.cat.responseDelay = (endpoint, _) =>
          endpoint == 'usersUserIdItemsLatestGet' ? const Duration(milliseconds: 2500) : null;
      final rows = find.byType(PosterRow, skipOffstage: false);
      Set<String?> drawn() => {for (final row in tester.widgetList<PosterRow>(rows)) row.homeRow};
      bool browse(String? key) => key == HomeRowKeys.suggestions || key == HomeRowKeys.genres;
      bool library(String? key) => key?.startsWith(HomeRowKeys.library) ?? false;

      final early = <String>[];
      var came = false;
      await r.open('/dashboard');
      for (var i = 0; i < 40; i++) {
        final keys = drawn();
        if (keys.any(browse) && !keys.any(library)) early.add('at $i: $keys');
        came = came || keys.any(library);
        await tester.pump(const Duration(milliseconds: 100));
      }
      await r.settle();
      expect(early, isEmpty);
      expect(came, isTrue, reason: 'the Latest rows came');
      expect(await r.scrollTo(find.byWidgetPredicate((row) => row is PosterRow && browse(row.homeRow))), isTrue);
    } finally {
      await r.close();
    }
    expect(r.problems, isEmpty);
  });
}
