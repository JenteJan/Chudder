// The full-screen music player left open: what it does while a song simply
// plays on, and once as it opens.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/playback_queue_state.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/models/syncing/sync_settings_model.dart';
import 'package:chudder/providers/audio_lyrics_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/audio_player_full_screen.dart';
import 'package:chudder/widgets/shared/fladder_slider.dart';

import 'dpad/dpad_fakes.dart';
import 'dpad/dpad_walk.dart';

/// A song that counts how often its cover's colour is worked out.
class _Song extends AudioModel {
  _Song()
    : super(
        name: 'Song',
        id: 'song',
        album: 'Album',
        albumId: 'album',
        overview: const OverviewModel(),
        parentId: 'album',
        playlistId: null,
        images: null,
        childCount: null,
        primaryRatio: null,
        userData: const UserData(),
        parentImages: null,
        mediaStreams: MediaStreamsModel(versionStreams: const []),
      );

  int coloursAsked = 0;

  @override
  ImagesData? get getPosters {
    if (StackTrace.current.toString().contains('fetchAlbumDominantColor')) coloursAsked++;
    return super.getPosters;
  }
}

class _NoLyrics extends AudioLyricsNotifier {
  _NoLyrics(super.ref);

  @override
  Future<void> loadForTrack(String? itemId) async {}
}

class _NoSync extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _NoSync() : super(SyncSettingsModel());

  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Host extends RouterDelegate<Object> with ChangeNotifier {
  @override
  Widget build(BuildContext context) => const AudioPlayerFullScreen();

  @override
  Future<bool> popRoute() async => false;

  @override
  Future<void> setNewRoutePath(Object configuration) async {}
}

void main() {
  late _Song song;

  Future<ProviderContainer> open(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    song = _Song();
    final PlaybackModel playing = DirectPlaybackModel(
      item: song,
      media: const Media(url: 'song'),
      queue: [song],
      playbackQueue: PlaybackQueueState.fromQueue([song], initialItemId: song.id),
    );
    await pumpDpad(
      tester,
      overrides: [
        ...playerFakes,
        sharedPreferencesProvider.overrideWithValue(preferences),
        playBackModel.overrideWith((ref) => playing),
        audioLyricsProvider.overrideWith((ref) => _NoLyrics(ref)),
        syncProvider.overrideWith((ref) => _NoSync()),
      ],
      child: Router(routerDelegate: _Host(), backButtonDispatcher: RootBackButtonDispatcher()),
    );
    return ProviderScope.containerOf(tester.element(find.byType(AudioPlayerFullScreen)));
  }

  testWidgets('a second further into the song is one frame, not a slide of them', (tester) async {
    final container = await open(tester);
    final playback = container.read(mediaPlaybackProvider.notifier);
    playback.update((state) => state.copyWith(duration: const Duration(minutes: 4)));
    await tester.pumpAndSettle();

    playback.update((state) => state.copyWith(position: const Duration(minutes: 1)));
    await tester.pump();
    expect(tester.widget<FladderSlider>(find.byType(FladderSlider)).value, 60000);
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('opening works out the colour of the cover once', (tester) async {
    await open(tester);
    expect(song.coloursAsked, 1);
  });
}
