// The player's options while casting: only what the television can do, all of
// it reached by remote.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/video_player_options_sheet.dart';
import 'package:chudder/util/bitrate_helper.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

import '../helpers/look_capture.dart';
import 'dpad_fakes.dart';
import 'dpad_walk.dart';

class _Wrapper extends MediaControlsWrapper {
  _Wrapper({required super.ref, required this.casting});
  final bool casting;

  @override
  bool get isCasting => casting;
  @override
  String? get castDeviceName => casting ? 'TV' : null;
  @override
  bool? get castTranscoding => null;
  @override
  bool get playbackRateSupported => !casting;
  @override
  bool get takesQuality => !casting;
  @override
  bool get canTurnAudioOff => !casting;
}

class _Player extends VideoPlayerNotifier {
  _Player(super.ref, {required bool casting}) {
    state = _Wrapper(ref: ref, casting: casting);
  }
}

SubStreamModel _sub(int index, String title) => SubStreamModel(
  name: title,
  id: '$index',
  title: title,
  displayTitle: title,
  language: index == 2 ? 'eng' : 'dut',
  codec: 'subrip',
  isDefault: false,
  isExternal: index != 2,
  index: index,
);

PlaybackModel _playing() {
  final streams = MediaStreamsModel(
    defaultAudioStreamIndex: -1,
    defaultSubStreamIndex: -1001,
    versionStreams: [
      VersionStreamModel(
        name: 'main',
        index: 0,
        id: 'source',
        defaultAudioStreamIndex: 1,
        defaultSubStreamIndex: null,
        videoStreams: const [],
        audioStreams: [
          for (final index in [1, 2])
            AudioStreamModel(
              displayTitle: 'Track $index',
              name: '',
              codec: 'aac',
              isDefault: index == 1,
              isExternal: false,
              index: index,
              language: index == 1 ? 'eng' : 'dut',
              channelLayout: 'stereo',
              sampleRate: null,
              channels: null,
              bitRate: null,
              bitDepth: null,
              profile: null,
              spatialFormat: null,
            ),
        ],
        subStreams: [_sub(2, 'English'), _sub(-1001, 'Mine')],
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
    bitRateOptions: const {Bitrate.auto: true, Bitrate.b4Mbps: false},
  );
}

void main() {
  Future<void> open(WidgetTester tester, void Function(BuildContext) what, {required bool casting}) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await openDpad(
      tester,
      what,
      overrides: [
        userProvider.overrideWith(AdminUser.new),
        sharedPreferencesProvider.overrideWithValue(preferences),
        videoPlayerProvider.overrideWith((ref) => _Player(ref, casting: casting)),
        playBackModel.overrideWith((ref) => _playing()),
      ],
    );
  }

  Finder tile(String label) => find.byWidgetPredicate((w) => w is PlayerQuickTile && w.label == label);

  for (final casting in [false, true]) {
    testWidgets('the options, casting: $casting', (tester) async {
      await open(tester, showVideoPlayerOptions, casting: casting);
      await lookCaptureAfter(tester, 'cast-options');
      final own = casting ? findsNothing : findsOneWidget;
      expect(tile('Speed'), own);
      expect(tile('Picture size'), own);
      expect(find.byType(PlayerQuickTile), casting ? findsNWidgets(2) : findsWidgets);
      expect(tile('Subtitles'), findsOneWidget);
      final value = tester.widget<PlayerQuickTile>(tile('Subtitles')).value;
      expect(value, casting ? 'Off' : isNot('Off'));
      (await walkDpad(tester)).expectAllReachable(within: find.byKey(const Key("mainPage")));
    });

    testWidgets('the subtitles, casting: $casting', (tester) async {
      await open(tester, showSubSelection, casting: casting);
      final rows = tester.widgetList<LookChoiceRow>(find.byType(LookChoiceRow));
      expect(rows, hasLength(casting ? 2 : 3));
      expect(rows.where((row) => row.selected).single.title == 'Off', casting);
    });

    testWidgets('the sound, casting: $casting', (tester) async {
      await open(tester, showAudioSelection, casting: casting);
      final rows = tester.widgetList<LookChoiceRow>(find.byType(LookChoiceRow)).toList();
      expect(rows, hasLength(casting ? 2 : 3));
      expect(rows.indexWhere((row) => row.selected), 0, reason: 'off here; there the first of the film plays');
    });
  }
}
