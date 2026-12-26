// The music player, its queue and the bar's play button, by remote and by
// finger.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_riverpod/misc.dart';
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
import 'package:chudder/models/syncing/sync_settings_model.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/audio_lyrics_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/details_screens/components/item_toggle_buttons.dart';
import 'package:chudder/screens/video_player/audio_player_full_screen.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/video_player_queue.dart';
import 'package:chudder/screens/video_player/components/video_player_volume_indicator.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/navigation_scaffold/components/music_player_bar_content.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

AudioModel _track(int number, {ImagesData? images}) => AudioModel(
  name: 'Track $number',
  id: 'track-$number',
  album: 'Album',
  albumId: 'album',
  overview: const OverviewModel(),
  parentId: 'album',
  playlistId: null,
  images: images,
  childCount: null,
  primaryRatio: null,
  userData: const UserData(),
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
);

/// Lyrics that never load: no server here.
class _NoLyrics extends AudioLyricsNotifier {
  _NoLyrics(super.ref);

  @override
  Future<void> loadForTrack(String? itemId) async {}
}

/// No downloads: the item menu asks whether the track is on the device.
class _NoSync extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _NoSync() : super(SyncSettingsModel());

  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The player without its start-up, counting the play/pause presses that
/// go through SyncPlay's way in.
class _CountingPlayer extends VideoPlayerNotifier {
  _CountingPlayer(super.ref);

  static int userPlayOrPauseCalls = 0;

  @override
  Future<void> userPlayOrPause() async => userPlayOrPauseCalls++;
}

/// The app runs inside a router, and the player listens to its back button.
class _Host extends RouterDelegate<Object> with ChangeNotifier {
  _Host(this.child);

  final Widget child;

  @override
  Widget build(BuildContext context) => child;

  @override
  Future<bool> popRoute() async => false;

  @override
  Future<void> setNewRoutePath(Object configuration) async {}
}

Widget _routed(Widget child) => Router(routerDelegate: _Host(child), backButtonDispatcher: RootBackButtonDispatcher());

/// A router with a navigator of its own, as the app's: the system's back goes
/// to the router, which pops whatever is on top of its navigator.
class _NavigatorHost extends RouterDelegate<Object> with ChangeNotifier {
  _NavigatorHost(this.child);

  final Widget child;
  final GlobalKey<NavigatorState> navigator = GlobalKey();

  @override
  Widget build(BuildContext context) =>
      Navigator(key: navigator, onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => child));

  @override
  Future<bool> popRoute() => navigator.currentState!.maybePop();

  @override
  Future<void> setNewRoutePath(Object configuration) async {}
}

void main() {
  final tracks = [for (var i = 1; i <= 5; i++) _track(i)];
  final PlaybackModel playing = DirectPlaybackModel(
    item: tracks.first,
    media: const Media(url: 'track'),
    queue: tracks,
    playbackQueue: PlaybackQueueState.fromQueue(tracks, initialItemId: tracks.first.id).addToNextUp([_track(9)]),
  );
  late SharedPreferences preferences;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
  });
  List<Override> music() => [
    sharedPreferencesProvider.overrideWithValue(preferences),
    playBackModel.overrideWith((ref) => playing),
    audioLyricsProvider.overrideWith((ref) => _NoLyrics(ref)),
    syncProvider.overrideWith((ref) => _NoSync()),
  ];
  List<Override> overrides() => [...playerFakes, ...music()];

  testWidgets('the full-screen music player: every control by remote', (tester) async {
    // Tall enough for the whole queue at once: the walk jumps from stop to
    // stop without the list scrolling along, so a row left below the fold
    // would find nothing under it.
    await pumpDpad(
      tester,
      overrides: overrides(),
      size: const Size(1920, 1700),
      child: _routed(const AudioPlayerFullScreen()),
    );
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(AudioPlayerFullScreen));

    // The light play button, not a tonal Material one.
    expect(find.byType(PlayerPlayButton), findsOneWidget);
    // No count of the queue anywhere.
    expect(find.textContaining('items'), findsNothing);
  });

  testWidgets('the full-screen music player: down from the end of the queue reaches play', (tester) async {
    await pumpDpad(tester, overrides: overrides(), child: _routed(const AudioPlayerFullScreen()));
    focusNodeIn(find.ancestor(of: find.text('Track 9'), matching: find.byType(FocusButton)).first).requestFocus();
    await tester.pumpAndSettle();
    bool onPlay() =>
        FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<PlayerPlayButton>() != null;
    for (var i = 0; i < 12 && !onPlay(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(onPlay(), isTrue, reason: 'the queue scrolls along and hands over to the seek bar, then play');
  });

  testWidgets('the full-screen music player: ⋯ opens the item sheet, the queue opens the side panel', (tester) async {
    await pumpDpad(tester, overrides: overrides(), child: _routed(const AudioPlayerFullScreen()));

    await tester.tap(find.byTooltip('Options').first);
    await tester.pumpAndSettle();
    expect(find.byType(ItemQuickToggles), findsOneWidget, reason: 'the shared item sheet, favourite and all');
    expect(find.text('Playback information'), findsOneWidget);
    final sheet = await walkDpad(tester);
    sheet.expectAllReachable(within: find.byType(BottomSheet));
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Queue').first);
    await tester.pumpAndSettle();
    expect(find.byType(VideoPlayerQueue), findsOneWidget);
    expect(find.byType(Dialog), findsNothing, reason: 'not the old centred dialog');
  });

  testWidgets('the full-screen music player: back with a dialog over it closes the dialog only', (tester) async {
    final host = _NavigatorHost(const AudioPlayerFullScreen());
    await pumpDpad(
      tester,
      overrides: overrides(),
      child: Router(routerDelegate: host, backButtonDispatcher: RootBackButtonDispatcher()),
    );
    final container = ProviderScope.containerOf(tester.element(find.byType(AudioPlayerFullScreen)));
    final before = container.read(mediaPlaybackProvider).state;

    showDialog<void>(
      context: tester.element(find.byType(AudioPlayerFullScreen)),
      useRootNavigator: false,
      builder: (context) => const AlertDialog(content: Text('a dialog over the player')),
    );
    await tester.pumpAndSettle();

    // The system's back, as a phone's gesture or a remote's back sends it.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('a dialog over the player'), findsNothing, reason: 'back is for the dialog on top');
    expect(container.read(mediaPlaybackProvider).state, before, reason: 'the player closed under the dialog');
  });

  testWidgets('the music queue panel: every track, its menu and clearing "up next" by remote', (tester) async {
    await openDpad(tester, (context) => showPlayerQueue(context, context as WidgetRef), overrides: overrides());
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(VideoPlayerQueue));
    walk.expectAllReachable(within: find.byType(VideoPlayerQueue));
    // Both of music's sections, and no count under the title.
    expect(find.text('Up next'), findsOneWidget);
    expect(find.text('Clear'), findsOneWidget);
    expect(find.textContaining('items'), findsNothing);
  });

  testWidgets('the covers beside the queue are decoded as small as they are drawn', (tester) async {
    final covered = [
      // The one playing gives the page its colour, from a cover that is there.
      _track(1),
      for (var i = 2; i <= 5; i++)
        _track(i, images: ImagesData(primary: ImageData(path: 'cover-$i.png', key: 'cover-$i'))),
    ];
    final PlaybackModel coveredPlaying = DirectPlaybackModel(
      item: covered.first,
      media: const Media(url: 'track'),
      queue: covered,
      playbackQueue: PlaybackQueueState.fromQueue(covered, initialItemId: covered.first.id),
    );
    await pumpDpad(
      tester,
      size: const Size(1920, 1700),
      overrides: [
        ...playerFakes,
        sharedPreferencesProvider.overrideWithValue(preferences),
        playBackModel.overrideWith((ref) => coveredPlaying),
        audioLyricsProvider.overrideWith((ref) => _NoLyrics(ref)),
        syncProvider.overrideWith((ref) => _NoSync()),
      ],
      child: _routed(const AudioPlayerFullScreen()),
    );
    final thumbs = find.descendant(of: find.byType(ListTile), matching: find.byType(FladderImage));
    final decoded = tester
        .widgetList<Image>(find.descendant(of: thumbs, matching: find.byType(Image)))
        .map((picture) => picture.image)
        .whereType<CoverResizeImage>();
    expect(decoded, hasLength(4));
    expect(decoded.map((picture) => picture.height), everyElement(lessThan(100)));
  });

  testWidgets('a long queue builds the rows in view, not all of them, and down still reaches the last', (tester) async {
    final long = [for (var i = 1; i <= 300; i++) _track(i)];
    final PlaybackModel longPlaying = DirectPlaybackModel(
      item: long.first,
      media: const Media(url: 'track'),
      queue: long,
      playbackQueue: PlaybackQueueState.fromQueue(long, initialItemId: long.first.id),
    );
    await openDpad(
      tester,
      (context) => showPlayerQueue(context, context as WidgetRef),
      overrides: [
        ...playerFakes,
        sharedPreferencesProvider.overrideWithValue(preferences),
        playBackModel.overrideWith((ref) => longPlaying),
        audioLyricsProvider.overrideWith((ref) => _NoLyrics(ref)),
        syncProvider.overrideWith((ref) => _NoSync()),
      ],
    );
    expect(find.text('Track 2'), findsOneWidget);
    expect(find.text('Track 300', skipOffstage: false), findsNothing, reason: 'built only as it scrolls into view');

    for (var i = 0; i < 320 && find.text('Track 300').evaluate().isEmpty; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('Track 300'), findsOneWidget);
  });

  testWidgets("the phone bar's play goes through SyncPlay's userPlayOrPause", (tester) async {
    _CountingPlayer.userPlayOrPauseCalls = 0;
    await pumpDpad(
      tester,
      size: const Size(400, 800),
      overrides: [
        userProvider.overrideWith(AdminUser.new),
        ...music(),
        videoPlayerProvider.overrideWith(_CountingPlayer.new),
      ],
      child: Align(
        alignment: Alignment.bottomCenter,
        child: SizedBox(
          height: 75,
          child: LayoutBuilder(
            builder: (context, constraints) => MusicFloatingPlayerBarContent(
              constraints: constraints,
              item: tracks.first,
              itemActions: const [],
              showExpandButton: false,
              onShowExpandButton: (_) {},
              openFullScreenPlayer: () {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(PlayerPlayButton));
    await tester.pump();
    expect(_CountingPlayer.userPlayOrPauseCalls, 1);

    // The rest of the bar waits behind its ⋯.
    await tester.tap(find.byTooltip('Options'));
    await tester.pumpAndSettle();
    for (final label in ['Previous', 'Next', 'Shuffle', 'Stop']) {
      expect(find.text(label), findsOneWidget, reason: '$label is reachable from the phone bar');
    }
  });

  Future<void> pumpWideBar(WidgetTester tester) => pumpDpad(
      tester,
      size: const Size(1280, 800),
      overrides: overrides(),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: SizedBox(
          height: 85,
          // As the bar holds it: its controls are the player's, on the app's
          // surface (without this glass drew them bare, as if on no bar).
          child: PlayerControlPlace(
            overMedia: false,
            child: LayoutBuilder(
              builder: (context, constraints) => MusicFloatingPlayerBarContent(
                constraints: constraints,
                item: tracks.first,
                itemActions: const [],
                showExpandButton: false,
                onShowExpandButton: (_) {},
                openFullScreenPlayer: () {},
              ),
            ),
          ),
        ),
      ),
    );

  testWidgets('the wide music bar: every control by remote', (tester) async {
    await pumpWideBar(tester);
    expect(find.byType(PlayerPlayButton), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(MusicFloatingPlayerBarContent));
  });

  // On a phone or tablet the player itself stays at full: the volume shown is
  // the device's.
  testWidgets('the mute button on the music bar shows the sound is off', (tester) async {
    await pumpWideBar(tester);
    VideoPlayerSettingsModel.systemVolumeIsTheKnob = true;
    addTearDown(() => VideoPlayerSettingsModel.systemVolumeIsTheKnob = null);
    final settings = ProviderScope.containerOf(
      tester.element(find.byType(MusicFloatingPlayerBarContent)),
    ).read(videoPlayerSettingsProvider.notifier);
    settings.noteVolume(80);
    await tester.pump();
    expect(find.byIcon(volumeIcon(80)), findsOneWidget);
    settings.noteVolume(0);
    await tester.pump();
    expect(find.byIcon(volumeIcon(0)), findsOneWidget);
  });
}
