// A subtitle that a cast device can only show drawn into the picture: when
// it is worth converting the film for, and what goes in its place.

import 'package:chopper/chopper.dart' as chopper;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/fake/fake_jellyfin_open_api.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/profiles/cast_subtitle_plan.dart';
import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/cast_subtitles_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/players/cast/airplay_receiver.dart';
import 'package:chudder/wrappers/players/cast/desktop/cast_mdns_discovery.dart';
import 'package:chudder/wrappers/players/cast/remote_stream.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import 'helpers/fake_subtitle_player.dart';
import 'helpers/fake_subtitle_servers.dart';

SubStreamModel _sub(int index, String codec, {String language = 'eng', String title = ''}) => SubStreamModel(
  name: title,
  id: '$index',
  title: title,
  displayTitle: '$language $title',
  language: language,
  codec: codec,
  isDefault: false,
  isExternal: false,
  index: index,
);

/// Hands out the file itself when asked for it and [converts] is off, and
/// writes down which subtitle it was to draw in.
class _Server extends FakeJellyfinOpenApi {
  bool converts = false;
  final List<int?> drawn = [];

  /// Whether each was to be drawn into the picture.
  final List<bool?> burned = [];

  @override
  Future<chopper.Response<PlaybackInfoResponse>> itemsItemIdPlaybackInfoPost({
    required String? itemId,
    String? userId,
    int? maxStreamingBitrate,
    int? startTimeTicks,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    int? maxAudioChannels,
    String? mediaSourceId,
    String? liveStreamId,
    bool? autoOpenLiveStream,
    bool? enableDirectPlay,
    bool? enableDirectStream,
    bool? enableTranscoding,
    bool? allowVideoStreamCopy,
    bool? allowAudioStreamCopy,
    required PlaybackInfoDto? body,
  }) async {
    drawn.add(body?.subtitleStreamIndex);
    burned.add(body?.alwaysBurnInSubtitleWhenTranscoding);
    final original = !converts && (body?.enableDirectPlay ?? false);
    final hls = body!.deviceProfile!.transcodingProfiles!.any((target) => target.protocol == MediaStreamProtocol.hls);
    final reason = converts
        ? 'VideoCodecNotSupported'
        : hls && !body.alwaysBurnInSubtitleWhenTranscoding!
        ? 'DirectPlayError'
        : 'SubtitleCodecNotSupported';
    return chopper.Response(
      http.Response('', 200),
      PlaybackInfoResponse(
        mediaSources: [
          MediaSourceInfo(
            id: 'film',
            container: 'mkv',
            supportsDirectPlay: original,
            supportsDirectStream: original,
            transcodingUrl: original ? null : '/videos/film/master.m3u8?TranscodeReasons=$reason',
          ),
        ],
      ),
    );
  }
}

class _Cast extends CastNotifier {
  _Cast(super.ref) {
    state = const CastState(status: CastConnectionStatus.connected, connectedDeviceName: 'TV');
  }
}

class _Player extends VideoPlayerNotifier {
  _Player(super.ref);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the text subtitle that says the same', () {
    final picked = _sub(3, 'PGSSUB');
    test('is in its language, and text', () {
      expect(textSubtitleLike(picked, [picked, _sub(4, 'subrip', language: 'dut'), _sub(5, 'subrip')])?.index, 5);
      expect(textSubtitleLike(picked, [picked, _sub(4, 'subrip', language: 'dut'), _sub(5, 'DVDSUB')]), isNull);
      expect(textSubtitleLike(_sub(3, 'PGSSUB', language: 'und'), [_sub(5, 'subrip', language: 'und')]), isNull);
    });

    test('is not the foreign lines only for the whole film, nor the other way round', () {
      final forced = _sub(5, 'subrip', title: 'Forced');
      expect(textSubtitleLike(picked, [forced]), isNull);
      expect(textSubtitleLike(_sub(3, 'PGSSUB', title: 'Forced'), [_sub(4, 'subrip'), forced]), forced);
      expect(textSubtitleLike(picked, [_sub(4, 'subrip', title: 'Commentary')]), isNull);
    });

    test('carries the sounds only where the picked one does, if there is a choice', () {
      final sdh = _sub(4, 'subrip', title: 'SDH');
      expect(textSubtitleLike(picked, [sdh, _sub(5, 'subrip')])?.index, 5);
      expect(textSubtitleLike(picked, [sdh]), sdh);
    });
  });

  test('image subtitles are drawn in, styled ones where the viewer says so', () {
    expect(_sub(3, 'PGSSUB').isDrawnIn(styled: false), isTrue);
    expect(_sub(3, 'subrip').isDrawnIn(styled: true), isFalse);
    expect(_sub(3, 'ass').isDrawnIn(styled: false), isFalse);
    expect(_sub(3, 'ass').isDrawnIn(styled: true), isTrue);
    expect(SubStreamModel.no().isDrawnIn(styled: true), isFalse);
  });

  group('casting a film', () {
    late _Server server;
    late ProviderContainer container;
    late RemoteStreamBuilder streams;
    late List<CastSubtitleQuestion> asked;
    CastSubtitleAnswer? answer;
    var found = const <AirPlayReceiver>[];
    var choosesSubtitle = true;

    final image = _sub(3, 'PGSSUB');
    final text = _sub(4, 'subrip');
    final styled = _sub(5, 'ass', language: 'jpn');

    Future<void> play(List<SubStreamModel> subs, int on) async {
      SharedPreferences.setMockInitialValues({});
      server = _Server();
      asked = [];
      answer = null;
      final film = FakeVideo.movie(itemId: 'film', title: 'Film', folder: '/films/Film', baseName: 'Film');
      final servers = FakeSubtitleServers([film]);
      container = ProviderContainer(
        overrides: [
          userProvider.overrideWith(() => FakeSignedIn(admin: true)),
          jellyApiProvider.overrideWith(() => FakeJellyApi(server)),
          serverUrlProvider.overrideWith((ref) => fakeJellyfinUrl),
          sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
          videoPlayerProvider.overrideWith(_Player.new),
          castProvider.overrideWith(_Cast.new),
          airPlayReceiversProvider.overrideWith((ref) => () async => found),
          airPlayTelevisionFirstProvider.overrideWith((ref) => choosesSubtitle),
          castSubtitleAskProvider.overrideWithValue((question) async {
            asked.add(question);
            return answer;
          }),
          playBackModel.overrideWith(
            (ref) => DirectPlaybackModel(
              item: playingFrom(ref, servers, film, null).item,
              media: null,
              mediaStreams: MediaStreamsModel(
                versionStreamIndex: 0,
                defaultSubStreamIndex: on,
                versionStreams: [
                  VersionStreamModel(
                    name: '',
                    index: 0,
                    id: 'film',
                    defaultAudioStreamIndex: null,
                    defaultSubStreamIndex: on,
                    videoStreams: const [],
                    audioStreams: const [],
                    subStreams: subs,
                  ),
                ],
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      streams = container
          .read(castProvider.notifier)
          .streamsFor(
            RemoteDevice.desktopChromecast(
              const CastDeviceInfo(id: 'tv', name: 'TV', host: '192.0.2.7', port: 8009, model: 'Chromecast HD'),
            ),
          );
    }

    int? shown() => container.read(playBackModel)?.mediaStreams?.defaultSubStreamIndex;
    void choose(CastSubtitleChoice choice) => container.read(clientSettingsProvider.notifier).setCastSubtitles(choice);

    test('with a text subtitle in the language: that one, the file as it is, nothing asked', () async {
      await play([image, text], 3);
      final stream = await streams(subtitleStreamIndex: 3);
      expect(stream!.transcoding, isFalse);
      expect(stream.subtitleStreamIndex, 4);
      expect(shown(), 4);
      expect(asked, isEmpty);
    });

    test('without one: the film starts as it is, and the viewer is asked', () async {
      await play([image], 3);
      final stream = await streams(subtitleStreamIndex: 3);
      expect(stream!.transcoding, isFalse);
      expect(stream.subtitleStreamIndex, -1);
      expect(asked.single.text, isNull);
      await pumpEventQueue();
      // No answer: off, and not asked again for the next episode.
      expect(shown(), -1);
      await streams(subtitleStreamIndex: 3);
      expect(asked, hasLength(1));
    });

    test('"show it" converts from then on, without another question', () async {
      await play([image], 3);
      answer = CastSubtitleAnswer.draw;
      await streams(subtitleStreamIndex: 3);
      await pumpEventQueue();
      server.drawn.clear();
      final stream = await streams(subtitleStreamIndex: 3);
      expect(stream!.transcoding, isTrue);
      expect(stream.subtitleStreamIndex, isNull);
      expect(server.drawn, everyElement(3));
      expect(asked, hasLength(1));
    });

    test('one picked by hand is never swapped unasked; the text one is offered', () async {
      await play([image, text], 4);
      final stream = await streams(subtitleStreamIndex: 3, subtitlePicked: true);
      expect(stream!.subtitleStreamIndex, -1);
      expect(asked.single.text?.index, 4);
    });

    test('a film converted anyway gets it drawn in: it costs nothing more', () async {
      await play([image, text], 3);
      server.converts = true;
      final stream = await streams(subtitleStreamIndex: 3);
      expect(stream!.transcoding, isTrue);
      expect(stream.subtitleStreamIndex, isNull);
      expect(server.drawn.last, 3);
      expect(asked, isEmpty);
    });

    test('"always show" draws it in, and asks the server once', () async {
      await play([image, text], 3);
      choose(CastSubtitleChoice.alwaysShow);
      final stream = await streams(subtitleStreamIndex: 3);
      expect(stream!.transcoding, isTrue);
      expect(server.drawn.first, 3);
      expect(asked, isEmpty);
    });

    test('"ask me" asks although there is a text one', () async {
      await play([image, text], 3);
      choose(CastSubtitleChoice.ask);
      await streams(subtitleStreamIndex: 3);
      expect(asked.single.text?.index, 4);
    });

    test('a text subtitle leaves the file alone; a styled one until its look is kept', () async {
      await play([text, styled], 5);
      expect((await streams(subtitleStreamIndex: 4))!.transcoding, isFalse);
      expect((await streams(subtitleStreamIndex: 5))!.transcoding, isFalse);
      container.read(clientSettingsProvider.notifier).setCastStyledSubtitles(true);
      expect((await streams(subtitleStreamIndex: 5))!.transcoding, isTrue);
      expect(server.drawn.last, 5);
      expect(asked, isEmpty);
    });

    group('over AirPlay', () {
      const lg = AirPlayReceiver(manufacturer: 'LG Electronics', model: '43UP77006LB');
      const roku = AirPlayReceiver(manufacturer: 'Roku', model: '3810X');

      Future<RemoteStreamBuilder> airplay({List<AirPlayReceiver> on = const [lg], bool chooses = true}) async {
        final wasOn = found;
        found = on;
        choosesSubtitle = chooses;
        // Another player and another network: a cast of its own.
        if (wasOn != on) container.invalidate(castProvider);
        container.invalidate(airPlayTelevisionFirstProvider);
        return container.read(castProvider.notifier).airplayStreams(RemoteDevice.airplay());
      }

      test('a text subtitle goes in the playlist, a styled one too', () async {
        await play([text, styled], 4);
        final streams = await airplay();
        for (final (place, index) in [4, 5].indexed) {
          expect((await streams(subtitleStreamIndex: index))!.playlistSubtitle, place);
          expect((server.drawn.last, server.burned.last), (index, false));
        }
        expect((await streams(subtitleStreamIndex: -1))!.playlistSubtitle, isNull);
        expect(server.drawn.last, -1);
        expect(container.read(castProvider.notifier).subtitleConvertsPicture(text), isFalse);
      });

      test('it is drawn in as the last resort, for a Roku, and where it cannot be turned on', () async {
        await play([text], 4);
        for (final (on, chooses, step) in [
          (const [lg], true, CastStreamStep.safe),
          (const [lg, roku], true, CastStreamStep.original),
          (const [lg], false, CastStreamStep.original),
        ]) {
          final streams = await airplay(on: on, chooses: chooses);
          expect((await streams(subtitleStreamIndex: 4, step: step))!.playlistSubtitle, isNull);
          expect((server.drawn.last, server.burned.last), (4, true));
        }
      });

      test('an image one makes way for the text one, in the playlist', () async {
        await play([image, text], 3);
        final stream = await (await airplay())(subtitleStreamIndex: 3);
        expect(stream!.subtitleStreamIndex, 4);
        expect(stream.playlistSubtitle, 0, reason: 'the image one is not in the playlist');
        expect((server.drawn.last, server.burned.last), (4, false));
      });
    });
  });
}
