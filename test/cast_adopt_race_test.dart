// Connected to a device with nothing playing here, the app picks up what the
// device already plays. Something started from the app while that is still
// being looked up - "Play on…" playing its own item there - wins: the old
// item does not come back over it.

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import 'syncplay_sim/sim_world.dart';

/// A device that plays [playing], and takes [answerAfter] to say so.
class _Tv extends SimPlayer implements ServerItemPlayer {
  _Tv(this.playing, this.answerAfter) : super(Random(2));

  final String playing;
  final Duration answerAfter;

  @override
  Future<void> Function(String itemId)? onReceiverChangedItem;

  @override
  Future<void> Function()? onQueueOutdated;

  @override
  void updateUpcoming(List<Map<String, dynamic>> upcoming) => told = [for (final item in upcoming) item['Id']];

  List<Object?>? told;

  @override
  final reportedTracks = ReportedTracks();

  @override
  void updateItem({
    required Map<String, dynamic> itemStub,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    int? maxBitrate,
    ImageProvider? image,
    List<Map<String, dynamic>> upcoming = const [],
  }) {}

  @override
  void checkReceiverTracks() {}

  @override
  Future<String?> waitForNowPlayingItem(Duration timeout) async {
    await Future<void>.delayed(answerAfter);
    return playing;
  }

  @override
  String get deviceName => 'TV';

  @override
  bool get reportsOwnProgress => true;

  @override
  int? get remoteVolumeLevel => null;

  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => ValueNotifier(RemoteVolumeControl.unknown);

  @override
  bool get canLeavePlaying => true;

  @override
  bool? get transcoding => null;

  @override
  Future<void> leave() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  MediaControlsWrapper.useSystemMediaSession = false;

  late SharedPreferences prefs;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
  });

  void phone(void Function(FakeAsync async, SimMember phone, CastNotifier cast) body) {
    FakeAsync(initialTime: DateTime.utc(2026, 12, 17, 20)).run((async) {
      final world = SimWorld(Random(1), prefs);
      final member = SimMember(world, 'phone', Link.lan, prefs);
      async.elapse(const Duration(milliseconds: 100));
      body(async, member, member.container.read(castProvider.notifier));
      world.server.close();
    });
  }

  test('nothing started meanwhile: what the device plays is picked up', () {
    phone((async, m, cast) {
      bool? playing;
      unawaited(cast.adoptRemotePlayback(_Tv('ep0', const Duration(seconds: 1))).then((value) => playing = value));
      async.elapse(const Duration(seconds: 5));
      expect(playing, isTrue);
      expect(m.model?.item.id, 'ep0');
    });
  });

  test('a queue changed here is told to the device, and followed when that goes on by the old one', () {
    phone((async, m, cast) {
      final tv = _Tv('ep0', const Duration(seconds: 1));
      m.container.read(playBackModel.notifier).state = m.lonelyModel(m.firstEpisodes.first);
      unawaited(cast.takeOver(tv, kind: RemoteDeviceKind.chromecast, id: 'tv', name: 'TV'));
      async.elapse(const Duration(seconds: 5));
      final [first, second, third, ...] = m.firstEpisodes;
      final player = m.container.read(videoPlayerProvider.notifier);
      player.adoptQueue([first, third], forItemId: 'ep0', replace: true);
      expect(tv.told, [third.id]);
      unawaited(player.playNextInQueue([m.firstEpisodes[4]]));
      async.flushMicrotasks();
      expect(tv.told, [m.firstEpisodes[4].id, third.id], reason: 'changed by hand');

      // Begun with the first two of a list, of which the rest came in since.
      final growing = Object();
      final short = m.model!.playbackQueue.copyWith(queue: [first, second], nextUpQueue: const [], growing: growing);
      m.container.read(playBackModel.notifier).update((model) => model!.updatePlaybackQueue(short));
      player.completeQueue([first, second, third], growing: growing, started: {first.id, second.id});
      expect(tv.told, [second.id, third.id], reason: 'the rest came in');

      player.adoptQueue([first, third], forItemId: 'ep0', replace: true);
      unawaited(tv.onQueueOutdated!());
      async.elapse(const Duration(seconds: 10));
      expect(m.model?.item.id, third.id);

      // Nothing after it any more: it stops there.
      player.adoptQueue([third], forItemId: third.id, replace: true);
      expect(tv.told, isEmpty);
      unawaited(tv.onQueueOutdated!());
      async.elapse(const Duration(seconds: 10));
      expect(m.model, isNull);
    });
  });

  test('a play started while the device is still being asked stays', () {
    phone((async, m, cast) {
      bool? playing;
      unawaited(cast.adoptRemotePlayback(_Tv('ep0', const Duration(seconds: 1))).then((value) => playing = value));
      async.elapse(const Duration(milliseconds: 300));
      // "Play on…" plays its own item there.
      final mine = m.lonelyModel(m.firstEpisodes[3]);
      m.container.read(playBackModel.notifier).state = mine;
      async.elapse(const Duration(seconds: 5));
      expect(playing, isTrue);
      expect(m.model, same(mine), reason: 'the old item did not come back over it');
    });
  });

  test('a play started while the item is being fetched stays too', () {
    phone((async, m, cast) {
      unawaited(cast.adoptRemotePlayback(_Tv('ep0', Duration.zero)));
      // The answer is in; the item and its playback are on their way.
      async.flushMicrotasks();
      final mine = m.lonelyModel(m.firstEpisodes[3]);
      m.container.read(playBackModel.notifier).state = mine;
      async.elapse(const Duration(seconds: 5));
      expect(m.model, same(mine));
    });
  });
}
