// Scrolling a library kept on the device: its further pages are there at once,
// however long the server takes, and the server's own come in behind them -
// each title once, none passed over, and nothing moving where the reader is.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/library_search/library_search_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/providers/library_cache/library_cache.dart';
import 'package:chudder/providers/library_cache/library_cache_database.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library_search/library_search_screen.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/theme/button_look.dart';

import 'harness/screen_app.dart';

const _pageSize = 30;
const _count = 150;

String _name(int index) => 'zz ${index.toString().padLeft(4, '0')}';

BaseItemDto _film(ScreenRender r, String name) => r.cat
    .get('movie-1')
    .copyWith(id: name.replaceAll(' ', '-'), name: name, sortName: name, originalTitle: name);

/// A request for a page of the grid.
bool _isPage((String, Map<Symbol, dynamic>) request) =>
    request.$2[#limit] == _pageSize && request.$2[#parentId] == 'lib-movies';

LibrarySearchNotifier _page(ScreenRender r) =>
    r.container.read(librarySearchProvider(const Key('lib-movies')).notifier);

LibrarySearchModel _state(ScreenRender r) => r.container.read(librarySearchProvider(const Key('lib-movies')));

List<String> _ids(ScreenRender r) => [for (final poster in _state(r).posters) poster.id];

/// The films the server has, in its order.
List<String> _onServer(ScreenRender r) {
  final films = r.cat.all.where((item) => item.type == BaseItemKind.movie).toList()
    ..sort((a, b) => (a.sortName ?? a.name!).compareTo(b.sortName ?? b.name!));
  return [for (final film in films) film.id!];
}

/// The cards on screen, and where.
Map<String, Offset> _inView(WidgetTester tester) => {
  for (final element
      in find.descendant(of: find.byType(LibrarySearchScreen), matching: find.byType(PosterWidget)).evaluate())
    if (element.renderObject case final RenderBox box when box.hasSize)
      if (box.localToGlobal(Offset.zero) case final at when at.dy > 0 && at.dy < tester.view.physicalSize.height)
        (element.widget as PosterWidget).poster.id: at,
};

ScrollPosition _scroll(WidgetTester tester) => tester
    .state<ScrollableState>(
      find.descendant(of: find.byType(LibrarySearchScreen), matching: find.byType(Scrollable)).first,
    )
    .position;

void main() {
  /// The films' grid open on what the device kept, every page of the server's
  /// taking [delay] from then on.
  Future<void> withGrid(
    WidgetTester tester,
    Future<void> Function(ScreenRender r) body, {
    ScreenSize size = ScreenSize.desktop,
    Duration delay = const Duration(seconds: 2),
    void Function(ScreenRender r)? sinceKept,
  }) async {
    final folder = (await tester.runAsync(() => Directory.systemTemp.createTemp('library_paging_')))!;
    addTearDown(() {
      try {
        folder.deleteSync(recursive: true);
      } on FileSystemException {
        // The system's temp folder is swept.
      }
    });
    final file = File('${folder.path}/library_cache.sqlite');
    for (final keeping in [true, false]) {
      final r = ScreenRender(tester, look: ButtonLook.values.first, size: size);
      for (var i = 0; i < _count; i++) {
        final film = _film(r, _name(i));
        r.cat.byId[film.id!] = film;
      }
      if (!keeping) sinceKept?.call(r);
      final db = LibraryCacheDatabase(NativeDatabase(file));
      await r.open(
        '/dashboard',
        overrides: [libraryCacheDatabaseProvider.overrideWithValue(db)],
        settings: (settings) => settings.copyWith(libraryPageSize: _pageSize),
      );
      try {
        if (!keeping) r.cat.responseDelay = (name, args) => _isPage((name, args)) ? delay : null;
        r.router.push(LibrarySearchRoute(parentId: const ['lib-movies'])).ignore();
        final cache = r.container.read(libraryCacheProvider);
        for (var i = 0; i < 200 && !(cache.peekList('lib-movies')?.complete ?? false); i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(cache.peekList('lib-movies')?.complete, isTrue, reason: 'the films kept whole');
        await r.settle(rounds: keeping ? 20 : 2);
        if (!keeping) await body(r);
      } finally {
        await r.close();
        await tester.runAsync(db.close);
      }
      expect(r.problems, isEmpty);
    }
  }

  /// Down to the end of what is there, again and again.
  Future<void> fling(WidgetTester tester, {int times = 40}) async {
    for (var i = 0; i < times; i++) {
      final position = _scroll(tester);
      position.jumpTo(position.maxScrollExtent);
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets('a fling reaches the end before the server has sent a page, and it then changes nothing', (tester) async {
    await withGrid(tester, (r) async {
      expect(_state(r).posters, hasLength(_pageSize));
      expect(r.cat.requests.where(_isPage), hasLength(1), reason: 'the first, on its way');
      await fling(tester);
      expect(_ids(r), _onServer(r), reason: 'the whole library, in order');
      expect(r.cat.requests.where(_isPage), hasLength(1), reason: 'and still only that one asked');
      expect(_state(r).totalItemCount, _onServer(r).length);

      final offset = _scroll(tester).pixels;
      final view = _inView(tester);
      expect(view, isNotEmpty);
      await r.settle(rounds: 260);
      final pages = (_onServer(r).length / _pageSize).ceil();
      expect(r.cat.requests.where(_isPage), hasLength(pages), reason: 'each page once');
      expect(_state(r).allDoneFetching, isTrue);
      expect(_ids(r), _onServer(r));
      expect(_scroll(tester).pixels, offset);
      expect(_inView(tester), view);
      // Overviews are not kept on the device: these are the server's now.
      expect(_state(r).posters.where((poster) => poster.overview.summary.isEmpty), isEmpty);
    });
  });

  testWidgets('titles come and gone since are taken in, nothing moving under the reader', (tester) async {
    await withGrid(
      tester,
      sinceKept: (r) {
        // The device has not heard of these: saved long ago as far as its
        // question of what changed goes, and nothing pushed.
        for (final gone in [40, 41, 110]) {
          r.cat.byId.remove(_film(r, _name(gone)).id);
        }
        for (final name in ['${_name(35)} b', '${_name(130)} b']) {
          final film = _film(r, name);
          r.cat.byId[film.id!] = film;
        }
      },
      (r) async {
        await fling(tester, times: 2);
        final seen = _inView(tester);
        expect(seen, isNotEmpty);
        final offset = _scroll(tester).pixels;
        await r.settle(rounds: 120);
        expect(_scroll(tester).pixels, offset);
        expect(_inView(tester), seen, reason: 'every card where it was');

        for (var i = 0; i < 8; i++) {
          await fling(tester, times: 3);
          await r.settle(rounds: 40);
        }
        final ids = _ids(r);
        expect(ids.toSet(), hasLength(ids.length), reason: 'none twice');
        expect(ids, containsAll(_onServer(r)), reason: 'none passed over');
        expect(_state(r).allDoneFetching, isTrue);
        expect(ids, isNot(contains(_film(r, _name(110)).id)), reason: 'gone before anybody saw it');
      },
    );
  });

  testWidgets('a title removed while scrolling goes, and none is passed over for it', (tester) async {
    await withGrid(tester, (r) async {
      await fling(tester, times: 2);
      await r.settle(rounds: 25);
      expect(_state(r).lastIndices['lib-movies'], greaterThanOrEqualTo(_pageSize));
      final gone = _film(r, _name(3)).id!;
      r.cat.byId.remove(gone);
      _page(r).removeFromPosters([gone]);
      _page(r).removeFromPosters([gone]);
      for (var i = 0; i < 8; i++) {
        await fling(tester, times: 3);
        await r.settle(rounds: 40);
      }
      expect(_ids(r), _onServer(r));
      expect(_state(r).totalItemCount, _onServer(r).length);
      expect(_state(r).allDoneFetching, isTrue);
    });
  });

  testWidgets('a mark and a selection made before the server confirms stand', (tester) async {
    await withGrid(tester, (r) async {
      await fling(tester, times: 3);
      final film = _state(r).posters[45];
      _page(r).toggleSelection(film);
      r.container.read(userDataUpdatesProvider.notifier).note(film.id, const UserData(isFavourite: true));
      await r.settle(rounds: 120);
      expect(_state(r).posters.firstWhere((poster) => poster.id == film.id).userData.isFavourite, isTrue);
      expect(_state(r).selectedPosters.map((poster) => poster.id), [film.id]);
      _page(r).toggleSelection(_state(r).posters.firstWhere((poster) => poster.id == film.id));
      expect(_state(r).selectedPosters, isEmpty);
    });
  });

  testWidgets('a letter after a long scroll shows only its own, and a Random order asks the server', (tester) async {
    await withGrid(tester, (r) async {
      await fling(tester, times: 6);
      _page(r).setNameStartsWith('N');
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      await r.settle(rounds: 60);
      final names = _state(r).posters.map((poster) => poster.name).toList();
      expect(names, isNotEmpty);
      expect(names.every((name) => name.startsWith('N')), isTrue);

      _page(r).setNameStartsWith(null);
      _page(r).setSortBy(SortingOptions.random);
      await r.settle(rounds: 60);
      final shown = _ids(r).length;
      expect(shown, lessThan(_count));
      _page(r).loadMore().ignore();
      expect(_ids(r), hasLength(shown), reason: 'only the server deals the next');
      await r.settle(rounds: 30);
      expect(_ids(r).length, greaterThan(shown));
      expect(_ids(r).toSet(), hasLength(_ids(r).length));
    });
  });

  testWidgets('a server that fails leaves the device\'s pages up, and is asked again', (tester) async {
    await withGrid(tester, (r) async {
      await r.settle(rounds: 25);
      r.cat.fails = (name, args) => _isPage((name, args));
      await fling(tester);
      await r.settle(rounds: 30);
      expect(_ids(r), _onServer(r));
      expect(_state(r).loading, isFalse);
      r.cat.fails = null;
      final position = _scroll(tester);
      position.jumpTo(position.pixels - 10);
      await r.settle(rounds: 260);
      expect(_state(r).allDoneFetching, isTrue);
      expect(_ids(r), _onServer(r));
    });
  });

  testWidgets('a held remote key goes on through the pages, its selection on its poster', (tester) async {
    await withGrid(tester, size: ScreenSize.tv, delay: const Duration(seconds: 5), (r) async {
      String? focused() =>
          FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<PosterWidget>()?.poster.id;
      expect(focused(), isNotNull, reason: 'the grid has the selection');
      var last = -1;
      for (var i = 0; i < 14; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));
        final at = _ids(r).indexOf(focused() ?? '');
        expect(at, greaterThanOrEqualTo(last), reason: 'never back, never out of the grid');
        last = at;
      }
      expect(last, greaterThan(_pageSize), reason: 'past the first page, the server still silent on the next');
      final on = focused();
      await r.settle(rounds: 200);
      expect(focused(), on);
    });
  });
}
