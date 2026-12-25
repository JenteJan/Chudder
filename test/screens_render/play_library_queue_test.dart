// Play and shuffle on a library start as soon as their first title is known;
// the rest of the queue comes in behind it, whole and in the order it always
// had, whatever was pressed meanwhile.

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/playlist_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/video_stream_model.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library_search/library_search_screen.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_video_window.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

import 'harness/screen_app.dart';

const _count = 90;

/// Builds a model at once, and notes the queue it was given.
class _Models extends PlaybackModelHelper {
  _Models({required super.ref});

  final queues = <List<String>>[];

  @override
  Future<PlaybackModel?> createPlaybackModel(
    BuildContext? context,
    ItemBaseModel? item, {
    PlaybackModel? oldModel,
    List<ItemBaseModel>? libraryQueue,
    PlaybackQueueSource? queueSource,
    bool showPlaybackOptions = false,
    PlaybackType? forcedPlaybackType,
    Duration? startPosition,
    bool itemIsFresh = false,
    bool preferDownloaded = false,
    bool startAheadOfFullItem = false,
  }) async {
    if (item == null) return null;
    queues.add([for (final item in libraryQueue ?? const <ItemBaseModel>[]) item.id]);
    return DirectPlaybackModel(
      item: item,
      media: Media(url: item.id),
      mediaStreams: MediaStreamsModel(versionStreams: const []),
      queue: libraryQueue ?? const [],
    );
  }
}

class _Player extends VideoPlayerNotifier {
  _Player(super.ref) {
    state = _Wrapper(ref: ref);
  }

  @override
  Future<void> init() async {}

  @override
  Future<bool> loadPlaybackItem(
    PlaybackModel model,
    Duration startPosition, {
    bool waitForSyncPlayCommand = true,
    bool openFullScreen = false,
    void Function()? onOpened,
    bool goesOn = false,
    bool previousFinished = false,
    bool recovering = false,
  }) async {
    ref
        .read(mediaPlaybackProvider.notifier)
        .update((state) => state.copyWith(state: VideoPlayerState.fullScreen, playing: true));
    ref.read(playBackModel.notifier).state = model;
    return true;
  }
}

class _Wrapper extends MediaControlsWrapper {
  _Wrapper({required super.ref});

  @override
  Widget? videoWidget(Key key, BoxFit fit, {FilterQuality filterQuality = FilterQuality.low}) =>
      ColoredBox(key: key, color: Colors.blueGrey);

  @override
  Future<void> pause() async {}

  @override
  Future<void> play() async {}
}

/// A group, or none: notes the queues it is handed.
class _Group extends SyncPlay {
  final queues = <List<String>>[];

  @override
  void prepareStart(ItemBaseModel item, Duration startPosition, {List<ItemBaseModel>? queue}) {}

  @override
  Future<bool> setNewQueue({
    required List<String> itemIds,
    int playingItemPosition = 0,
    int startPositionTicks = 0,
  }) async {
    queues.add(itemIds);
    return true;
  }
}

class _Scene {
  _Scene(this.r, this.library, this.models, this.group);

  final ScreenRender r;
  final String library;
  final _Models models;
  final _Group group;

  Future<void> play({bool shuffle = false}) async {
    final page = r.tester.element(find.byType(LibrarySearchScreen).first);
    unawaited(
      r.container
          .read(librarySearchProvider(Key(library)).notifier)
          .playLibraryItems(page, page as WidgetRef, shuffle: shuffle),
    );
    await r.settle(rounds: 8);
  }

  /// Plays a playlist of [ids].
  Future<void> playPlaylist(List<String> ids) async {
    r.cat.playlists['list'] = ids;
    final page = r.tester.element(find.byType(LibrarySearchScreen).first);
    final list = PlaylistModel.fromBaseDto(
      const BaseItemDto(id: 'list', name: 'List', type: BaseItemKind.playlist),
      null,
    );
    unawaited(list.play(page, page as WidgetRef));
    await r.settle(rounds: 8);
  }

  List<(int?, int?)> get playlistPages => [
    for (final (name, args) in r.cat.requests)
      if (name == 'playlistsPlaylistIdItemsGet') (args[#startIndex] as int?, args[#limit] as int?),
  ];

  PlaybackModel? get playing => r.container.read(playBackModel);
  List<String> get queue => [for (final item in playing!.queue) item.id];

  /// The titles of the library, in the server's order.
  List<String> get titles {
    final kind = library == 'lib-movies' ? BaseItemKind.movie : BaseItemKind.series;
    final all = r.cat.all.where((item) => item.type == kind).toList()
      ..sort((a, b) => (a.sortName ?? a.name!).compareTo(b.sortName ?? b.name!));
    return [for (final item in all) item.id!];
  }

  List<String> get episodes => [
    for (final show in titles)
      for (final episode in (r.cat.all.where((item) => item.seriesId == show && item.type == BaseItemKind.episode))
          .sorted())
        episode.id!,
  ];

  int get asksForEpisodes => r.cat.requests.where((request) => request.$1 == 'showsSeriesIdEpisodesGet').length;
}

extension on Iterable<BaseItemDto> {
  List<BaseItemDto> sorted() =>
      toList()..sort(
        (a, b) =>
            (a.parentIndexNumber! * 100 + a.indexNumber!).compareTo(b.parentIndexNumber! * 100 + b.indexNumber!),
      );
}

void main() {
  /// The library open, with all of it, and every show's episodes after the
  /// first, seconds away.
  Future<void> withLibrary(
    WidgetTester tester,
    String library,
    Future<void> Function(_Scene s) body, {
    bool inGroup = false,
  }) async {
    final r = ScreenRender(tester, look: ButtonLook.values.first, size: ScreenSize.desktop);
    for (var i = 0; i < _count; i++) {
      final name = 'zz ${'$i'.padLeft(3, '0')}';
      r.cat.byId['zz-$i'] = r.cat.get('movie-1').copyWith(id: 'zz-$i', name: name, sortName: name);
    }
    late _Models models;
    final group = _Group();
    await r.open(
      '/dashboard',
      overrides: [
        playbackModelHelper.overrideWith((ref) => models = _Models(ref: ref)),
        floatingVideoWindowOverrideProvider.overrideWith((ref) => true),
        syncPlayProvider.overrideWith(() => group),
        if (inGroup) isSyncPlayActiveProvider.overrideWith((ref) => true),
      ],
      player: _Player.new,
      settings: (settings) => settings.copyWith(libraryPageSize: 30),
    );
    try {
      r.container.read(playbackModelHelper);
      r.router.push(LibrarySearchRoute(parentId: [library])).ignore();
      await r.settle(rounds: 20);
      r.cat.requests.clear();
      final scene = _Scene(r, library, models, group);
      r.cat.responseDelay = (name, args) =>
          (args[#startIndex] as int? ?? 0) > 0 && name == 'playlistsPlaylistIdItemsGet' ||
              args[#limit] == null && args[#parentId] == library ||
              name == 'showsSeriesIdEpisodesGet' && scene.asksForEpisodes > 0
          ? const Duration(seconds: 3)
          : null;
      await body(scene);
      await r.settle(rounds: 4);
    } finally {
      await r.close();
    }
  }

  testWidgets('films in order: the first plays while the library is on its way, and the queue is then whole', (
    tester,
  ) async {
    await withLibrary(tester, 'lib-movies', (s) async {
      await s.play();
      expect(s.playing?.item.id, s.titles.first, reason: 'waited for the whole library');
      expect(s.queue, s.titles.take(20));
      await s.r.settle(rounds: 40);
      expect(s.queue, s.titles);
      expect(s.playing?.item.id, s.titles.first);
    });
  });

  testWidgets('films shuffled: every one once, going on from what it started with', (tester) async {
    await withLibrary(tester, 'lib-movies', (s) async {
      await s.play(shuffle: true);
      final started = s.queue;
      expect(s.playing?.item.id, started.first);
      expect(started, hasLength(20));
      await s.r.settle(rounds: 40);
      expect(s.queue.take(20), started);
      expect(s.queue, unorderedEquals(s.titles));
      expect(s.queue, isNot(s.titles));
    });
  });

  testWidgets('shows in order: one request for episodes before the first plays', (tester) async {
    await withLibrary(tester, 'lib-shows', (s) async {
      await s.play();
      expect(s.playing?.item.id, s.episodes.first);
      expect(s.models.queues.single, everyElement(isIn(s.episodes)));
      await s.r.settle(rounds: 60);
      expect(s.queue, s.episodes);
      expect(s.asksForEpisodes, s.titles.length, reason: 'no show asked for twice');
    });
  });

  testWidgets('shows shuffled: every episode once', (tester) async {
    await withLibrary(tester, 'lib-shows', (s) async {
      await s.play(shuffle: true);
      final first = s.playing?.item.id;
      expect(first, isIn(s.episodes));
      expect(s.queue, [first]);
      await s.r.settle(rounds: 60);
      expect(s.queue.first, first);
      expect(s.queue, unorderedEquals(s.episodes));
    });
  });

  testWidgets('something else played meanwhile keeps the queue it has', (tester) async {
    await withLibrary(tester, 'lib-movies', (s) async {
      await s.play();
      final helper = s.r.container.read(playbackModelHelper);
      final other = s.playing!.queue[3];
      final model = await helper.createPlaybackModel(null, other, libraryQueue: [other]);
      s.r.container.read(playBackModel.notifier).state = model;
      await s.r.settle(rounds: 40);
      expect(s.queue, [other.id]);
    });
  });

  testWidgets('the next pressed, one added and one taken out meanwhile all stand', (tester) async {
    await withLibrary(tester, 'lib-movies', (s) async {
      await s.play();
      final playing = s.playing!;
      final player = s.r.container.read(playBackModel.notifier);
      final next = playing.playbackQueue.nextTransition(playing.item.id)!;
      final late = ItemBaseModel.fromBaseDto(
        s.r.cat.get(s.titles.last),
        s.r.container.read(Provider<Ref>((ref) => ref)),
      );
      final model = DirectPlaybackModel(
        item: next.item,
        media: Media(url: next.item.id),
        mediaStreams: MediaStreamsModel(versionStreams: const []),
        playbackQueue: next.state.insertAfterCurrent([late], next.item).removeItemById(s.titles[5]),
      );
      player.state = model;
      await s.r.settle(rounds: 40);
      final expected = [...s.titles]
        ..remove(late.id)
        ..remove(s.titles[5])
        ..insert(2, late.id);
      expect(s.queue, expected);
      expect(s.playing?.item.id, s.titles[1]);
    });
  });

  testWidgets('a request that fails is asked again', (tester) async {
    await withLibrary(tester, 'lib-movies', (s) async {
      var failures = 0;
      s.r.cat.fails = (name, args) => args[#limit] == null && args[#parentId] == 'lib-movies' && failures++ == 0;
      await s.play();
      expect(s.queue, hasLength(20));
      await s.r.settle(rounds: 120);
      expect(failures, greaterThan(1));
      expect(s.queue, s.titles);
    });
  });

  testWidgets('a group is handed the whole queue, as it starts', (tester) async {
    await withLibrary(tester, 'lib-movies', inGroup: true, (s) async {
      await s.play();
      await s.r.settle(rounds: 40);
      expect(s.models.queues, isEmpty);
      expect(s.group.queues.single, s.titles);
    });
  });

  testWidgets('a playlist of videos plays from its first page, and asks for no page twice', (tester) async {
    await withLibrary(tester, 'lib-movies', (s) async {
      final films = [for (var i = 0; i < 90; i++) 'zz-$i'];
      await s.playPlaylist(films);
      expect(s.playing?.item.id, films.first);
      expect(s.queue, films.take(50));
      await s.r.settle(rounds: 40);
      expect(s.queue, films);
      expect(s.playlistPages, [(0, 50), (50, 100)]);
    });
  });

  testWidgets('a short playlist is one request', (tester) async {
    await withLibrary(tester, 'lib-movies', (s) async {
      await s.playPlaylist(['zz-3', 'zz-1', 'zz-2']);
      expect(s.queue, ['zz-3', 'zz-1', 'zz-2']);
      await s.r.settle(rounds: 40);
      expect(s.queue, ['zz-3', 'zz-1', 'zz-2']);
      expect(s.playlistPages, hasLength(1));
    });
  });

  testWidgets('a playlist played in a group has its whole queue as it starts', (tester) async {
    await withLibrary(tester, 'lib-movies', inGroup: true, (s) async {
      final films = [for (var i = 0; i < 90; i++) 'zz-$i'];
      await s.playPlaylist(films);
      await s.r.settle(rounds: 40);
      expect(s.models.queues.single, films, reason: 'in a group the queue is whole as it starts');
    });
  });

  testWidgets('a playlist that cannot be read says so, and leaves no loader behind', (tester) async {
    await withLibrary(tester, 'lib-movies', (s) async {
      s.r.cat.fails = (name, args) => name == 'playlistsPlaylistIdItemsGet';
      await s.playPlaylist(['zz-1']);
      await s.r.settle(rounds: 20);
      expect(find.byType(LookDialog), findsNothing);
      expect(s.playing, isNull);
    });
  });
}
