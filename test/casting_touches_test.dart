// Four things about casting and the minimized player: no volume control for a
// device whose volume is fixed, no picture-in-picture while casting, the
// casting bar on a phone sitting on the bottom bar rather than under it, and
// the bar following a drag upwards only.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/pip_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/video_volume_slider.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_player_bar.dart';
import 'package:chudder/widgets/navigation_scaffold/components/phone_bottom_bars.dart';
import 'package:chudder/widgets/navigation_scaffold/components/video_player_bar_content.dart';
import 'package:chudder/widgets/pip_lifecycle_controller.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/wrappers/pip_manager.dart';
import 'package:chudder/wrappers/players/cast/desktop/castv2_channel.dart';
import 'package:chudder/wrappers/players/dlna_discovery.dart';
import 'package:chudder/wrappers/players/dlna_player.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import 'dpad/dpad_fakes.dart';

EpisodeModel _episode() => EpisodeModel(
  seriesName: 'Show',
  season: 1,
  episode: 2,
  episodeEnd: null,
  name: 'Episode 2',
  id: 'show-1-2',
  overview: const OverviewModel(),
  parentId: 'show',
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: const UserData(),
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
  canDownload: null,
  canDelete: null,
);

MediaStreamsModel _withPicture() => MediaStreamsModel(
  versionStreamIndex: 0,
  versionStreams: [
    VersionStreamModel(
      name: 'file',
      index: 0,
      defaultAudioStreamIndex: null,
      defaultSubStreamIndex: null,
      videoStreams: [
        VideoStreamModel(
          name: 'video',
          codec: 'h264',
          isDefault: true,
          isExternal: false,
          index: 0,
          videoDoViTitle: null,
          videoRangeType: null,
          bitRate: null,
          width: 1920,
          height: 1080,
          frameRate: 24,
        ),
      ],
      audioStreams: const [],
      subStreams: const [],
    ),
  ],
);

/// A cast in the state a test wants, without discovery.
class _Cast extends CastNotifier {
  _Cast(super.ref, CastState initial) {
    state = initial;
  }

  void set(CastState next) => state = next;

  @override
  Future<void> discover({Duration timeout = const Duration(seconds: 5)}) async {}
}

const _connected = CastState(
  status: CastConnectionStatus.connected,
  connectedDeviceName: 'Living room TV',
  connectedDeviceId: 'tv',
);

AdaptiveLayoutModel _layout({required ViewSize viewSize, InputDevice input = InputDevice.pointer}) =>
    AdaptiveLayoutModel(
      viewSize: viewSize,
      layoutMode: viewSize == ViewSize.phone ? LayoutMode.single : LayoutMode.dual,
      inputDevice: input,
      platform: viewSize == ViewSize.phone ? TargetPlatform.android : TargetPlatform.windows,
      isDesktop: viewSize != ViewSize.phone,
      posterDefaults: const PosterDefaults(size: 350, ratio: 0.55),
      controller: const {},
      sideBarWidth: 0,
      topBarHeight: 0,
      statusBarHeight: 0,
    );

Future<void> _pump(
  WidgetTester tester, {
  required Size size,
  required ViewSize viewSize,
  required Widget child,
  List<Override> overrides = const [],
  EdgeInsets padding = EdgeInsets.zero,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = FakeViewPadding(bottom: padding.bottom);
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final PlaybackModel playing = DirectPlaybackModel(
    item: _episode(),
    media: const Media(url: 'episode'),
    queue: [_episode()],
    mediaStreams: _withPicture(),
  );
  final theme = FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...playerFakes,
        sharedPreferencesProvider.overrideWithValue(preferences),
        playBackModel.overrideWith((ref) => playing),
        mediaPlaybackProvider.overrideWith(
          (ref) => MediaPlaybackModel(
            state: VideoPlayerState.minimized,
            playing: true,
            position: const Duration(minutes: 3),
            duration: const Duration(minutes: 22),
          ),
        ),
        ...overrides,
      ],
      child: AdaptiveLayout(
        data: _layout(viewSize: viewSize),
        child: MaterialApp(
          theme: theme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: child),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 200));
}

Widget _miniBar() => Align(
  alignment: Alignment.bottomCenter,
  child: SizedBox(
    width: 1800,
    height: 95,
    child: LayoutBuilder(
      builder: (context, constraints) => VideoFloatingPlayerBarContent(
        constraints: constraints,
        item: _episode(),
        itemActions: [
          ItemActionButton(label: const Text('Stop'), icon: const Icon(Icons.close_rounded), action: () {}),
        ],
        showExpandButton: false,
        onShowExpandButton: (_) {},
        openFullScreenPlayer: () {},
      ),
    ),
  ),
);

/// A PiP platform that records what it was asked.
class _FakePipClient implements PipClient {
  final setups = <bool>[];
  int disables = 0;
  int starts = 0;

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<bool> isAutoEnterSupported() async => true;

  @override
  Future<void> setup({
    required double aspectWidth,
    required double aspectHeight,
    required bool autoEnterEnabled,
    Rect? sourceRectHint,
  }) async => setups.add(autoEnterEnabled);

  @override
  Future<void> disableAutoEnter() async => disables++;

  @override
  Future<bool> start() async {
    starts++;
    return true;
  }

  @override
  Future<void> stop() async {}

  @override
  void registerStateChangedObserver(void Function(bool isInPip) observer) {}

  @override
  Future<void> dispose() async {}
}

/// A DLNA RenderingControl that answers SetVolume and GetVolume the way it is
/// told to.
Future<HttpServer> _renderingControl({required int status, String? errorCode}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    await utf8.decoder.bind(request).join();
    request.response.statusCode = status;
    request.response.write(
      errorCode == null
          ? '<s:Envelope><s:Body><u:SetVolumeResponse/></s:Body></s:Envelope>'
          : '<s:Envelope><s:Body><s:Fault><detail><UPnPError><errorCode>$errorCode</errorCode>'
                '<errorDescription>Invalid Action</errorDescription></UPnPError></detail></s:Fault></s:Body></s:Envelope>',
    );
    await request.response.close();
  });
  return server;
}

DlnaPlayer _dlna({Uri? renderingControl}) => DlnaPlayer(
  DlnaRenderer(
    id: 'tv',
    name: 'TV',
    avTransportControlUrl: Uri.parse('http://127.0.0.1:9/avt'),
    renderingControlUrl: renderingControl,
  ),
  ({audioStreamIndex, subtitleStreamIndex, maxBitrate, startPosition, step = CastStreamStep.original, subtitlePicked = false}) async => null,
);

/// The test binding answers every request with a 400; these talk to a real
/// server on this machine.
class _RealNetwork extends HttpOverrides {}

Future<void> _realNetwork(Future<void> Function() body) => HttpOverrides.runWithHttpOverrides(body, _RealNetwork());

void main() {
  group('a cast device whose volume is fixed', () {
    test('the Cast control type: fixed cannot be set, attenuation and master can', () {
      expect(RemoteVolumeControl.fromCastControlType('fixed'), RemoteVolumeControl.fixed);
      expect(RemoteVolumeControl.fromCastControlType('attenuation'), RemoteVolumeControl.adjustable);
      expect(RemoteVolumeControl.fromCastControlType('master'), RemoteVolumeControl.adjustable);
      expect(RemoteVolumeControl.fromCastControlType(null), RemoteVolumeControl.unknown);
    });

    test('desktop reads it from the receiver status', () {
      Map<String, dynamic> status(Object? volume) => {
        'type': 'RECEIVER_STATUS',
        'status': {'volume': volume, 'applications': []},
      };
      expect(
        receiverStatusVolumeControl(status({'controlType': 'fixed', 'level': 1.0, 'muted': false})),
        RemoteVolumeControl.fixed,
      );
      expect(
        receiverStatusVolumeControl(status({'controlType': 'attenuation', 'level': 0.4})),
        RemoteVolumeControl.adjustable,
      );
      expect(receiverStatusVolumeControl(status({'level': 0.4})), RemoteVolumeControl.unknown);
      expect(receiverStatusVolumeControl({'type': 'RECEIVER_STATUS'}), RemoteVolumeControl.unknown);
    });

    test('DLNA: no RenderingControl is fixed, one is unknown until it answers', () {
      expect(_dlna().volumeControl.value, RemoteVolumeControl.fixed);
      expect(
        _dlna(renderingControl: Uri.parse('http://127.0.0.1:9/rc')).volumeControl.value,
        RemoteVolumeControl.unknown,
      );
    });

    test('DLNA: a renderer with no SetVolume action is fixed after it says so', () async {
      await _realNetwork(() async {
        final server = await _renderingControl(status: 500, errorCode: '401');
        addTearDown(server.close);
        final player = _dlna(renderingControl: Uri.parse('http://127.0.0.1:${server.port}/rc'));
        await player.setVolume(40);
        expect(player.volumeControl.value, RemoteVolumeControl.fixed);
      });
    });

    test('DLNA: a refusal that is not "no such action" (606, nothing playing) changes nothing', () async {
      await _realNetwork(() async {
        final server = await _renderingControl(status: 500, errorCode: '606');
        addTearDown(server.close);
        final player = _dlna(renderingControl: Uri.parse('http://127.0.0.1:${server.port}/rc'));
        await player.setVolume(40);
        expect(player.volumeControl.value, RemoteVolumeControl.unknown);
      });
    });

    test('DLNA: a SetVolume that goes through is adjustable', () async {
      await _realNetwork(() async {
        final server = await _renderingControl(status: 200);
        addTearDown(server.close);
        final player = _dlna(renderingControl: Uri.parse('http://127.0.0.1:${server.port}/rc'));
        await player.setVolume(40);
        expect(player.volumeControl.value, RemoteVolumeControl.adjustable);
        expect(player.remoteVolumeLevel, 40);
      });
    });

    for (final fixed in [false, true]) {
      testWidgets('the mini bar while casting to a ${fixed ? 'fixed-volume' : 'settable'} device: volume '
          '${fixed ? 'hidden' : 'shown'}', (tester) async {
        final shown = !fixed;
        await _pump(
          tester,
          size: const Size(1800, 900),
          viewSize: ViewSize.desktop,
          child: _miniBar(),
          overrides: [
            castProvider.overrideWith((ref) => _Cast(ref, _connected)),
            volumeControlProvider.overrideWithValue(fixed ? RemoteVolumeControl.fixed : RemoteVolumeControl.unknown),
          ],
        );
        expect(find.byType(VideoVolumeSlider), shown ? findsOneWidget : findsNothing);
        expect(find.byTooltip('Volume'), shown ? findsOneWidget : findsNothing);
      });
    }

    testWidgets('the slider on its own draws nothing for a fixed device', (tester) async {
      await _pump(
        tester,
        size: const Size(800, 600),
        viewSize: ViewSize.desktop,
        child: const Center(child: VideoVolumeSlider(stretch: true)),
        overrides: [volumeControlProvider.overrideWithValue(RemoteVolumeControl.fixed)],
      );
      expect(find.byTooltip('Volume'), findsNothing);
      expect(tester.getSize(find.byType(VideoVolumeSlider)), Size.zero);
    });
  });

  group('picture-in-picture', () {
    setUp(() => debugPipPlatformSupported = true);
    tearDown(() => debugPipPlatformSupported = null);

    Future<_FakePipClient> pumpPip(WidgetTester tester, CastState cast, {void Function(_Cast cast)? hold}) async {
      final client = _FakePipClient();
      await _pump(
        tester,
        size: const Size(400, 860),
        viewSize: ViewSize.phone,
        child: const PipLifecycleController(child: SizedBox.expand()),
        overrides: [
          pipManagerProvider.overrideWith((ref) => PipManager(client: client)),
          castProvider.overrideWith((ref) {
            final notifier = _Cast(ref, cast);
            hold?.call(notifier);
            return notifier;
          }),
        ],
      );
      await tester.pump();
      return client;
    }

    testWidgets('a minimized video here is set up to go into PiP on leaving the app', (tester) async {
      final client = await pumpPip(tester, const CastState());
      expect(client.setups, [true], reason: 'auto-enter on');
      expect(client.disables, 0);
    });

    testWidgets('while casting it is not: auto-enter off and no window set up', (tester) async {
      final client = await pumpPip(tester, _connected);
      expect(client.setups, isEmpty);
      expect(client.disables, 1);
      expect(client.starts, 0);
    });

    testWidgets('a cast starting turns it off, and the cast ending brings it back', (tester) async {
      late _Cast cast;
      final client = await pumpPip(tester, const CastState(), hold: (notifier) => cast = notifier);
      expect(client.setups, [true]);

      cast.set(_connected);
      await tester.pump();
      await tester.pump();
      expect(client.disables, 1);

      cast.set(const CastState(status: CastConnectionStatus.idle));
      await tester.pump();
      await tester.pump();
      expect(client.setups, [true, true]);
    });
  });

  group('the mini player bar on a phone', () {
    test('every mini bar rides on the bottom bar while the bottom bar is there', () {
      expect(playerBarRidesPhoneBar(showPlayerBar: true, showsPhoneBar: true), isTrue);
      expect(playerBarRidesPhoneBar(showPlayerBar: true, showsPhoneBar: false), isFalse);
      expect(playerBarRidesPhoneBar(showPlayerBar: false, showsPhoneBar: true), isFalse);
    });

    Future<void> pumpBars(WidgetTester tester, {required double phoneBarHeight}) async {
      tester.view.physicalSize = const Size(400, 860);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(bottom: 24);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            extendBody: true,
            body: const SizedBox.expand(),
            bottomNavigationBar: PhoneBottomBars(
              playerBar: const SizedBox(key: Key('player'), height: 75, width: double.infinity),
              // The bottom bar reads the safe area itself; here it says
              // what it was left of it.
              phoneBar: Builder(
                builder: (context) => SizedBox(
                  key: const Key('nav'),
                  height: phoneBarHeight + MediaQuery.paddingOf(context).bottom,
                  width: double.infinity,
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('playback starting or stopping does not build the bottom bar anew', (tester) async {
      tester.view.physicalSize = const Size(400, 860);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(bottom: 24);
      addTearDown(tester.view.reset);
      var builtAnew = 0;
      Widget bars({required bool playing}) => MaterialApp(
        home: Scaffold(
          extendBody: true,
          body: const SizedBox.expand(),
          bottomNavigationBar: PhoneBottomBars(
            playerBar: playing ? const SizedBox(key: Key('player'), height: 75, width: double.infinity) : null,
            phoneBar: _CountsStarts(onStart: () => builtAnew++),
          ),
        ),
      );
      await tester.pumpWidget(bars(playing: false));
      expect(tester.getRect(find.byType(_CountsStarts)).bottom, 860, reason: 'alone it takes the safe area itself');
      await tester.pumpWidget(bars(playing: true));
      await tester.pumpWidget(bars(playing: false));
      expect(builtAnew, 1);
    });

    testWidgets('the player bar sits on top of the bottom bar, which keeps the floor', (tester) async {
      await pumpBars(tester, phoneBarHeight: 84);
      final player = tester.getRect(find.byKey(const Key('player')));
      final nav = tester.getRect(find.byKey(const Key('nav')));
      expect(player.bottom, lessThanOrEqualTo(nav.top), reason: 'above the bottom bar, not under it');
      expect(nav.bottom, 860 - 24, reason: 'the bottom bar on the safe area, as without a player bar');
      expect(nav.height, 84, reason: 'the safe area is not counted twice');
    });

    testWidgets('with the bottom bar scrolled away the player bar comes down to the safe area', (tester) async {
      await pumpBars(tester, phoneBarHeight: 0);
      final player = tester.getRect(find.byKey(const Key('player')));
      expect(player.bottom, 860 - 24);
    });
  });

  group('dragging the mini bar', () {
    Future<void> pumpBar(WidgetTester tester) => _pump(
      tester,
      size: const Size(400, 860),
      viewSize: ViewSize.phone,
      child: const Align(alignment: Alignment.bottomCenter, child: FloatingPlayerBar()),
      overrides: [castProvider.overrideWith((ref) => _Cast(ref, _connected))],
    );

    Finder bar() => find.byKey(const Key('CurrentlyPlayingBar'));

    testWidgets('down: it stays where it is', (tester) async {
      await pumpBar(tester);
      final rest = tester.getTopLeft(find.byType(VideoFloatingPlayerBarContent));
      final gesture = await tester.startGesture(tester.getCenter(bar()));
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(0, 20));
        await tester.pump();
      }
      expect(tester.getTopLeft(find.byType(VideoFloatingPlayerBarContent)), rest);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byType(FloatingPlayerBar), findsOneWidget, reason: 'nothing was stopped or dismissed');
    });

    testWidgets('up: it follows the finger', (tester) async {
      await pumpBar(tester);
      final rest = tester.getTopLeft(find.byType(VideoFloatingPlayerBarContent));
      final gesture = await tester.startGesture(tester.getCenter(bar()));
      await gesture.moveBy(const Offset(0, -25));
      await tester.pump();
      await gesture.moveBy(const Offset(0, -25));
      await tester.pump();
      expect(tester.getTopLeft(find.byType(VideoFloatingPlayerBarContent)).dy, lessThan(rest.dy));
      // Back to where it started before letting go, so nothing opens.
      await gesture.moveBy(const Offset(0, 50));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byType(VideoFloatingPlayerBarContent)), rest);
    });
  });
}

/// Counts how often it is built from scratch rather than updated.
class _CountsStarts extends StatefulWidget {
  const _CountsStarts({required this.onStart});

  final VoidCallback onStart;

  @override
  State<_CountsStarts> createState() => _CountsStartsState();
}

class _CountsStartsState extends State<_CountsStarts> {
  @override
  void initState() {
    super.initState();
    widget.onStart();
  }

  @override
  Widget build(BuildContext context) =>
      SizedBox(height: 84 + MediaQuery.paddingOf(context).bottom, width: double.infinity);
}
