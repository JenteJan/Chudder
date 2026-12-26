// Switching to a text track inside a playing film: by the server's copy of
// it, which mpv reads next to the film, not by the track itself, for which
// mpv throws its buffer away and the film stands still.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';
import 'package:chudder/wrappers/players/mpv_file_opening.dart';
import 'package:chudder/wrappers/players/subtitle_server_copy.dart';

import 'helpers/fake_subtitle_player.dart';

SubStreamModel _sub({int index = 3, String codec = 'subrip', bool external = false}) => SubStreamModel(
  name: '',
  id: '$index',
  title: '',
  displayTitle: 'Spanish - SUBRIP',
  language: 'spa',
  codec: codec,
  isDefault: false,
  isExternal: external,
  index: index,
);

void main() {
  group('the pick', () {
    late List<String> did;
    late Map<String, String?> properties;
    late bool overtaken;
    setUp(() {
      did = [];
      properties = {'sid': '1', 'demuxer-start-time': '0.000000'};
      overtaken = false;
    });

    Future<SubtitleCopyPick> pick({
      String? address = 'http://server/3.srt',
      bool started = true,
      Future<String?> Function()? load,
    }) => pickSubtitleServerCopy(
      address: address,
      started: started,
      trackId: '2',
      property: (name) async => properties[name],
      load: (address) {
        did.add('load $address');
        return load?.call() ?? Future.value('7');
      },
      select: (id) async => did.add('sid=$id'),
      overtaken: () => overtaken,
      patience: const Duration(milliseconds: 30),
    );

    test('a playing film gets the copy', () async {
      expect(await pick(), SubtitleCopyPick.selected);
      expect(did, ['load http://server/3.srt', 'sid=7']);
    });

    test('a film that starts opens on its own track', () async {
      expect(await pick(started: false), SubtitleCopyPick.notUsed);
      expect(did, isEmpty);
    });

    test('nothing is fetched without an address or for the track that is on', () async {
      expect(await pick(address: null), SubtitleCopyPick.notUsed);
      properties['sid'] = '2';
      expect(await pick(), SubtitleCopyPick.notUsed);
      expect(did, isEmpty);
    });

    test('a film whose times do not start at zero keeps its own track', () async {
      properties['demuxer-start-time'] = '1.400000';
      expect(await pick(), SubtitleCopyPick.notUsed);
      properties['demuxer-start-time'] = null;
      expect(await pick(), SubtitleCopyPick.notUsed);
      expect(did, isEmpty);
    });

    test('a copy the server does not give, or gives late, leaves the track in the film', () async {
      expect(await pick(load: () async => null), SubtitleCopyPick.notUsed);
      final late = Completer<String>();
      expect(await pick(load: () => late.future), SubtitleCopyPick.notUsed);
      late.complete('7');
      await pumpEventQueue();
      expect(did.where((step) => step.startsWith('sid')), isEmpty, reason: 'in too late, it is not switched to');
    });

    test('a later pick wins', () async {
      expect(
        await pick(
          load: () async {
            overtaken = true;
            return '7';
          },
        ),
        SubtitleCopyPick.overtaken,
      );
      expect(did, ['load http://server/3.srt']);
    });
  });

  test('a film has started once its picture is out, and not when the next is opened', () {
    final timing = MpvOpenTiming()..begin();
    expect(timing.started, isFalse);
    timing.fileLoaded();
    expect(timing.started, isFalse);
    timing.playbackRestarted();
    expect(timing.started, isTrue);
    timing.playbackRestarted();
    expect(timing.started, isTrue);
    timing.begin();
    expect(timing.started, isFalse);
  });

  group('which tracks have a copy', () {
    late ProviderContainer container;
    late MediaControlsWrapper player;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          videoPlayerProvider.overrideWith(FakePlayer.new),
          serverUrlProvider.overrideWith((ref) => 'http://server'),
        ],
      );
      addTearDown(container.dispose);
      player = container.read(videoPlayerProvider);
    });

    const film = ItemBaseModel(
      name: 'Film',
      id: 'film',
      overview: OverviewModel(),
      parentId: null,
      playlistId: null,
      images: null,
      childCount: null,
      primaryRatio: null,
      userData: UserData(),
      canDelete: null,
      canDownload: null,
      jellyType: null,
    );
    DirectPlaybackModel direct([String url = 'http://server/Videos/film/stream']) => DirectPlaybackModel(
      item: film,
      media: Media(url: url),
    );

    test('a plain text track inside a film from the server', () {
      final address = Uri.parse(player.subtitleCopyAddress(direct(), _sub())!);
      expect(address.path, '/Videos/film/film/Subtitles/3/0/Stream.srt');
      expect(player.subtitleCopyAddress(direct(), _sub(codec: 'mov_text')), isNotNull);
    });

    test('not a styled or a picture track, a file next to the film, or off', () {
      for (final sub in [_sub(codec: 'ass'), _sub(codec: 'PGSSUB'), _sub(external: true), SubStreamModel.no()]) {
        expect(player.subtitleCopyAddress(direct(), sub), isNull, reason: '${sub.codec} ${sub.index}');
      }
    });

    test('not for a film on this device or one the server converts', () {
      expect(player.subtitleCopyAddress(direct(r'D:\films\film.mkv'), _sub()), isNull);
      expect(
        player.subtitleCopyAddress(
          TranscodePlaybackModel(
            item: film,
            playbackInfo: null,
            media: const Media(url: 'http://server/master.m3u8'),
          ),
          _sub(),
        ),
        isNull,
      );
    });

    test('the film player is told where', () async {
      final mpv = _Mpv();
      await player.setup(mpv).catchError((_) {});
      expect(mpv.subtitleCopyAddress?.call(direct(), _sub()), contains('/Subtitles/3/0/Stream.srt'));
    });
  });
}

/// The film player, without starting the native one.
class _Mpv extends LibMPV {
  @override
  Future<void> init(VideoPlayerSettingsModel settings) async => throw StateError('no native player here');
}
