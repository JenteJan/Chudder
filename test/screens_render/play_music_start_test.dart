// Music starts with the first few songs of a long list, the player asking for
// the rest as it goes: none skipped, and never another song than was picked.

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/artist_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/music_dashboard_provider.dart';
import 'package:chudder/screens/details_screens/tracks_detail_screen.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/screens/shared/media/track_list.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/action_site.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';

import 'harness/fake_play.dart';
import 'harness/screen_app.dart';

const _count = 700;

BaseItemDto _song(int i) => BaseItemDto(
  id: 'song-$i',
  name: 'Song $i',
  type: BaseItemKind.audio,
  parentIndexNumber: 9,
  indexNumber: i,
  dateCreated: DateTime(2024).subtract(Duration(days: i)),
);

final _artist = ArtistModel.fromBaseDto(
  const BaseItemDto(id: 'artist', name: 'Artist', type: BaseItemKind.musicartist),
  null,
);

void main() {
  late FakePlayer player;

  Future<void> withSongs(
    WidgetTester tester,
    Future<void> Function(ScreenRender r, BuildContext page, WidgetRef ref) body,
  ) async {
    final r = ScreenRender(tester, look: ButtonLook.values.first, size: ScreenSize.desktop);
    await r.open(
      '/dashboard',
      overrides: [playbackModelHelper.overrideWith((ref) => FakeModels(ref: ref))],
      player: (ref) => player = FakePlayer(ref),
    );
    try {
      r.cat.byId.removeWhere((_, item) => item.type == BaseItemKind.audio);
      for (var i = 0; i < _count; i++) {
        r.cat.byId['song-$i'] = _song(i);
      }
      r.cat.requests.clear();
      final page = tester.element(find.byType(HomeScreen).first);
      await body(r, page, page as WidgetRef);
    } finally {
      await r.close();
    }
  }

  List<Map<Symbol, dynamic>> songRequests(ScreenRender r) => [
    for (final (_, args) in r.cat.requests)
      if ((args[#includeItemTypes] as List?)?.contains(BaseItemKind.audio) ?? false) args,
  ];

  /// The queue as it becomes once the player has asked for all there is.
  Future<List<String>> toTheEnd(ScreenRender r) async {
    final start = player.music.single;
    final queue = [...start.queue];
    for (var length = queue.length; ; ) {
      final more = await start.model.queueSource!.fetchQueue(r.container.read, startIndex: length);
      if (more.isEmpty) return queue;
      length += more.length;
      queue.addAll([for (final song in more) song.id].where((id) => !queue.contains(id)));
    }
  }

  testWidgets('an artist starts with a few songs, and all of them follow in order', (tester) async {
    await withSongs(tester, (r, page, ref) async {
      unawaited(_artist.playLatestTracks(page, ref, shuffleEnabled: false));
      await r.settle(rounds: 6);
      expect(player.music.single.queue, [for (var i = 0; i < 5; i++) 'song-$i']);
      expect(songRequests(r).single[#limit], 5);
      expect(await tester.runAsync(() => toTheEnd(r)), [for (var i = 0; i < _count; i++) 'song-$i']);
    });
  });

  testWidgets('an artist shuffled mixes as many songs as before', (tester) async {
    await withSongs(tester, (r, page, ref) async {
      unawaited(_artist.playLatestTracks(page, ref, shuffleEnabled: true));
      await r.settle(rounds: 6);
      expect(player.music.single.queue, hasLength(300));
    });
  });

  testWidgets('a song far into the catalogue is the one that plays', (tester) async {
    await withSongs(tester, (r, page, ref) async {
      unawaited(_artist.playLatestTracks(page, ref, startTrack: AudioModel.fromBaseDto(_song(500), null)));
      await r.settle(rounds: 6);
      final start = player.music.single;
      expect(start.model.item.id, 'song-500');
      expect(start.queue[start.at], 'song-500');
      final all = await tester.runAsync(() => toTheEnd(r));
      expect(all, unorderedEquals([for (var i = 0; i < _count; i++) 'song-$i']));
    });
  });

  MusicSectionQueueSource section(ScreenRender r) => MusicSectionQueueSource(
    fetch: (startIndex, limit) => r.container
        .read(musicDashboardProvider.notifier)
        .fetchTrackQueue(section: MusicTrackSection.recentlyAdded, startIndex: startIndex, limit: limit),
    limit: 200,
  );

  testWidgets('a song of a list on the music home starts with those on the page, and 200 follow', (tester) async {
    await withSongs(tester, (r, page, ref) async {
      unawaited(
        playTrackOf(ActionSite.of(page), AudioModel.fromBaseDto(_song(7), null), source: section(r), shown: 20),
      );
      await r.settle(rounds: 6);
      expect(player.music.single.queue, [for (var i = 0; i < 20; i++) 'song-$i']);
      expect(player.music.single.at, 7);
      expect(await tester.runAsync(() => toTheEnd(r)), [for (var i = 0; i < 200; i++) 'song-$i']);
    });
  });

  testWidgets('a song that has left the list since still plays', (tester) async {
    await withSongs(tester, (r, page, ref) async {
      unawaited(
        playTrackOf(ActionSite.of(page), AudioModel.fromBaseDto(_song(400), null), source: section(r), shown: 20),
      );
      await r.settle(rounds: 6);
      final start = player.music.single;
      expect(start.model.item.id, 'song-400');
      expect(start.queue, ['song-400', for (var i = 0; i < 200; i++) 'song-$i']);
    });
  });

  testWidgets('a song tapped in an instant mix plays in the mix that is listed', (tester) async {
    await withSongs(tester, (r, page, ref) async {
      final mix = _NewMixes();
      unawaited(showTracksDetailsScreen(context: page, item: _artist, ref: ref, queueSource: mix));
      await r.settle(rounds: 8);
      final row = find.text('Song 12');
      tester.widget<TrackList>(find.byType(TrackList).last).onTrackPlayTap!(mix.dealt.first[2]);
      await r.settle(rounds: 8);
      expect(row, findsNothing, reason: 'the list closes');
      final start = player.music.single;
      expect(start.model.item.id, 'song-12');
      expect(start.queue, ['song-10', 'song-11', 'song-12']);
      expect(start.at, 2);
      expect(mix.dealt, hasLength(1), reason: 'the mix was asked for again');
    });
  });
}

/// Another mix each time it is asked for, as the server makes them.
class _NewMixes extends PlaybackQueueSource {
  _NewMixes() : super(limit: 3);

  final dealt = <List<AudioModel>>[];

  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) async {
    final from = (dealt.length + 1) * 10;
    dealt.add([for (var i = 0; i < 3; i++) AudioModel.fromBaseDto(_song(from + i), null)]);
    return dealt.last;
  }
}
