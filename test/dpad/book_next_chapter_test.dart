// The next chapter opens on its own first page, not on the page the first one
// was resumed at.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:chopper/chopper.dart' show Response;
import 'package:extended_image/extended_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/book_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/providers/book_viewer_provider.dart';
import 'package:chudder/providers/items/book_details_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/book_viewer/book_viewer_controls.dart';
import 'package:chudder/screens/book_viewer/book_viewer_screen.dart';
import 'package:chudder/util/themes_data.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

BookModel _chapter(int index) => BookModel(
  parentName: 'Series',
  name: 'Chapter $index',
  id: 'chapter$index',
  overview: const OverviewModel(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: const UserData(),
  canDownload: null,
  canDelete: null,
);

/// Books of forty pages, each a moment on its way.
class _Books extends BookViewerNotifier {
  _Books(super.ref) {
    // As it is by the time the reader opens.
    state = state.copyWith(loading: true, book: () => _chapter(0));
  }

  final reported = <int>[];

  @override
  Future<List<String>?> fetchBook(BookModel? book) async {
    state = state.copyWith(loading: true, book: () => book, pages: const [], currentPage: 0);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final pages = [for (var i = 0; i < 40; i++) '${book?.id}/$i.png'];
    state = state.copyWith(pages: pages, loading: false);
    return pages;
  }

  @override
  Future<Response?> updatePlayback(int page) async {
    if (page != state.currentPage) reported.add(page);
    state = state.copyWith(currentPage: page);
    return null;
  }

  @override
  Future<Response?> stopPlayback() async => null;
}

class _Series extends BookDetailsProviderNotifier {
  _Series(super.ref) {
    state = state.copyWith(chapters: [for (var i = 0; i < 4; i++) _chapter(i)]);
  }
}

void main() {
  testWidgets('the next chapter starts at its beginning', (tester) async {
    for (final channel in ['github.com/aaassseee/screen_brightness', 'dev.fluttercommunity.plus/wakelock']) {
      final method = MethodChannel(channel);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(method, (_) async => null);
    }
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    late _Books books;
    await pumpDpad(
      tester,
      overrides: [
        ...playerFakes,
        sharedPreferencesProvider.overrideWithValue(preferences),
        bookViewerProvider.overrideWith((ref) => books = _Books(ref)),
        bookDetailsProvider.overrideWith((ref, id) => _Series(ref)),
      ],
      child: Consumer(
        builder: (context, ref, _) {
          ref.read(bookViewerProvider);
          return ThemesData(
            light: ThemeData.light(),
            dark: ThemeData.dark(),
            child: BookViewerScreen(initialPage: 30, provider: bookDetailsProvider('series')),
          );
        },
      ),
    );
    unawaited(books.fetchBook(_chapter(0)));
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    double? page() => tester
        .widget<ExtendedImageGesturePageView>(find.byType(ExtendedImageGesturePageView))
        .controller
        .page;
    expect(page(), 30);
    expect(books.reported, [30]);

    for (final next in [1, 2]) {
      unawaited(tester.widget<BookViewerControls>(find.byType(BookViewerControls)).loadBook(_chapter(next)));
      await settle();
      expect(tester.takeException(), isNull);
      expect(page(), 0);
      expect(books.state.currentPage, 0);
    }
    expect(books.reported, [30]);
  });
}
