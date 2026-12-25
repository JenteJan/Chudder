// The page of a long series of books: the chapters are built as they come
// into view, and a remote walks down them all the same.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:chopper/chopper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/book_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/items/book_details_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/details_screens/book_detail_screen.dart';
import 'package:chudder/screens/shared/media/poster_list_item.dart';

import '../providers/details_other/fake_jelly_service.dart';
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
      userData: UserData(played: index < 3),
      canDownload: null,
      canDelete: null,
    );

class _Chapters extends BookDetailsProviderNotifier {
  _Chapters(super.ref);

  @override
  Future<Response?> fetchDetails(BookModel book) async {
    state = state.copyWith(chapters: [for (var i = 0; i < 300; i++) _chapter(i)]);
    return null;
  }
}

class _Api extends JellyApi {
  @override
  JellyService build() => FakeJellyService();
}

void main() {
  testWidgets('three hundred chapters are built as they come into view', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final overrides = [
      ...playerFakes,
      sharedPreferencesProvider.overrideWithValue(preferences),
      jellyApiProvider.overrideWith(_Api.new),
      bookDetailsProvider.overrideWith((ref, id) => _Chapters(ref)),
    ];
    await pumpDpad(
      tester,
      overrides: overrides,
      child: BookDetailScreen(item: _chapter(0)),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Chapter 4'), findsOneWidget);
    expect(find.byType(PosterListItem, skipOffstage: false).evaluate().length, lessThan(60));

    String? chapter() {
      final item = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<PosterListItem>();
      return item?.poster.id;
    }

    final passed = <String>[];
    for (var i = 0; i < 60 && passed.length < 40; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 400));
      if (chapter() case final id?) passed.add(id);
    }
    expect(passed, [for (var i = 0; i < 40; i++) 'chapter$i']);
    expect(find.byType(PosterListItem, skipOffstage: false).evaluate().length, lessThan(60));
    // The page goes before what it writes the window's title to.
    await pumpDpad(tester, overrides: overrides, child: const SizedBox());
  });
}
