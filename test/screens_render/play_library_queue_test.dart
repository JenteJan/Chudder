// Play and shuffle on a library start as soon as their first title is known;
// the rest of the queue comes in behind it, whole and in the order it always
// had, whatever was pressed meanwhile.

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/models/collection_types.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/playlist_model.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/language_index_provider.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library_search/library_search_screen.dart';
import 'package:chudder/screens/photo_viewer/photo_viewer_screen.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/item_base_model/starting_play.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_video_window.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

import 'harness/fake_play.dart';
import 'harness/screen_app.dart';

const _count = 90;

/// Every seventh film is in Dutch.
class _Dutch extends LanguageIndexNotifier {
  _Dutch(super.ref);

  static bool isDutch(String id) => id.startsWith('zz-') && int.parse(id.substring(3)) % 7 == 0;

  @override
  Future<void> ensure(Iterable<LanguageWanted> wanted) async => state = LanguageIndex(
    items: {
      ...state.items,
      for (final film in wanted) film.id: LanguageEntry(audio: {isDutch(film.id) ? 'nl' : 'en'}),
    },
  );
}

class _Scene {
  _Scene(this.r, this.library, this.models, this.group);

  final ScreenRender r;
  final String library;
  final FakeModels models;
  final FakeGroup group;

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
    LanguageIndexNotifier Function(Ref ref)? languages,
  }) async {
    final r = ScreenRender(tester, look: ButtonLook.values.first, size: ScreenSize.desktop);
    for (var i = 0; i < _count; i++) {
      final name = 'zz ${'$i'.padLeft(3, '0')}';
      r.cat.byId['zz-$i'] = r.cat.get('movie-1').copyWith(id: 'zz-$i', name: name, sortName: name);
    }
    late FakeModels models;
    final group = FakeGroup();
    await r.open(
      '/dashboard',
      overrides: [
        playbackModelHelper.overrideWith((ref) => models = FakeModels(ref: ref)),
        floatingVideoWindowOverrideProvider.overrideWith((ref) => true),
        syncPlayProvider.overrideWith(() => group),
        if (languages != null) languageIndexProvider.overrideWith(languages),
        if (inGroup) isSyncPlayActiveProvider.overrideWith((ref) => true),
      ],
      player: FakePlayer.new,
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

  for (final shuffle in [false, true]) {
    testWidgets('with a language ticked, only what is in it plays${shuffle ? ', shuffled' : ''}', (tester) async {
      await withLibrary(tester, 'lib-movies', languages: _Dutch.new, (s) async {
        final page = s.r.container.read(librarySearchProvider(Key(s.library)).notifier);
        page.setLanguages(audio: {'nl': true});
        await s.play(shuffle: shuffle);
        await s.r.settle(rounds: 80);
        final dutch = s.titles.where(_Dutch.isDutch);
        expect(s.queue, shuffle ? unorderedEquals(dutch) : dutch);
      });
    });
  }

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

  testWidgets('a load under way as the rest comes in does not leave the queue short', (tester) async {
    await withLibrary(tester, 'lib-shows', (s) async {
      await s.play(shuffle: true);
      // What a next or another quality is made from, and put back once loaded.
      final before = s.playing!;
      expect(s.queue, hasLength(1));
      await s.r.settle(rounds: 60);
      expect(s.queue, hasLength(s.episodes.length));
      s.r.container.read(playBackModel.notifier).state = before;
      await s.r.settle(rounds: 4);
      expect(s.queue.first, before.item.id);
      expect(s.queue, unorderedEquals(s.episodes));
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

  testWidgets("Android's own player starts with the whole queue, for its Next", (tester) async {
    addTearDown(() => leanBackMode = false);
    await withLibrary(tester, 'lib-shows', (s) async {
      leanBackMode = true;
      final settings = s.r.container.read(videoPlayerSettingsProvider.notifier);
      settings.state = settings.state.copyWith(playerOptions: PlayerOptions.nativePlayer);
      await s.play(shuffle: true);
      await s.r.settle(rounds: 40);
      expect(s.models.queues.single, unorderedEquals(s.episodes));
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

  /// The page as it opens [folders] together, each holding the [films] given
  /// for it, with [search] typed.
  Future<LibrarySearchNotifier> openFolders(
    _Scene s,
    Map<BaseItemDto, List<String>> folders, {
    bool favourites = false,
  }) async {
    for (final MapEntry(key: folder, value: films) in folders.entries) {
      for (final id in films) {
        s.r.cat.byId[id] = s.r.cat
            .get('movie-1')
            .copyWith(
              id: id,
              name: id,
              sortName: id,
              parentId: folder.id,
              userData: UserItemDataDto(key: id, isFavorite: id.endsWith('liked')),
            );
      }
      if (folder.type == BaseItemKind.playlist) s.r.cat.playlists[folder.id!] = films;
    }
    final page = s.r.container.read(librarySearchProvider(Key(s.library)).notifier);
    page.state = page.state.copyWith(
      views: {},
      posters: [],
      folderOverwrite: {for (final folder in folders.keys) ItemBaseModel.fromBaseDto(folder, null): true},
      // As the page of a folder or a playlist opens: every kind ticked.
      filters: const LibraryFilterModel()
          .loadModel(CollectionType.folders.defaultFilters)
          .copyWith(favourites: favourites ? true : null),
    );
    return page;
  }

  BaseItemDto folder(String id, [BaseItemKind type = BaseItemKind.folder]) =>
      BaseItemDto(id: id, name: id, type: type, isFolder: true);

  for (final shuffle in [false, true]) {
    testWidgets('folders opened together all play${shuffle ? ', shuffled' : ', in the order of the page'}', (
      tester,
    ) async {
      await withLibrary(tester, 'lib-movies', (s) async {
        final page = await openFolders(s, {
          folder('one'): ['film a', 'film c'],
          folder('two'): ['film b', 'film d'],
        });
        await s.play(shuffle: shuffle);
        await s.r.settle(rounds: 20);
        final all = ['film a', 'film b', 'film c', 'film d'];
        expect(s.queue, shuffle ? unorderedEquals(all) : all);

        final opened = <String>{for (var i = 0; i < 40; i++) (await page.loadRandomItem())!.id};
        expect(opened.where(['film a', 'film c'].contains), isNotEmpty);
        expect(opened.where(['film b', 'film d'].contains), isNotEmpty);
      });
    });
  }

  for (final narrowed in [false, true]) {
    testWidgets('a playlist plays ${narrowed ? 'what is left of it when the page is narrowed' : 'in its own order'}', (
      tester,
    ) async {
      await withLibrary(tester, 'lib-movies', (s) async {
        final page = await openFolders(s, {
          folder('list', BaseItemKind.playlist): ['c', 'a liked', 'b'],
        }, favourites: narrowed);
        final expected = narrowed ? ['a liked'] : ['c', 'a liked', 'b'];
        s.r.cat.responseDelay = null;
        expect({for (var i = 0; i < 40; i++) (await page.loadRandomItem())!.id}, expected.toSet());
        await s.play();
        await s.r.settle(rounds: 20);
        expect(s.queue, expected);
      });
    });
  }

  for (final picked in [false, true]) {
    testWidgets('a photo library of albums shows the photos in ${picked ? 'the album picked' : 'them'}', (
      tester,
    ) async {
      await withLibrary(tester, 'lib-movies', (s) async {
        for (final (id, album) in [('p1', 'one'), ('p2', 'one'), ('p3', 'two')]) {
          s.r.cat.byId[id] = BaseItemDto(id: id, name: id, type: BaseItemKind.photo, parentId: album);
        }
        final albums = [
          for (final id in ['one', 'two'])
            BaseItemDto(id: id, name: id, type: BaseItemKind.photoalbum, parentId: 'photos', isFolder: true),
        ];
        for (final album in albums) {
          s.r.cat.byId[album.id!] = album;
        }
        final page = await openFolders(s, {folder('photos'): []});
        final posters = [for (final album in albums) ItemBaseModel.fromBaseDto(album, null)];
        page.state = page.state.copyWith(posters: posters, selectedPosters: picked ? [posters.first] : []);
        final element = tester.element(find.byType(LibrarySearchScreen).first);
        unawaited(page.viewGallery(element, element as WidgetRef));
        await s.r.settle(rounds: 12);
        final viewer = tester.widget<PhotoViewerScreen>(find.byType(PhotoViewerScreen));
        expect(viewer.items?.map((photo) => photo.id), unorderedEquals(['p1', 'p2', if (!picked) 'p3']));
      });
    });
  }

  testWidgets('photos picked by hand and shuffled are the photos picked', (tester) async {
    await withLibrary(tester, 'lib-movies', (s) async {
      final page = await openFolders(s, {folder('photos'): []});
      final photos = [
        for (final id in ['p1', 'p2', 'p3'])
          ItemBaseModel.fromBaseDto(BaseItemDto(id: id, name: id, type: BaseItemKind.photo), null),
      ];
      page.state = page.state.copyWith(posters: photos, selectedPosters: photos.take(2).toList());
      final element = tester.element(find.byType(LibrarySearchScreen).first);
      unawaited(page.viewGallery(element, element as WidgetRef, shuffle: true));
      await s.r.settle(rounds: 12);
      final viewer = tester.widget<PhotoViewerScreen>(find.byType(PhotoViewerScreen));
      expect(viewer.items?.map((photo) => photo.id), unorderedEquals(['p1', 'p2']));
    });
  });

  testWidgets('music from a search over all libraries plays what was found', (tester) async {
    await withLibrary(tester, 'lib-movies', (s) async {
      final songs = {for (final item in s.r.cat.all) if (item.type == BaseItemKind.audio) item.id!};
      final page = s.r.container.read(librarySearchProvider(Key(s.library)).notifier);
      final element = tester.element(find.byType(LibrarySearchScreen).first);
      Future<void> playFrom(String search) async {
        page.state = page.state.copyWith(
          views: {},
          folderOverwrite: {},
          filters: page.state.filters.copyWith(searchQuery: search),
        );
        unawaited(page.playMusicItems(element, element as WidgetRef));
        await s.r.settle(rounds: 12);
      }

      await playFrom('');
      expect(s.playing, isNull, reason: 'nothing was asked for: not every song there is');
      await playFrom('a');
      expect(s.queue, isNotEmpty);
      expect(songs, containsAll(s.queue));
    });
  });

  testWidgets('music and films another app sends go on where they were there, unless it calls them off', (tester) async {
    await withLibrary(tester, 'lib-movies', (s) async {
      final page = tester.element(find.byType(LibrarySearchScreen).first);
      List<ItemBaseModel> some(BaseItemKind kind) => [
        for (final item in s.r.cat.all.where((item) => item.type == kind).take(3)) ItemBaseModel.fromBaseDto(item, null),
      ];
      final songs = some(BaseItemKind.audio);

      for (final play in <Future<void> Function()>[
        () => songs.playMusicItems(page, page as WidgetRef),
        () => some(BaseItemKind.movie).playLibraryItems(page, page as WidgetRef),
      ]) {
        (StartingPlay()..callOff()).begins(play);
        await s.r.settle(rounds: 12);
        expect(s.playing, isNull);
        expect(find.byType(LookDialog), findsNothing, reason: 'no loader left behind');
      }

      const at = Duration(minutes: 2);
      unawaited(songs.playMusicItems(page, page as WidgetRef, startId: songs[1].id, startPosition: at));
      await s.r.settle(rounds: 12);
      expect(s.playing?.item.id, songs[1].id);
      expect((s.r.container.read(videoPlayerProvider.notifier) as FakePlayer).music.single.from, at);
    });
  });
}
