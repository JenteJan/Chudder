// The player as the subtitle tests hold it: playing a video from
// [FakeSubtitleServers]' Jellyfin, with no native player behind it.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

import 'fake_subtitle_servers.dart';

/// The player without a native one behind it: it takes the track it is
/// given and counts how often it was told to forget the files it read.
class FakePlayerWrapper extends MediaControlsWrapper {
  FakePlayerWrapper({required super.ref});
  int forgotSubtitles = 0;

  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async => model?.index ?? -1;

  @override
  void forgetLoadedSubtitles() => forgotSubtitles++;
}

class FakePlayer extends VideoPlayerNotifier {
  FakePlayer(super.ref) {
    state = FakePlayerWrapper(ref: ref);
  }
}

/// Track switches stay in the player: no reload of the stream.
class _NoReload extends PlaybackModelHelper {
  const _NoReload({required super.ref});

  @override
  Future<void> shouldReload(PlaybackModel playbackModel, {bool isLocalTrackSwitch = false, bool playerHasPicks = false}) async {}
}

/// [video] playing from the fake Jellyfin, the subtitle at [path] on (none
/// when null).
PlaybackModel playingFrom(Ref ref, FakeSubtitleServers servers, FakeVideo video, String? path) {
  final streams = MediaStreamsModel.fromMediaStreamsList([servers.sourceOf(video)], ref, mediaSourceId: video.sourceId);
  final on = path == null ? null : streams.subStreams.firstWhere((s) => s.path == path).index;
  final mediaStreams = on == null ? streams : streams.copyWith(defaultSubStreamIndex: on);
  return DirectPlaybackModel(
    item: MovieModel(
      originalTitle: video.title,
      premiereDate: DateTime(2008),
      sortName: video.title,
      status: '',
      name: video.title,
      id: video.itemId,
      overview: const OverviewModel(),
      userData: const UserData(),
      parentId: null,
      playlistId: null,
      images: null,
      childCount: null,
      primaryRatio: null,
      parentImages: null,
      mediaStreams: mediaStreams,
      canDownload: null,
      canDelete: null,
    ),
    media: const Media(url: 'film'),
    mediaStreams: mediaStreams,
  );
}

/// What the player and Jellyfin need beside [servers]' own, with [path]
/// playing. [admin] false and [bazarrConnected] false: an account that
/// cannot change the server's subtitles.
Future<List<Override>> playerOverrides(
  FakeSubtitleServers servers,
  FakeVideo video,
  String path, {
  bool admin = true,
  bool bazarrConnected = true,
  VideoPlayerNotifier Function(Ref ref) player = FakePlayer.new,
}) async {
  SharedPreferences.setMockInitialValues({});
  return [
    ...servers.overrides(admin: admin, bazarrConnected: bazarrConnected),
    sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
    videoPlayerProvider.overrideWith(player),
    playbackModelHelper.overrideWith((ref) => _NoReload(ref: ref)),
    playBackModel.overrideWith((ref) => playingFrom(ref, servers, video, path)),
  ];
}
