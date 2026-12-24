// Small waits on the details pages: marking a whole series of books, and the
// information dialog.

import 'package:chopper/chopper.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/book_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/providers/items/information_provider.dart';
import 'package:chudder/screens/details_screens/book_detail_screen.dart';

import 'providers/details_other/fake_jelly_service.dart';

BookModel _book(int index, UserData userData) => BookModel(
  parentName: null,
  name: 'Chapter $index',
  id: '$index',
  overview: const OverviewModel(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: userData,
  canDownload: null,
  canDelete: null,
);

class _Service extends FakeJellyService {
  @override
  Future<Response<BaseItemDto>> usersUserIdItemsItemIdGetBaseItem({String? itemId}) async =>
      Response(http.Response('', 200), null);
}

void main() {
  test('a series is marked read four books at a time, without the ones read already', () async {
    var out = 0;
    var mostOut = 0;
    final asked = <String>[];
    await markBooksRead(
      [
        for (var i = 0; i < 20; i++) _book(i, const UserData()),
        _book(20, const UserData(played: true)),
        // Read once and opened again: its place is let go.
        _book(21, const UserData(played: true, playbackPositionTicks: 40000)),
      ],
      read: true,
      mark: (read, id) async {
        expect(read, isTrue);
        asked.add(id);
        if (++out > mostOut) mostOut = out;
        await Future<void>.delayed(Duration.zero);
        out--;
        return null;
      },
    );
    expect(asked, [for (var i = 0; i < 20; i++) '$i', '21']);
    expect(mostOut, 4);
  });

  test('the information of an item shows as soon as it is there', () {
    fakeAsync((clock) {
      final container = fakeContainer(_Service());
      final item = fakeItem('film', BaseItemKind.movie);
      container.listen(informationProvider('film'), (_, _) {});
      container.read(informationProvider('film').notifier).getItemInformation(item).ignore();
      expect(container.read(informationProvider('film')).loading, isTrue);
      clock.flushMicrotasks();
      expect(container.read(informationProvider('film')).loading, isFalse);
      container.dispose();
      clock.flushMicrotasks();
    });
  });
}
