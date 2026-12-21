// The Search tab's results follow the typing on every platform, cheaply:
// one request once typing pauses, nothing for a query that did not change,
// and an answer a newer search has overtaken never lands.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/screens/library_search/library_search_screen.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';

import 'harness/screen_app.dart';

/// The grid's requests: a page of items for a search, apart from the
/// suggestion list's.
class _Requests {
  /// The searches the grid asked for, once each however many libraries.
  List<String> get searches => grid.fold(<String>[], (list, term) {
    if (list.isEmpty || list.last != term) list.add(term);
    return list;
  });

  final List<String> grid = [];
  final List<String> suggestions = [];
  final List<int?> limits = [];

  Duration? record(String endpoint, Map<Symbol, dynamic> args, {Duration? Function(String term)? delay}) {
    final term = args[#searchTerm] as String?;
    if (term == null || term.isEmpty) return null;
    // The grid's first page counts its total, one request per library
    // searched; the rest are the suggestions and the rows under the grid.
    if (endpoint == 'usersUserIdItemsGet' && args[#enableTotalRecordCount] == true) {
      grid.add(term);
      limits.add(args[#limit] as int?);
      return delay?.call(term);
    }
    suggestions.add(term);
    return null;
  }
}

TextField _field(ScreenRender r) => r.tester.widget<TextField>(find.byType(TextField).first);

/// Types [text] a letter at a time, [gap] apart, the way a quick typist does.
Future<void> _typeQuickly(ScreenRender r, String text, {Duration gap = const Duration(milliseconds: 90)}) async {
  final start = _field(r).controller!.text;
  for (var i = 1; i <= text.length; i++) {
    await r.tester.enterText(find.byType(TextField).first, start + text.substring(0, i));
    await r.tester.pump(gap);
  }
}

void main() {
  // Typing "the general" quickly asks the server once, after the pause, in a
  // small first page; the posters already on screen are not built again per
  // letter.
  renderScreen('live_search_typing', sizes: const [ScreenSize.desktop], (r) async {
    await r.open('/search');
    final requests = _Requests();
    r.cat.responseDelay = (endpoint, args) => requests.record(endpoint, args);
    await _typeQuickly(r, 'the general');
    expect(requests.grid, isEmpty, reason: 'nothing is asked while the typing goes on');
    await r.tester.pump(LibrarySearchNotifier.liveSearchDelay);
    await r.settle(rounds: 12);
    // ignore: avoid_print
    print(
      'LIVE SEARCH "the general": searches ${requests.searches}, grid page requests ${requests.grid.length} '
      '(limits ${requests.limits}), other requests (suggestions, people and studio rows) '
      '${requests.suggestions.length}',
    );
    expect(requests.searches, ['the general'], reason: 'one search, for the whole query, after the pause');
    expect(
      requests.limits.fold<int>(0, (sum, limit) => sum + (limit ?? 1 << 30)),
      lessThanOrEqualTo(LibrarySearchNotifier.livePageSize),
      reason: 'a small first page across the libraries',
    );
  });

  // With results on screen, typing on builds no poster again until the new
  // results are in, and then only the posters that changed.
  renderScreen('live_search_rebuilds', sizes: const [ScreenSize.desktop], (r) async {
    await r.open('/search');
    await _typeQuickly(r, 'the');
    await r.tester.pump(LibrarySearchNotifier.liveSearchDelay);
    await r.settle(rounds: 12);
    expect(find.byType(PosterWidget), findsWidgets);
    final before = {for (final e in find.byType(PosterWidget).evaluate()) e.widget.key: e};

    final builds = <Type, int>{};
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, _) {
      final type = element.widget.runtimeType;
      if (type == PosterWidget || type == LibrarySearchScreen) builds[type] = (builds[type] ?? 0) + 1;
    };
    late final Map<Type, int> whileTyping;
    try {
      await _typeQuickly(r, ' n');
      whileTyping = Map.of(builds);
      await r.tester.pump(LibrarySearchNotifier.liveSearchDelay);
      await r.settle(rounds: 12);
    } finally {
      debugOnRebuildDirtyWidget = previous;
    }
    final after = {for (final e in find.byType(PosterWidget).evaluate()) e.widget.key: e};
    final stayed = [
      for (final key in after.keys)
        if (before.containsKey(key)) key,
    ];
    final kept = [
      for (final key in stayed)
        if (identical(before[key], after[key])) key,
    ];
    // ignore: avoid_print
    print(
      'LIVE SEARCH rebuilds "the" -> "the n": while typing $whileTyping, in all $builds, '
      'posters before ${before.length}, after ${after.length}, '
      'still shown $stayed, of which kept ${kept.length}',
    );
    expect(whileTyping[PosterWidget] ?? 0, 0, reason: 'no poster is built again per letter');
    expect(kept, stayed, reason: 'a poster still in the results keeps its card (and its loaded picture)');
  });

  // The same query again, or only a space more, asks nothing; an emptied
  // field goes back to the page without a search, as the clear button does.
  renderScreen('live_search_unchanged', sizes: const [ScreenSize.desktop], (r) async {
    await r.open('/search');
    final requests = _Requests();
    r.cat.responseDelay = (endpoint, args) => requests.record(endpoint, args);
    await _typeQuickly(r, 'the');
    await r.tester.pump(LibrarySearchNotifier.liveSearchDelay);
    await r.settle(rounds: 12);
    expect(requests.searches, ['the']);
    expect(find.text('The Night Ferry'), findsWidgets);

    await _typeQuickly(r, '  ');
    await r.tester.pump(LibrarySearchNotifier.liveSearchDelay);
    await r.settle(rounds: 8);
    expect(requests.searches, ['the'], reason: 'the same search once trimmed asks nothing');

    final matches = find.byType(PosterWidget).evaluate().length;
    await r.tester.enterText(find.byType(TextField).first, '');
    await r.tester.pump(LibrarySearchNotifier.liveSearchDelay);
    await r.settle(rounds: 8);
    expect(requests.searches, ['the'], reason: 'an emptied field asks no search');
    expect(
      find.byType(PosterWidget).evaluate().length,
      greaterThan(matches),
      reason: 'an emptied field shows the page without a search, as the clear button does',
    );
  });

  // A slow answer for "the" comes back after the answer for "the n": it is
  // dropped, and the results stay on screen while the next ones load.
  renderScreen('live_search_stale', sizes: const [ScreenSize.desktop], (r) async {
    await r.open('/search');
    final requests = _Requests();
    r.cat.responseDelay = (endpoint, args) =>
        requests.record(endpoint, args, delay: (term) => term == 'the' ? const Duration(seconds: 3) : null);
    await _typeQuickly(r, 'the');
    await r.tester.pump(LibrarySearchNotifier.liveSearchDelay);
    await r.tester.pump(const Duration(milliseconds: 50));
    expect(requests.searches, ['the'], reason: 'the first search is out');

    await _typeQuickly(r, ' n');
    await r.tester.pump(LibrarySearchNotifier.liveSearchDelay);
    await r.settle(rounds: 4);
    expect(requests.searches, ['the', 'the n']);
    expect(find.text('The Night Ferry'), findsWidgets);
    expect(find.text('The Lantern Keeper'), findsNothing);

    // The slow answer arrives now, and is not shown.
    await r.tester.pump(const Duration(seconds: 3));
    await r.settle(rounds: 8);
    expect(find.text('The Lantern Keeper'), findsNothing, reason: 'the overtaken answer is dropped');
    expect(find.text('The Night Ferry'), findsWidgets);

    // While the next search loads, the results on screen stay.
    r.cat.responseDelay = (endpoint, args) => requests.record(endpoint, args, delay: (_) => const Duration(seconds: 2));
    await _typeQuickly(r, 'i');
    await r.tester.pump(LibrarySearchNotifier.liveSearchDelay);
    await r.tester.pump(const Duration(milliseconds: 300));
    expect(find.text('The Night Ferry'), findsWidgets, reason: 'no empty grid while loading');
    await r.tester.pump(const Duration(seconds: 2));
    await r.settle(rounds: 8);
  });
}
