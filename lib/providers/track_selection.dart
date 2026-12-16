import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/subtitles/local_subtitles_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

/// Switches what plays to [audio]: the player's track, the playback's model,
/// and the stream from the server where that has to change. Local-only in a
/// SyncPlay group, so the group is not paused for a track change.
///
/// The one way to switch audio, for the player's picker, the system's media
/// controls and remote control alike.
Future<void> selectAudioTrack(ProviderReader read, AudioStreamModel audio) =>
    _switchTrack(read, (model, player) => model.setAudio(audio, player), reload: true);

/// Switches what plays to [subtitle], as [selectAudioTrack] does audio. A file
/// on this device is the player's alone: there is nothing for the server to
/// set up, and asking it could start a transcode.
Future<void> selectSubtitleTrack(ProviderReader read, SubStreamModel subtitle) =>
    _switchTrack(read, (model, player) => model.setSubtitle(subtitle, player), reload: !subtitle.isLocalFile);

Future<void> _switchTrack(
  ProviderReader read,
  Future<PlaybackModel?>? Function(PlaybackModel model, MediaControlsWrapper player) change, {
  required bool reload,
}) async {
  final playbackModel = read(playBackModel);
  if (playbackModel == null) return;
  final player = read(videoPlayerProvider);

  Future<void> doSwitch() async {
    final newModel = await change(playbackModel, player);
    read(playBackModel.notifier).update((state) => newModel);
    if (newModel != null && reload) {
      await read(playbackModelHelper).shouldReload(newModel, isLocalTrackSwitch: true);
    }
  }

  if (read(isSyncPlayActiveProvider)) {
    await read(syncPlayProvider.notifier).runLocalOnly(doSwitch);
  } else {
    await doSwitch();
  }
}

/// The audio track of what plays with the server's [index], if there is one.
AudioStreamModel? audioTrackWithIndex(ProviderReader read, int index) =>
    read(playBackModel)?.audioStreams?.where((stream) => stream.index == index).firstOrNull;

/// The subtitle of what plays with the server's [index] (-1: none), if there
/// is one.
SubStreamModel? subtitleTrackWithIndex(ProviderReader read, int index) =>
    read(playBackModel)?.subStreams?.where((stream) => stream.index == index).firstOrNull;
