// A shuffled playlist or library plays every song once until it has played
// them all, and one in order skips none: whatever its size, the size of the
// pages, how many libraries there are and which requests fail.

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_search/library_search_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/models/playback/playback_queue_source.dart';

import 'helpers/shuffling_server.dart';

BaseItemDto _song(String id) => BaseItemDto(id: id, name: id, type: BaseItemKind.audio);
BaseItemDto _film(String id) => BaseItemDto(id: id, name: id, type: BaseItemKind.movie);

/// Reads [source] to its end the way the player does: a few songs to start
/// with, then more by the length of its queue, a failed page asked for again.
Future<List<String>> _play(PlaybackQueueSource source, ShufflingServer server, {required int first}) async {
  final queue = <String>[];
  for (var requests = 0; requests < 10000; requests++) {
    try {
      final items = await source.fetchQueue(
        server.container.read,
        limit: queue.isEmpty ? first : source.limit,
        startIndex: queue.length,
      );
      if (items.isEmpty) return queue;
      queue.addAll(items.map((item) => item.id));
    } on Exception {
      continue;
    }
  }
  fail('never came to an end');
}

LibraryMusicQueueSource _library(
  Iterable<String> ids, {
  required int limit,
  bool shuffle = true,
  LibraryFilterModel filters = const LibraryFilterModel(),
}) => LibraryMusicQueueSource(
  libraryState: LibrarySearchModel(filters: filters),
  parentId: ids.toList(),
  recursive: true,
  shuffle: shuffle,
  limit: limit,
);

void main() {
  test('a shuffled playlist of 1000 songs plays all of them', () async {
    final server = ShufflingServer(Random(1), {
      'list': [for (var i = 0; i < 1000; i++) _song('$i')],
    });
    final played = await _play(
      PlaylistAudioQueueSource(playlistId: 'list', limit: 100, shuffle: true),
      server,
      first: 5,
    );
    expect(played.length, 1000);
    expect(played.toSet().length, 1000);
    expect(played, isNot([for (var i = 0; i < 1000; i++) '$i']));
  });

  test('any shuffled libraries, any page size, any failures: every song exactly once', () async {
    for (var seed = 0; seed < 200; seed++) {
      final random = Random(seed);
      final libraries = {
        for (var library = 0; library < 1 + random.nextInt(4); library++)
          'library-$library': [for (final i in Iterable<int>.generate(random.nextInt(400))) _song('$library/$i')],
      };
      // A song can be in two of the folders picked.
      if (libraries.length > 1) libraries.values.last.addAll(libraries.values.first.take(random.nextInt(20)));
      final server = ShufflingServer(random, libraries)..failing = random.nextDouble() * 0.6;
      final played = await _play(
        _library(libraries.keys, limit: 1 + random.nextInt(150)),
        server,
        first: 1 + random.nextInt(8),
      );
      final all = {for (final songs in libraries.values) ...songs.map((song) => song.id)};
      expect(played.toSet(), all, reason: 'seed $seed');
      expect(played.length, all.length, reason: 'seed $seed played a song twice');
      server.container.dispose();
    }
  });

  test('a shuffle starts with one small request, and a large library is not listed for it', () async {
    final server = ShufflingServer(Random(2), {
      'songs': [for (var i = 0; i < 20000; i++) _song('$i')],
    });
    final source = _library(['songs'], limit: 100);
    final queue = [...await source.fetchQueue(server.container.read, limit: 5, startIndex: 0)];
    expect(server.asked.single[#limit], 5);
    for (var i = 0; i < 10; i++) {
      queue.addAll(await source.fetchQueue(server.container.read, startIndex: queue.length));
    }
    expect(queue.length, greaterThan(900));
    expect(server.askedForIds, isEmpty);
  });

  test('a library in Random order plays every song once too', () async {
    final server = ShufflingServer(Random(3), {
      'songs': [for (var i = 0; i < 500; i++) _song('$i')],
    });
    final played = await _play(
      _library(
        ['songs'],
        limit: 100,
        shuffle: false,
        filters: const LibraryFilterModel(sortingOption: SortingOptions.random),
      ),
      server,
      first: 5,
    );
    expect(played.length, 500);
    expect(played.toSet().length, 500);
  });

  test('several libraries in order: each one whole, in its order', () async {
    for (var seed = 0; seed < 60; seed++) {
      final random = Random(seed);
      final libraries = {
        for (var library = 0; library < 1 + random.nextInt(4); library++)
          'library-$library': [for (final i in Iterable<int>.generate(random.nextInt(300))) _song('$library/$i')],
      };
      final server = ShufflingServer(random, libraries)..failing = random.nextDouble() * 0.5;
      final played = await _play(
        _library(libraries.keys, limit: 1 + random.nextInt(120), shuffle: false),
        server,
        first: 5,
      );
      for (final (index, songs) in libraries.values.indexed) {
        expect(
          played.where((id) => id.startsWith('$index/')),
          songs.map((song) => song.id),
          reason: 'seed $seed, library $index',
        );
      }
      server.container.dispose();
    }
  });

  test('a queue that was edited goes on without skipping a song', () async {
    final server = ShufflingServer(Random(4), {
      for (final library in ['a', 'b']) library: [for (var i = 0; i < 300; i++) _song('$library$i')],
    });
    final source = _library(['a', 'b'], limit: 50, shuffle: false);
    final played = {for (final item in await source.fetchQueue(server.container.read, limit: 5)) item.id};
    // Three songs were added by hand, so the player counts further.
    for (var length = played.length + 3; ; ) {
      final more = await source.fetchQueue(server.container.read, startIndex: length);
      if (more.isEmpty) break;
      length += more.length;
      played.addAll(more.map((item) => item.id));
    }
    expect(played.length, 600);
  });

  test('a playlist in order plays its songs past a stretch of films', () async {
    final server = ShufflingServer(Random(5), {
      'list': [
        for (var i = 0; i < 40; i++) i.isEven ? _song('$i') : _film('$i'),
        for (var i = 40; i < 140; i++) _film('$i'),
        for (var i = 140; i < 160; i++) _song('$i'),
      ],
    });
    final played = await _play(
      PlaylistAudioQueueSource(playlistId: 'list', limit: 25, shuffle: false),
      server,
      first: 5,
    );
    expect(played, [
      for (var i = 0; i < 40; i += 2) '$i',
      for (var i = 140; i < 160; i++) '$i',
    ]);
  });
}
