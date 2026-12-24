// A clip in the photo viewer: its picture stays up while it plays, whatever
// the player tells about its position.

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/items/photos_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/photo_viewer/simple_video_player.dart';
import 'package:chudder/widgets/shared/fladder_slider.dart';
import 'package:chudder/wrappers/players/base_player.dart';
import 'package:chudder/wrappers/players/player_states.dart';

import '../dpad/dpad_fakes.dart';
import '../dpad/dpad_walk.dart';

class _Picture extends StatefulWidget {
  const _Picture({super.key});

  static int mounted = 0;

  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  @override
  void initState() {
    super.initState();
    _Picture.mounted++;
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

/// A player with a picture from [init] on, as mpv has.
class _Player extends BasePlayer {
  final _states = StreamController<PlayerState>.broadcast(sync: true);
  bool _ready = false;

  @override
  Stream<PlayerState> get stateStream => _states.stream;

  /// As mpv's: the same object each time, changed.
  void tell({bool playing = true, required Duration position}) {
    lastState.update(playing: playing, position: position, duration: const Duration(seconds: 10));
    _states.add(lastState);
  }

  @override
  Future<void> init(VideoPlayerSettingsModel settings) async => _ready = true;

  @override
  Widget? videoWidget(Key key, BoxFit fit, {FilterQuality filterQuality = FilterQuality.low}) =>
      _ready ? _Picture(key: key) : null;

  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async {}

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> loop(bool loop) async {}

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _clip = PhotoModel(
  albumId: null,
  dateTaken: null,
  thumbnail: null,
  internalType: FladderItemType.video,
  name: 'Clip',
  id: 'clip',
  overview: OverviewModel(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: UserData(),
  canDownload: false,
  canDelete: false,
);

void main() {
  testWidgets('the picture is put up once, and the slider follows only while it shows', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final player = _Player();
    final controls = ValueNotifier(true);
    addTearDown(controls.dispose);
    _Picture.mounted = 0;
    await pumpDpad(
      tester,
      overrides: [
        ...playerFakes,
        sharedPreferencesProvider.overrideWithValue(preferences),
        serverUrlProvider.overrideWith((ref) => 'http://server'),
      ],
      child: Material(
        child: ValueListenableBuilder(
          valueListenable: controls,
          builder: (context, value, _) => SimpleVideoPlayer(
            video: _clip,
            showOverlay: value,
            onTapped: () {},
            createPlayer: () => player,
          ),
        ),
      ),
    );
    // The clip waits a moment before it sets its player up.
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();

    double slider() => tester.widget<FladderSlider>(find.byType(FladderSlider)).value;

    for (var frame = 1; frame <= 60; frame++) {
      player.tell(position: Duration(milliseconds: frame * 33));
      await tester.pump(const Duration(milliseconds: 33));
    }
    expect(_Picture.mounted, 1);
    expect(slider(), closeTo(60 * 33, 200));

    controls.value = false;
    await tester.pump(const Duration(milliseconds: 300));
    final hidden = slider();
    player.tell(position: const Duration(seconds: 5));
    await tester.pump();
    expect(slider(), hidden);

    controls.value = true;
    await tester.pump(const Duration(milliseconds: 300));
    expect(slider(), 5000);
    expect(_Picture.mounted, 1);
  });
}
