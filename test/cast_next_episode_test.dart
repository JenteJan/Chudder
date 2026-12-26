// An episode that ends on the television is followed by the next one, which
// goes out once and with its own tracks: every load is a conversion the
// server begins.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/playback_queue_state.dart';
import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/cast/cast_media_link.dart';
import 'package:chudder/wrappers/players/cast/cast_media_player.dart';
import 'package:chudder/wrappers/players/cast/remote_stream.dart';

import 'helpers/fake_subtitle_player.dart';
import 'helpers/fake_subtitle_servers.dart';
import 'support/fake_cast_receiver.dart';
import 'support/fake_dlna_tv.dart' show FakeMediaServer;

class _Wrapper extends MediaControlsWrapper {
  _Wrapper({required super.ref, required this.television});
  final CastMediaPlayer television;

  @override
  Future<void> init() => setup(television);

  @override
  Future<void> dispose({bool releasePlayer = true}) async {}
}

class _Notifier extends VideoPlayerNotifier {
  _Notifier(super.ref, CastMediaPlayer television) {
    state = _Wrapper(ref: ref, television: television);
  }
}

/// Has the next episode ready; the rest is the app's.
class _Helper extends PlaybackModelHelper {
  _Helper({required super.ref, required this.next});
  final DirectPlaybackModel next;
  int asked = 0;

  @override
  Future<PlaybackModel?> loadNewVideo(ItemBaseModel newItem, {bool finishedCurrent = false}) async {
    asked++;
    await ref.read(videoPlayerProvider.notifier).loadPlaybackItem(next, Duration.zero);
    return next;
  }

  @override
  Future<void> completeWithFullItem(PlaybackModel model) async {}
}

final _ref = Provider<Ref>((ref) => ref);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMessageHandler(
    'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
    (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
  );
  MediaControlsWrapper.useSystemMediaSession = false;

  test('the next episode goes to the television once, with its own subtitle', () async {
    SharedPreferences.setMockInitialValues({});
    final videos = [
      for (final name in ['one', 'two'])
        FakeVideo.movie(itemId: name, title: name, folder: '/$name', baseName: name, embedded: const ['eng', 'dut']),
    ];
    final servers = FakeSubtitleServers(videos);
    final server = FakeMediaServer();
    await server.start();
    final receiver = FakeCastReceiver();
    final subtitles = <int?>[];
    const length = Duration(hours: 1);
    final television = CastMediaPlayer(
      MessageCastMediaLink(receiver),
      'TV',
      deviceHost: '127.0.0.1',
      streamBuilder:
          ({
            audioStreamIndex,
            subtitleStreamIndex,
            maxBitrate,
            startPosition,
            step = CastStreamStep.original,
            subtitlePicked = false,
          }) async {
            subtitles.add(subtitleStreamIndex);
            return RemoteStream(server.url('film.mkv'), transcoding: false, format: 'mkv/hevc');
          },
      onSessionEnded: () {},
      knownDuration: () => length,
    );
    late final _Helper helper;
    late final ProviderContainer container;
    DirectPlaybackModel playing(FakeVideo video, int subtitle) {
      final model = playingFrom(container.read(_ref), servers, video, null) as DirectPlaybackModel;
      return model.copyWith(
        mediaStreams: () =>
            model.mediaStreams?.copyWith(defaultSubStreamIndex: model.mediaStreams!.subStreams[subtitle].index),
      );
    }

    container = ProviderContainer(
      overrides: [
        ...servers.overrides(),
        sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
        videoPlayerProvider.overrideWith((ref) => _Notifier(ref, television)),
        playbackModelHelper.overrideWith((ref) => helper),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await television.dispose();
      await server.stop();
    });
    final two = playing(videos[1], 1);
    final one = playing(videos[0], 0);
    helper = _Helper(ref: container.read(_ref), next: two);
    final notifier = container.read(videoPlayerProvider.notifier);
    await notifier.init();

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(done(), isTrue);
    }

    await notifier.loadPlaybackItem(
      one.copyWith(playbackQueue: PlaybackQueueState.fromQueue([one.item, two.item], initialItemId: one.item.id)),
      length - const Duration(seconds: 3),
    );
    await until(() => television.lastState.playing && !television.lastState.buffering);
    expect(receiver.loads, hasLength(1));

    receiver.end('FINISHED');
    await until(() => receiver.loads.length > 1);
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(helper.asked, 1);
    expect(receiver.loads, hasLength(2));
    expect(subtitles, [one.mediaStreams!.defaultSubStreamIndex, two.mediaStreams!.defaultSubStreamIndex]);
    expect(subtitles.toSet(), hasLength(2));
    // A phone's player stands at 100 under the system's volume: sent with
    // every load, the television jumped to full at each next episode.
    expect(receiver.volumes, isEmpty, reason: 'the television keeps its own volume');

    await television.setVolume(1);
    expect(receiver.volumes, [0.01], reason: '1 of 100, not full');
  });
}
