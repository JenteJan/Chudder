// The Library tab on the television, switching between libraries: going
// back to a library shows the rows it had at once, while they are asked for
// again behind them, its genre rows are not dealt again, and the remote stays
// on the library picker throughout.
//
// Every switch used to start from the rows of the library left behind,
// dimmed under a spinner, until the server had answered for the new one.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/screens/library/library_screen.dart';
import 'package:chudder/theme/button_look.dart';

import 'harness/screen_app.dart';

void main() {
  testWidgets(
    'a library picked again shows its rows at once and keeps its genre rows',
    (tester) async {
      final r = ScreenRender(
        tester,
        look: ButtonLook.values.first,
        size: ScreenSize.tv,
      );
      try {
        await r.open('/libraries');
        final films = {
          for (final item in r.cat.childrenOf('lib-movies', recursive: true))
            if (item.type == BaseItemKind.movie) item.name!,
        };
        bool filmsShown() =>
            films.any((name) => find.text(name).evaluate().isNotEmpty);
        expect(filmsShown(), isTrue, reason: 'the tab opens on the films');

        // From here every answer about a library takes a second.
        final genresAskedFor = <String?>[];
        r.cat.responseDelay = (endpoint, args) {
          if (endpoint == 'genresGet') {
            genresAskedFor.add(args[#parentId] as String?);
          }
          return const Duration(seconds: 1);
        };

        Future<void> pick(String id) async {
          await tester.tap(find.byKey(Key(id)));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
        }

        void expectPickerFocused(String why) {
          final focused = FocusManager.instance.primaryFocus?.context;
          expect(
            focused?.findAncestorWidgetOfExactType<LibraryRow>(),
            isNotNull,
            reason: why,
          );
        }

        await pick('lib-shows');
        await r.settle(rounds: 20);
        expect(filmsShown(), isFalse, reason: 'the shows are on screen');
        expectPickerFocused('the remote is on the picker after a switch');

        await pick('lib-movies');
        expect(
          filmsShown(),
          isTrue,
          reason: 'the films are back at once, not a second later',
        );
        expectPickerFocused('and the remote is still on the picker');

        await r.settle(rounds: 20);
        expect(filmsShown(), isTrue);
        expect(
          genresAskedFor,
          isNot(contains('lib-movies')),
          reason: 'the genre rows are kept, not dealt again',
        );
        expectPickerFocused('once the rows were asked for again too');
      } finally {
        await r.close();
      }
      expect(r.problems, isEmpty);
    },
  );
}
