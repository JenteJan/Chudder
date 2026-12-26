// Live TV through a hole in the guide: the programme that ended is let go, and
// the server is not asked for the whole channel list again every second.

import 'dart:io';

import 'package:chopper/chopper.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/channel_model.dart';
import 'package:chudder/models/items/channel_program.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/tv_playback_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';

class _Service extends JellyService {
  _Service(Ref ref) : super(ref, JellyfinOpenApi.create());

  int channels = 0;
  int programs = 0;

  /// What the server was told is playing.
  final starts = <PlaybackStartInfo?>[];
  final progress = <PlaybackProgressInfo?>[];

  @override
  Future<Response> sessionsPlayingPost({required PlaybackStartInfo? body}) async {
    starts.add(body);
    return Response(http.Response('', 204), null);
  }

  @override
  Future<Response> sessionsPlayingProgressPost({required PlaybackProgressInfo? body}) async {
    progress.add(body);
    if (body?.isPaused == true) throw Exception('the server is away');
    return Response(http.Response('', 204), null);
  }

  /// What the guide has for the channel.
  List<BaseItemDto> guide = const [];

  Response<BaseItemDtoQueryResult> _ok(List<BaseItemDto> items) =>
      Response(http.Response('', 200), BaseItemDtoQueryResult(items: items));

  @override
  Future<Response<BaseItemDtoQueryResult>> liveTvChannelsGet({int? limit}) async {
    channels++;
    return _ok([const BaseItemDto(id: 'one', name: 'One', type: BaseItemKind.tvchannel)]);
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> liveTvChannelPrograms({
    required List<String> channelIds,
    DateTime? minStartDate,
    DateTime? maxStartDate,
    DateTime? minEndDate,
    DateTime? maxEndDate,
  }) async {
    programs++;
    return _ok(guide);
  }
}

class _Api extends JellyApi {
  @override
  JellyService build() => _Service(ref);
}

void main() {
  test('another app controlling this one sees the volume, and a pause', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        jellyApiProvider.overrideWith(_Api.new),
        sharedPreferencesProvider.overrideWithValue(prefs),
      ],
    );
    addTearDown(container.dispose);
    container.read(videoPlayerSettingsProvider.notifier).state = VideoPlayerSettingsModel(internalVolume: 40);
    container.listen(jellyApiProvider, (_, _) {});
    final service = container.read(jellyApiProvider) as _Service;
    final channel = ChannelModel.fromBaseDto(
      const BaseItemDto(id: 'one', name: 'One', type: BaseItemKind.tvchannel),
      null,
    );
    final model = TvPlaybackModel(channel: channel, item: channel);
    final ref = container.read(Provider<Ref>((ref) => ref));
    addTearDown(model.stopTracking);

    await model.playbackStarted(Duration.zero, ref);
    expect(service.starts.single?.volumeLevel, 40);
    await model.updatePlaybackPosition(const Duration(minutes: 1), true, ref);
    expect(service.progress.single?.isPaused, isFalse);
    expect(service.progress.single?.volumeLevel, 40);
    expect(service.progress.single?.itemId, service.starts.single?.itemId);
    expect(service.progress.single?.positionTicks, isNull, reason: 'a channel has no place to go on at');
    // A report that does not arrive stops nothing.
    await model.updatePlaybackPosition(const Duration(minutes: 1), false, ref);
    expect(service.progress.last?.isPaused, isTrue);
  });

  test('a hole in the guide is looked at once, and then now and again', () {
    fakeAsync((clock) {
      final container = ProviderContainer(overrides: [jellyApiProvider.overrideWith(_Api.new)]);
      container.listen(jellyApiProvider, (_, _) {});
      final service = container.read(jellyApiProvider) as _Service;
      final now = DateTime.now();
      final ended = ChannelProgram.fromBaseDto(
        BaseItemDto(
          id: 'ended',
          channelId: 'one',
          name: 'Ended',
          startDate: now.subtract(const Duration(hours: 1)),
          endDate: now.subtract(const Duration(seconds: 1)),
        ),
        null,
      );
      final channel = ChannelModel.fromBaseDto(
        const BaseItemDto(id: 'one', name: 'One', type: BaseItemKind.tvchannel),
        null,
      );
      final model = TvPlaybackModel(channel: channel, item: channel, currentProgram: ended);
      container.read(playBackModel.notifier).state = model;
      container.read(mediaPlaybackProvider.notifier).state = MediaPlaybackModel(playing: true);

      model.startTracking(container.read(Provider<Ref>((ref) => ref)));
      clock.elapse(const Duration(minutes: 1));
      expect((container.read(playBackModel) as TvPlaybackModel).playingProgram, isNull);
      expect(container.read(liveProgrammeProgressProvider), isNull);
      // The guide's own first load may be among them.
      final channels = service.channels;
      final programs = service.programs;
      expect(channels, lessThanOrEqualTo(2));
      expect(programs, lessThanOrEqualTo(2));

      clock.elapse(const Duration(minutes: 5));
      expect(service.programs, programs + 1, reason: 'something may have been added to the guide since');
      expect(service.channels, channels, reason: 'the channels are the ones of a moment ago');

      model.stopTracking();
      container.dispose();
      clock.flushMicrotasks();
    });
  });

  test('paused as a programme ends, the guide is asked once it plays again', () {
    fakeAsync((clock) {
      final container = ProviderContainer(overrides: [jellyApiProvider.overrideWith(_Api.new)]);
      container.listen(jellyApiProvider, (_, _) {});
      final service = container.read(jellyApiProvider) as _Service;
      final now = DateTime.now();
      service.guide = [
        BaseItemDto(
          id: 'ending',
          channelId: 'one',
          name: 'Ending',
          startDate: now.subtract(const Duration(hours: 1)),
          endDate: now.add(const Duration(milliseconds: 500)),
        ),
      ];
      final channel = ChannelModel.fromBaseDto(
        const BaseItemDto(id: 'one', name: 'One', type: BaseItemKind.tvchannel),
        null,
      );
      final model = TvPlaybackModel(channel: channel, item: channel);
      container.read(playBackModel.notifier).state = model;
      container.read(mediaPlaybackProvider.notifier).state = MediaPlaybackModel(playing: false);

      model.startTracking(container.read(Provider<Ref>((ref) => ref)));
      clock.flushMicrotasks();
      expect((container.read(playBackModel) as TvPlaybackModel).playingProgram?.id, 'ending');
      final channels = service.channels;
      final programs = service.programs;

      // The programmes go by the real clock, the timers by this test's.
      sleep(const Duration(milliseconds: 600));
      clock.elapse(const Duration(minutes: 1));
      expect(service.channels, channels);
      expect(service.programs, programs);

      container.read(mediaPlaybackProvider.notifier).state = MediaPlaybackModel(playing: true);
      clock.elapse(const Duration(seconds: 2));
      expect(service.programs, greaterThan(programs));

      model.stopTracking();
      container.dispose();
      clock.flushMicrotasks();
    });
  });
}
