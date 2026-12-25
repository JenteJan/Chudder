// An order picked while a library still loads is asked for at once, not after
// the load it makes useless.

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart' show SortOrder;
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/theme/button_look.dart';

import 'harness/screen_app.dart';

const _library = 'lib-movies';
const _slow = Duration(seconds: 8);

void main() {
  /// A library whose requests take long where [slow] says so.
  Future<void> withLibrary(
    WidgetTester tester,
    bool Function(String name, Map<Symbol, dynamic> args) slow,
    Future<void> Function(ScreenRender r, LibrarySearchNotifier library) body,
  ) async {
    final r = ScreenRender(tester, look: ButtonLook.values.first, size: ScreenSize.desktop);
    await r.open('/dashboard');
    try {
      r.cat.requests.clear();
      r.cat.responseDelay = (name, args) => slow(name, args) ? _slow : null;
      r.router.push(LibrarySearchRoute(parentId: const [_library])).ignore();
      await r.settle(rounds: 8);
      await body(r, r.container.read(librarySearchProvider(const Key(_library)).notifier));
      r.cat.responseDelay = null;
      await tester.pump(_slow);
      await r.settle(rounds: 8);
    } finally {
      await r.close();
    }
  }

  bool ofTitles(Map<Symbol, dynamic> args) => args[#parentId] == _library && args[#limit] != null;
  bool descending(Map<Symbol, dynamic> args) => (args[#sortOrder] as List?)?.contains(SortOrder.descending) ?? false;

  testWidgets('another order while the first page is on its way', (tester) async {
    await withLibrary(tester, (name, args) => ofTitles(args) && !descending(args), (r, library) async {
      expect(library.state.posters, isEmpty);
      expect(library.state.loading, isTrue);
      library.setSortOrder(SortingOrder.descending);
      await r.settle(rounds: 8);
      expect(r.cat.requests.where((e) => ofTitles(e.$2) && descending(e.$2)), hasLength(1));
      final names = [for (final item in library.state.posters) item.name];
      expect(names, isNotEmpty);
      expect(library.state.loading, isFalse);

      // The answer to the first order comes after all, and changes nothing.
      await tester.pump(_slow);
      await r.settle(rounds: 8);
      expect([for (final item in library.state.posters) item.name], names);
    });
  });

  testWidgets('another order while only the filter lists are on their way', (tester) async {
    await withLibrary(tester, (name, args) => name.toLowerCase().contains('genres') || name.contains('Filters'), (
      r,
      library,
    ) async {
      library.setSortOrder(SortingOrder.descending);
      await r.settle(rounds: 8);
      expect(library.state.posters, isNotEmpty);
      expect(r.cat.requests.where((e) => ofTitles(e.$2) && descending(e.$2)), hasLength(1));
    });
  });
}
