// A picture subtitle and a cast: the television draws its own, and the film
// comes back to this device with the subtitle that was on - drawn by the app
// from the track it had, or read again by itself.

import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/subtitles/pgs_subtitles_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/background_work.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import '../packages/pgs_subtitles/test/support/sup_writer.dart';
import 'syncplay_sim/sim_world.dart';

class _Tv extends SimPlayer implements RemotePlayer {
  _Tv() : super(Random(2));

  @override
  String get deviceName => 'TV';

  @override
  bool get reportsOwnProgress => false;

  @override
  int? get remoteVolumeLevel => null;

  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => ValueNotifier(RemoteVolumeControl.unknown);

  @override
  bool get canLeavePlaying => false;

  @override
  bool? get transcoding => null;

  @override
  Future<void> leave() async {}
}

SubStreamModel _sub(int index, String codec) => SubStreamModel(
  name: 's$index',
  id: '$index',
  title: 's$index',
  displayTitle: 's$index',
  language: 'eng',
  codec: codec,
  isDefault: false,
  isExternal: false,
  index: index,
);

/// The phone, its film and a television, on a virtual clock.
class _Evening {
  _Evening(this.sup, this.pieces);

  final Uint8List sup;
  final int pieces;
  int requests = 0;

  final _time = FakeAsync(initialTime: DateTime.utc(2026, 12, 24));
  late final SimWorld _world;
  late final SimMember _phone;
  late final PlaybackModel film;

  PgsSubtitles get shown => _phone.container.read(pgsSubtitlesProvider);
  MediaControlsWrapper get _controls => _phone.container.read(videoPlayerProvider);

  T _run<T>(T Function() body) =>
      _time.run((_) => http.runWithClient(body, () => MockClient.streaming((_, _) async => _answer())));

  http.StreamedResponse _answer() {
    requests++;
    Stream<List<int>> body() async* {
      for (var i = 0; i < pieces; i++) {
        yield const [0];
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      yield sup;
    }

    return http.StreamedResponse(body(), 200);
  }

  /// A stream let go of answers on the real event loop, which is let in
  /// between the steps.
  Future<void> go(Duration length) async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
      _time.elapse(length ~/ 20);
    }
  }

  Future<void> start(SharedPreferences prefs, SubStreamModel picture, SubStreamModel text) async {
    _run(() {
      _world = SimWorld(Random(1), prefs);
      _phone = SimMember(_world, 'phone', Link.lan, prefs);
      film = DirectPlaybackModel(
        item: _phone.firstEpisodes.first,
        media: const Media(url: 'sim://film'),
        queue: [_phone.firstEpisodes.first],
        mediaStreams: MediaStreamsModel(
          defaultAudioStreamIndex: -1,
          defaultSubStreamIndex: picture.index,
          versionStreams: [
            VersionStreamModel(
              name: 'main',
              index: 0,
              id: 'source',
              defaultAudioStreamIndex: -1,
              defaultSubStreamIndex: picture.index,
              videoStreams: const [],
              audioStreams: const [],
              subStreams: [picture, text],
            ),
          ],
        ),
      );
    });
    plays(film);
    await go(const Duration(seconds: 1));
    pick(picture);
    await go(const Duration(seconds: 1));
  }

  void plays(PlaybackModel? model) => _run(() => _phone.container.read(playBackModel.notifier).state = model);

  void pick(SubStreamModel sub) => _run(() => _controls.setSubtitleTrack(sub, film));

  Future<void> cast() async {
    _run(() => _controls.startCasting(_Tv()));
    await go(const Duration(seconds: 5));
    expect(_controls.isCasting, isTrue);
  }

  Future<void> back() async {
    _run(() => _controls.stopCasting());
    await go(const Duration(seconds: 5));
    expect(_controls.isCasting, isFalse);
  }

  void end() => _run(() {
    _world.server.close();
    _phone.container.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  MediaControlsWrapper.useSystemMediaSession = false;

  final sup = (SupWriter()
        ..simpleSet(1, x: 300, y: 950, width: 6, height: 2)
        ..clear(2))
      .bytes();
  final picture = _sub(4, 'pgssub');
  final text = _sub(5, 'subrip');
  late SharedPreferences prefs;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
  });
  setUp(() => backgroundWorkInline = true);
  tearDown(() {
    backgroundWorkInline = false;
    PgsSubtitlesNotifier.unwantedFor = const Duration(seconds: 5);
  });

  /// A film on this device with its picture subtitle picked, whose track
  /// comes in [pieces] seconds, a piece each.
  Future<void> evening(Future<void> Function(_Evening evening) script, {int pieces = 0}) async {
    final evening = _Evening(sup, pieces);
    await evening.start(prefs, picture, text);
    await script(evening);
    await evening.go(const Duration(minutes: 1));
    evening.end();
  }

  test('on, cast for minutes with memory short, and back: the subtitle is there, read once', () async {
    await evening((e) async {
      expect(e.shown.active, isTrue);
      await e.cast();
      await e.go(episodeLength ~/ 2);
      TestWidgetsFlutterBinding.instance.handleMemoryPressure();
      await e.back();
      expect(e.shown.active, isTrue);
      expect(e.shown.timeline!.sets, hasLength(1));
      expect(e.requests, 1);
    });
  });

  test('still being read when the cast starts: read on, and drawn once the film is back', () async {
    await evening((e) async {
      expect(e.shown.loading, isTrue);
      await e.cast();
      await e.go(const Duration(minutes: 1));
      await e.back();
      expect(e.shown.active, isTrue);
      expect(e.requests, 1);
    }, pieces: 30);
  });

  test('let go of on the television while it is read: the download goes on, for the way back', () async {
    PgsSubtitlesNotifier.unwantedFor = Duration.zero;
    await evening((e) async {
      await e.cast();
      e.pick(text);
      await e.go(const Duration(minutes: 1));
      expect(e.shown.key, isNull);
      await e.back();
      e.pick(picture);
      await e.go(const Duration(seconds: 1));
      expect(e.shown.active, isTrue);
      expect(e.requests, 1);
    }, pieces: 30);
  });

  test('nothing playing for a while during a cast is not the end of playback', () async {
    await evening((e) async {
      await e.cast();
      e.plays(null);
      await e.go(const Duration(minutes: 5));
      e.plays(e.film);
      await e.back();
      e.pick(picture);
      await e.go(const Duration(seconds: 1));
      expect(e.shown.active, isTrue);
      expect(e.requests, 1);
    });
  });

  test('a track dropped while memory was short is read again by itself when picked', () async {
    await evening((e) async {
      await e.cast();
      e.pick(text);
      await e.go(const Duration(seconds: 1));
      TestWidgetsFlutterBinding.instance.handleMemoryPressure();
      await e.back();
      e.pick(picture);
      await e.go(const Duration(seconds: 2));
      expect(e.shown.active, isTrue);
      expect(e.requests, 2);
    });
  });
}
