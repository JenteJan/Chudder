// The sound settings under the audio tracks: night mode and dialogue boost
// by remote, and greyed with the reason when the track is passed through;
// in the settings, those and "same volume across films".

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'all_player_settings.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/video_player/components/player_side_panel.dart';
import 'package:chudder/screens/video_player/components/video_player_options_sheet.dart';
import 'package:chudder/wrappers/players/audio_output.dart';
import 'package:chudder/wrappers/players/mpv_sound.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

final _audio = AudioStreamModel(
  displayTitle: 'English - AC3 - 5.1',
  name: '',
  codec: 'ac3',
  isDefault: true,
  isExternal: false,
  index: 1,
  language: 'eng',
  channelLayout: '5.1',
  sampleRate: null,
  channels: 6,
  bitRate: null,
  bitDepth: null,
  profile: null,
  spatialFormat: null,
);

PlaybackModel get _playing {
  final streams = MediaStreamsModel(
    defaultAudioStreamIndex: 1,
    defaultSubStreamIndex: -1,
    versionStreams: [
      VersionStreamModel(
        name: 'main',
        index: 0,
        id: 'source',
        defaultAudioStreamIndex: 1,
        defaultSubStreamIndex: -1,
        videoStreams: const [],
        audioStreams: [_audio],
        subStreams: const [],
      ),
    ],
  );
  return DirectPlaybackModel(
    item: MovieModel(
      originalTitle: 'Film',
      premiereDate: DateTime(2019),
      sortName: 'Film',
      status: '',
      name: 'Film',
      id: 'film',
      overview: const OverviewModel(),
      userData: const UserData(),
      parentId: null,
      playlistId: null,
      images: null,
      childCount: null,
      primaryRatio: null,
      parentImages: null,
      mediaStreams: streams,
      canDownload: null,
      canDelete: null,
    ),
    media: const Media(url: 'film'),
    mediaStreams: streams,
  );
}

Future<List<Override>> _overrides() async {
  SharedPreferences.setMockInitialValues({});
  return [
    ...playerFakes,
    sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
    playBackModel.overrideWith((ref) => _playing),
  ];
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(PlayerSidePanel)));

Future<void> _press(WidgetTester tester, Key row) async {
  focusNodeIn(find.byKey(row)).requestFocus();
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() {
    SoundNow.abilities.value = null;
    CurrentAudioOutput.key.value = null;
  });

  testWidgets('night mode and dialogue boost are reached and set by remote', (tester) async {
    SoundNow.abilities.value = SoundAbilities.of(
      const SoundTrack(codec: 'ac3', channels: 6, channelLayout: '5.1'),
      const [],
      const {'equalizer', 'acompressor'},
    );
    await openDpad(tester, (context) => showAudioSelection(context), overrides: await _overrides());
    final panel = find.byType(PlayerSidePanel);
    expect(find.text('Sound'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: panel);

    await _press(tester, const Key('sound-night-mode'));
    expect(_container(tester).read(videoPlayerSettingsProvider).nightMode, isTrue);

    await _press(tester, const Key('sound-dialogue-boost'));
    expect(_container(tester).read(videoPlayerSettingsProvider).dialogueBoost, DialogueBoost.low);
    expect(find.text('Low'), findsOneWidget);
    await _press(tester, const Key('sound-dialogue-boost'));
    expect(_container(tester).read(videoPlayerSettingsProvider).dialogueBoost, DialogueBoost.high);
  });

  testWidgets('passed through: both greyed, saying why, and a press changes nothing', (tester) async {
    SoundNow.abilities.value = SoundAbilities.of(
      const SoundTrack(codec: 'ac3', channels: 6, channelLayout: '5.1'),
      const ['ac3'],
      const {'equalizer', 'acompressor'},
    );
    await openDpad(tester, (context) => showAudioSelection(context), overrides: await _overrides());
    expect(find.text('Off while this track goes to the receiver as it is (passthrough)'), findsNWidgets(2));
    await tester.tap(find.byKey(const Key('sound-night-mode')), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(_container(tester).read(videoPlayerSettingsProvider).nightMode, isFalse);
  });

  testWidgets('nothing about sound while mpv plays no film', (tester) async {
    await openDpad(tester, (context) => showAudioSelection(context), overrides: await _overrides());
    expect(find.text('Sound'), findsNothing);
    expect(find.byKey(const Key('sound-night-mode')), findsNothing);
  });

  // Linux: its libmpv has the filters dialogue boost needs (Windows' does not).
  testWidgets('the settings page: night mode and dialogue boost by remote', (tester) async {
    await pumpDpad(tester, overrides: await _overrides(), child: const AllPlayerSettings());
    final container = ProviderScope.containerOf(tester.element(find.byType(AllPlayerSettings)));
    container.read(videoPlayerSettingsProvider.notifier).state = container
        .read(videoPlayerSettingsProvider)
        .copyWith(playerOptions: PlayerOptions.libMPV);
    await tester.pumpAndSettle();
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(AllPlayerSettings));
    await tester.scrollUntilVisible(find.text('Reduce loud sounds'), -300, scrollable: find.byType(Scrollable).first);
    expect(find.text('Reduce loud sounds'), findsOneWidget);
    expect(find.text('Dialogue boost'), findsOneWidget);
    expect(find.text('Same volume across films'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('the audio delay: earlier and later beside its row by remote, kept for the output', (tester) async {
    SoundNow.abilities.value = SoundAbilities.of(
      const SoundTrack(codec: 'ac3', channels: 6, channelLayout: '5.1'),
      const ['ac3'],
      const {'equalizer'},
    );
    CurrentAudioOutput.key.value = 'hdmi:LG TV';
    await openDpad(tester, (context) => showAudioSelection(context), overrides: await _overrides());
    expect(find.text('Saved for LG TV (HDMI)'), findsOneWidget);
    // Passed through, and still there: mpv delays a bitstream too.
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(PlayerSidePanel));
    await expectPress(
      tester,
      from: find.byKey(const Key('sound-audio-delay')),
      key: LogicalKeyboardKey.arrowRight,
      to: find.byKey(const Key('sound-audio-delay-earlier')),
    );
    await _press(tester, const Key('sound-audio-delay-later'));
    await _press(tester, const Key('sound-audio-delay-later'));
    expect(_container(tester).read(videoPlayerSettingsProvider).audioDelays, {'hdmi:LG TV': 50});
    expect(find.text('+50 ms'), findsOneWidget);
    await _press(tester, const Key('sound-audio-delay-earlier'));
    expect(_container(tester).read(videoPlayerSettingsProvider).audioDelays, {'hdmi:LG TV': 25});
    // The row itself: back to none, and forgotten.
    await _press(tester, const Key('sound-audio-delay'));
    expect(_container(tester).read(videoPlayerSettingsProvider).audioDelays, isEmpty);
  });

  testWidgets('the settings page lists the saved delays, each reset by remote', (tester) async {
    await pumpDpad(tester, overrides: await _overrides(), child: const AllPlayerSettings());
    final container = ProviderScope.containerOf(tester.element(find.byType(AllPlayerSettings)));
    container.read(videoPlayerSettingsProvider.notifier).state = container
        .read(videoPlayerSettingsProvider)
        .copyWith(playerOptions: PlayerOptions.libMPV, audioDelays: const {'device:Speakers (Realtek)': -75});
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Speakers (Realtek)'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('Speakers (Realtek)'), findsOneWidget);
    expect(find.text('-75 ms'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(AllPlayerSettings));
    // The walk ends at the foot of the page.
    await tester.scrollUntilVisible(find.text('Speakers (Realtek)'), -300, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    final row = find.ancestor(of: find.text('Speakers (Realtek)'), matching: find.byType(SettingsListTile));
    focusNodeIn(row).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(videoPlayerSettingsProvider).audioDelays, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
