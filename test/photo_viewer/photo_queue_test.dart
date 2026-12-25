// Swiping through a photo library: every photo comes by once, shuffled or in
// order, and the first page is not preceded by a request for their number.

import 'dart:math';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/photo_queue_source.dart';
import 'package:chudder/models/items/photos_model.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_search/library_search_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/photo_viewer/photo_viewer_screen.dart';
import 'package:chudder/util/themes_data.dart';

import '../dpad/dpad_fakes.dart';
import '../dpad/dpad_walk.dart';
import '../helpers/shuffling_server.dart';

PhotoQueueSource _source(
  Iterable<String> ids, {
  required bool shuffle,
  int limit = 100,
  LibraryFilterModel filters = const LibraryFilterModel(),
}) => PhotoQueueSource(
  libraryState: LibrarySearchModel(filters: filters),
  parentIds: ids.toList(),
  recursive: true,
  shuffle: shuffle,
  limit: limit,
);

Map<String, List<BaseItemDto>> _libraries(Random random) => {
  for (var library = 0; library < 1 + random.nextInt(3); library++)
    'library-$library': [
      for (final i in Iterable<int>.generate(random.nextInt(400)))
        BaseItemDto(id: '$library/$i', name: '$i', type: BaseItemKind.photo),
    ],
};

/// Swipes to the end the way the viewer does: from the photos it was opened
/// with, dropping those it has.
Future<({List<String> photos, int total})> _swipe(
  PhotoQueueSource source,
  ShufflingServer server, {
  List<String> opened = const [],
}) async {
  final photos = [...opened];
  var next = photos.length;
  for (var requests = 0; requests < 10000; requests++) {
    try {
      final page = await source.fetchPhotos(server.container.read, startIndex: next);
      next += page.items.length;
      photos.addAll(page.items.map((photo) => photo.id).where((id) => !photos.contains(id)));
      if (page.last) return (photos: photos, total: page.totalCount);
    } on Exception {
      continue;
    }
  }
  fail('never came to an end');
}

/// Has nothing new at first, then nothing more.
class _Repeats extends PhotoQueueSource {
  _Repeats()
    : super(libraryState: const LibrarySearchModel(), parentIds: const [], recursive: true, shuffle: true, limit: 10);

  int asked = 0;

  @override
  Future<({List<PhotoModel> items, int totalCount, bool last})> fetchPhotos(
    T Function<T>(ProviderListenable<T> provider) read, {
    int startIndex = 0,
  }) async => (items: <PhotoModel>[], totalCount: 0, last: ++asked == 3);
}

void main() {
  test('shuffled, every photo of every library comes by once', () async {
    for (var seed = 0; seed < 100; seed++) {
      final random = Random(seed);
      final libraries = _libraries(random);
      final server = ShufflingServer(random, libraries)..failing = random.nextDouble() * 0.5;
      final seen = await _swipe(_source(libraries.keys, shuffle: true, limit: 1 + random.nextInt(120)), server);
      final all = [for (final photos in libraries.values) ...photos.map((photo) => photo.id)];
      expect(seen.photos, unorderedEquals(all), reason: 'seed $seed');
      expect(seen.total, all.length, reason: 'seed $seed');
      server.container.dispose();
    }
  });

  test('in order, the photos of each library come by in its order', () async {
    for (var seed = 0; seed < 40; seed++) {
      final random = Random(seed);
      final libraries = _libraries(random);
      final server = ShufflingServer(random, libraries);
      final seen = await _swipe(_source(libraries.keys, shuffle: false, limit: 1 + random.nextInt(120)), server);
      for (final (index, photos) in libraries.values.indexed) {
        expect(seen.photos.where((id) => id.startsWith('$index/')), photos.map((photo) => photo.id));
      }
      server.container.dispose();
    }
  });

  test('a photo opened from a library in Random order goes on through all the others', () async {
    final server = ShufflingServer(Random(1), {
      'photos': [for (var i = 0; i < 300; i++) BaseItemDto(id: '$i', name: '$i', type: BaseItemKind.photo)],
    });
    final seen = await _swipe(
      _source(['photos'], shuffle: false, filters: const LibraryFilterModel(sortingOption: SortingOptions.random)),
      server,
      opened: [for (var i = 0; i < 100; i++) '${i * 3}'],
    );
    expect(seen.photos.toSet().length, 300);
  });

  for (final shuffle in [true, false]) {
    test('the first page of one library is one request (shuffled: $shuffle)', () async {
      final server = ShufflingServer(Random(1), {
        'photos': [for (var i = 0; i < 300; i++) BaseItemDto(id: '$i', name: '$i', type: BaseItemKind.photo)],
      });
      final page = await _source(const ["photos"], shuffle: shuffle).fetchPhotos(server.container.read);
      expect(page.items.length, 100);
      expect(page.totalCount, 300);
      expect(server.asked, hasLength(1));
      expect(server.askedForIds, isEmpty);
    });
  }

  testWidgets('a page with nothing new is followed by the next, with no swipe to ask for it', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final source = _Repeats();
    await pumpDpad(
      tester,
      overrides: [...playerFakes, sharedPreferencesProvider.overrideWithValue(preferences)],
      child: ThemesData(
        light: ThemeData.light(),
        dark: ThemeData.dark(),
        child: PhotoViewerScreen(items: [], photoQueueSource: source),
      ),
    );
    await tester.pump();
    expect(source.asked, 3);
  });
}
