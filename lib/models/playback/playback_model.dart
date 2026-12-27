import 'dart:async';
import 'dart:developer';
import 'dart:math' show max;

import 'package:background_downloader/background_downloader.dart';
import 'package:chopper/chopper.dart';
import 'package:collection/collection.dart';
import 'package:chudder/providers/subtitles/local_subtitles_provider.dart';
import 'package:chudder/providers/settings/language_preferences_provider.dart';
import 'package:chudder/util/language_preference_selection.dart';
import 'package:chudder/jellyfin/enum_models.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/channel_model.dart';
import 'package:chudder/models/items/chapters_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_segments_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/season_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/models/items/trick_play_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/local_playback_model.dart';
import 'package:chudder/models/playback/next_item_prepare.dart';
import 'package:chudder/models/playback/offline_playback_model.dart';
import 'package:chudder/models/playback/playback_options_dialogue.dart';
import 'package:chudder/models/playback/playback_queue_source.dart';
import 'package:chudder/models/playback/playback_queue_state.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/models/playback/tv_playback_model.dart';
import 'package:chudder/models/playback/original_playback.dart';
import 'package:chudder/models/playback/playback_recovery.dart';
export 'playback_queue_source.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/models/syncplay/syncplay_models.dart';
import 'package:chudder/models/video_stream_model.dart';
import 'package:chudder/profiles/default_profile.dart';
import 'package:chudder/profiles/web_profile.dart' show withPictureSubtitlesDrawnIn;
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/subtitles/pgs_subtitles_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/bitrate_helper.dart';
import 'package:chudder/util/duration_extensions.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/map_bool_helper.dart';
import 'package:chudder/util/recent_cache.dart';
import 'package:chudder/util/streams_selection.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:flutter/material.dart' hide ConnectionState, RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

class Media {
  final String url;

  const Media({
    required this.url,
  });
}

extension PlaybackModelExtension on PlaybackModel? {
  SubStreamModel? get defaultSubStream {
    final streams = this?.subStreams;
    if (streams == null) return null;
    return streams.firstWhereOrNull((element) => element.index == this?.mediaStreams?.defaultSubStreamIndex) ??
        SubStreamModel.no();
  }

  /// The track the player should play. An index that matches nothing falls
  /// back to the first real track rather than to [AudioStreamModel.no], which
  /// the players read as an instruction to turn the audio off - a film nobody
  /// muted played silent because its default index had gone missing.
  AudioStreamModel? get defaultAudioStream {
    final streams = this?.audioStreams;
    if (streams == null) return null;
    final off = AudioStreamModel.no().index;
    return streams.firstWhereOrNull((element) => element.index == this?.mediaStreams?.defaultAudioStreamIndex) ??
        streams.firstWhereOrNull((element) => element.index != off) ??
        AudioStreamModel.no();
  }

  String? label(BuildContext context) => switch (this) {
        DirectPlaybackModel _ => PlaybackType.directStream.name(context),
        TranscodePlaybackModel _ => PlaybackType.transcode.name(context),
        LocalPlaybackModel _ => context.localized.localFilesPlaybackLabel,
        OfflinePlaybackModel _ => PlaybackType.offline.name(context),
        TvPlaybackModel _ => PlaybackType.tv.name(context),
        _ => context.localized.unknown,
      };

  /// [label], except while casting to a device this app builds the stream
  /// for: the model is the one made for playing here, and said "Direct" over
  /// a television that was being sent a transcode.
  String? labelWhileCasting(BuildContext context, bool? castTranscoding) => switch (castTranscoding) {
        true => PlaybackType.transcode.name(context),
        false => PlaybackType.directStream.name(context),
        null => label(context),
      };
}

class PlaybackModel {
  final ItemBaseModel item;
  final Media? media;
  final PlaybackQueueState playbackQueue;
  List<ItemBaseModel> get queue => playbackQueue.queue;
  List<ItemBaseModel> get nextUpQueue => playbackQueue.nextUpQueue;
  final PlaybackQueueSource? queueSource;
  final MediaSegmentsModel? mediaSegments;
  final PlaybackInfoResponse? playbackInfo;

  Map<Bitrate, bool> bitRateOptions;

  List<Chapter>? chapters = [];
  TrickPlayModel? trickPlay;

  Future<PlaybackModel?> updatePlaybackPosition(Duration position, bool isPlaying, Ref ref) =>
      throw UnimplementedError();

  Future<PlaybackModel?> playbackStarted(Duration position, Ref ref) => throw UnimplementedError();

  Future<PlaybackModel?> playbackStopped(Duration position, Duration? totalDuration, Ref ref) =>
      throw UnimplementedError();

  void dispose() {}

  final MediaStreamsModel? mediaStreams;

  /// The streams of the version being played. The item's own are those of
  /// the version its page opened on, so a film started in another version
  /// had the player's tag and info naming the first one ("SDR HD" for 4K).
  MediaStreamsModel? get playingStreams => mediaStreams ?? item.streamModel;

  /// The version being played, as the server knows it: what the reports, the
  /// subtitle routes and the cast receivers name as the media source. An item
  /// with one version has it under its own id.
  String get mediaSourceId => mediaStreams?.currentVersionStream?.id ?? item.id;

  /// The start report for a stream from the server. [position] is where the
  /// playback starts, and the start time is the wall clock, the way the web
  /// client sends it: the position used to go in the start time, so the
  /// server had the session at 0 until the first progress report.
  ///
  /// [volume] (0-100) is the volume the person has here: another app
  /// controlling this one shows it on its slider.
  PlaybackStartInfo startReport(Duration position, PlayMethod playMethod, {DateTime? now, int volume = 100}) =>
      PlaybackStartInfo(
        canSeek: true,
        itemId: item.id,
        mediaSourceId: mediaSourceId,
        playSessionId: playbackInfo?.playSessionId,
        subtitleStreamIndex: serverSubtitleIndex(mediaStreams?.defaultSubStreamIndex),
        audioStreamIndex: mediaStreams?.defaultAudioStreamIndex,
        volumeLevel: volume,
        positionTicks: position.toRuntimeTicks,
        playbackStartTimeTicks: (now ?? DateTime.now()).millisecondsSinceEpoch * 10000,
        playMethod: playMethod,
        isMuted: volume == 0,
        isPaused: false,
        repeatMode: RepeatMode.repeatall,
      );

  /// The progress report for a stream from the server, with the tracks this
  /// playback has now rather than the ones the item was opened with.
  PlaybackProgressInfo progressReport(Duration position, bool isPlaying, PlayMethod playMethod, {int volume = 100}) =>
      PlaybackProgressInfo(
        canSeek: true,
        itemId: item.id,
        mediaSourceId: mediaSourceId,
        playSessionId: playbackInfo?.playSessionId,
        subtitleStreamIndex: serverSubtitleIndex(mediaStreams?.defaultSubStreamIndex),
        audioStreamIndex: mediaStreams?.defaultAudioStreamIndex,
        volumeLevel: volume,
        playMethod: playMethod,
        isPaused: !isPlaying,
        isMuted: volume == 0,
        positionTicks: position.toRuntimeTicks,
        repeatMode: RepeatMode.repeatall,
      );

  /// The stop report for a stream from the server, at [position] as
  /// [resolvedStopPosition] makes it.
  PlaybackStopInfo stopReport(Duration position, Duration? totalDuration) => PlaybackStopInfo(
        itemId: item.id,
        mediaSourceId: mediaSourceId,
        playSessionId: playbackInfo?.playSessionId,
        positionTicks: resolvedStopPosition(position, totalDuration).toRuntimeTicks,
      );

  List<SubStreamModel>? get subStreams => throw UnimplementedError();

  List<AudioStreamModel>? get audioStreams => throw UnimplementedError();

  bool get isAudioPlayback => item is AudioModel || item.type == FladderItemType.audio;

  /// The position to report a stop at. Music, and a video left in its closing
  /// credits, are reported at their end: the server then marks them played by
  /// its own rule instead of keeping the last minutes as something to resume.
  Duration resolvedStopPosition(Duration position, Duration? totalDuration) {
    final duration = totalDuration ?? item.overview.runTime;
    if (isAudioPlayback) return duration ?? position;
    if (duration != null && (mediaSegments?.creditsReached(position, duration) ?? false)) return duration;
    return position;
  }

  Future<Duration> resolvedStartPosition([Duration? requestedStartPosition]) async {
    if (isAudioPlayback) return Duration.zero;
    return requestedStartPosition ?? await startDuration() ?? Duration.zero;
  }

  Future<Duration>? startDuration() async => isAudioPlayback ? Duration.zero : item.userData.playBackPosition;

  PlaybackModel? updateUserData(UserData userData) => throw UnimplementedError();

  Future<PlaybackModel>? setSubtitle(SubStreamModel? model, MediaControlsWrapper player) => throw UnimplementedError();

  /// Optimistically drop a deleted external subtitle from the local model.
  /// Subclasses with media streams override; the base is a no-op.
  PlaybackModel removeSubtitle(int index) => this;

  /// Swap in a freshly listed set of subtitle streams for the current
  /// version, optionally moving the selection to [selectedIndex] - the same
  /// file under the number the server gave it this time. Subclasses with
  /// media streams override; the base is a no-op.
  PlaybackModel replaceSubtitles(List<SubStreamModel> subStreams, {int? selectedIndex}) => this;

  Future<PlaybackModel>? setAudio(AudioStreamModel? model, MediaControlsWrapper player) => throw UnimplementedError();

  Future<PlaybackModel>? setQualityOption(Map<Bitrate, bool> map) => throw UnimplementedError();

  PlaybackModel updatePlaybackQueue(PlaybackQueueState newQueue) => throw UnimplementedError();

  ItemBaseModel? get nextVideo => playbackQueue.nextItem(item.id);
  ItemBaseModel? get previousVideo => playbackQueue.previousItem(item.id);

  PlaybackModel copyWith() => throw UnimplementedError();

  PlaybackModel({
    required this.playbackInfo,
    this.mediaStreams,
    required this.item,
    required this.media,
    List<ItemBaseModel> queue = const [],
    PlaybackQueueState? playbackQueue,
    this.queueSource,
    this.bitRateOptions = const {},
    this.mediaSegments,
    this.chapters,
    this.trickPlay,
  }) : playbackQueue = playbackQueue ??
            PlaybackQueueState.fromQueue(
              queue,
              initialItemId: item.id,
            );
}

/// [playing] in a newer list of the same film's subtitles: by its file, else
/// its name, and by what it was called where the server lists no path.
SubStreamModel? sameSubtitleFile(SubStreamModel? playing, List<SubStreamModel> fresh) {
  if (playing == null || playing.index < 0) return null;
  final path = playing.path ?? '';
  return (path.isEmpty ? null : fresh.firstWhereOrNull((sub) => sub.path == path && sub.isExternal)) ??
      (playing.fileName.isEmpty ? null : fresh.firstWhereOrNull((sub) => sub.fileName == playing.fileName)) ??
      fresh.firstWhereOrNull((sub) => sub.isExternal == playing.isExternal && sub.displayTitle == playing.displayTitle);
}

final playbackModelHelper = Provider<PlaybackModelHelper>((ref) {
  return PlaybackModelHelper(ref: ref);
});

/// The last few shows' episode lists, briefly. Starting an episode in a
/// group asks for the show's queue twice within a second - once to set the
/// group's queue and once to build the playback model - and each was a fetch
/// of every episode of the show.
final _queueCache = RecentCache<String, ({DateTime at, List<ItemBaseModel> queue})>(5);

/// The next item's playback, set up near the end of the one playing. See
/// [PlaybackModelHelper.prepareNext].
PreparedNextItem<PlaybackModel>? _preparedNext;

/// The full item a model was built ahead of, still on its way. See
/// [PlaybackModelHelper.completeWithFullItem].
final Expando<Future<ItemBaseModel?>> _pendingFullItem = Expando('pendingFullItem');

/// Whether a play can be set up from the item it was started with while the
/// full item is still being fetched: the item must already carry its media
/// sources, which is what the stream choice is made from anyway. Everything
/// else in the full item - chapters, trickplay, the rest of its details - is
/// only looked at once the player is up, and arrives a moment later.
///
/// Not for a show or a season (the episode to play is not known yet), audio
/// and live TV (their own paths), a playback-type choice or a downloaded copy
/// (the user is asked first), the native player (it is handed the chapters
/// and trickplay once, when it opens), or while casting (the receiver is
/// given the item when it loads).
bool canStartAheadOfFullItem({
  required ItemBaseModel item,
  required bool showPlaybackOptions,
  required PlaybackType? forcedPlaybackType,
  required bool isSynced,
  required bool nativePlayer,
  required bool casting,
}) {
  if (item is SeriesModel || item is SeasonModel || item is AudioModel || item is ChannelModel) return false;
  if (showPlaybackOptions || forcedPlaybackType != null || isSynced || nativePlayer || casting) return false;
  return item.streamModel?.versionStreams.isNotEmpty == true;
}

/// [model] with what only the full item has: its details, chapters and
/// trickplay. The stream choice, queue and the user data the play started
/// from are kept. Null for a model this does not apply to.
PlaybackModel? mergeFullItem(PlaybackModel model, ItemBaseModel fullItem, {TrickPlayModel? trickPlay}) {
  if (model.item.id != fullItem.id) return null;
  final item = fullItem.copyWith(userData: model.item.userData);
  final chapters = model.chapters?.isNotEmpty == true ? model.chapters : (fullItem.overview.chapters ?? []);
  final mergedTrickPlay = model.trickPlay ?? trickPlay;
  return switch (model) {
    DirectPlaybackModel m => m.copyWith(item: item, chapters: () => chapters, trickPlay: () => mergedTrickPlay),
    TranscodePlaybackModel m => m.copyWith(item: item, chapters: () => chapters, trickPlay: () => mergedTrickPlay),
    _ => null,
  };
}

class PlaybackModelHelper {
  const PlaybackModelHelper({required this.ref});

  final Ref ref;

  JellyService get api => ref.read(jellyApiProvider);

  Future<void> _ensureLocalTrackSwitchAutoplay() async {
    // Poll for up to ~3 seconds, calling play() on every iteration the
    // player isn't already playing and isn't buffering. media-kit on web
    // sometimes drops the first one or two play() calls after a track
    // change or transcode reload (the underlying media isn't fully
    // ready yet, or the player is mid-transition). One-shot retries
    // weren't enough; this keeps re-issuing play until the state
    // stream confirms playing=true or we time out.
    for (var attempt = 0; attempt < 12; attempt++) {
      final playbackState = ref.read(mediaPlaybackProvider);
      if (playbackState.playing) {
        return;
      }
      if (!playbackState.buffering) {
        await ref.read(videoPlayerProvider).play();
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  /// Sets up the playback of the item after [current] ahead of its turn, so
  /// going on to it does not first wait on the server: the full item, the
  /// playback info, skip markers and trickplay are asked for now, and a
  /// direct play's stream is opened ahead by mpv (see [LibMPV.preopenNext]).
  /// Called near the end of [current] (see [nextItemIsDue]); a second call
  /// for the same next item does nothing.
  ///
  /// Not in a group, whose next item is the server's to name (see
  /// [SyncPlayController.prepareNext]); not
  /// offline or for a file on the device, which go their own ways; and a
  /// transcode's stream is not opened ahead - that would set the server
  /// converting a film nobody may watch.
  void prepareNext(PlaybackModel current) {
    if (ref.read(isSyncPlayActiveProvider) || ref.read(offlineStateProvider)) return;
    if (current is! DirectPlaybackModel && current is! TranscodePlaybackModel) return;
    final next = current.nextVideo;
    if (next == null) return;
    final key = _nextKey(current, next);
    if (_preparedNext?.key == key) return;
    log('Playback: setting up ${next.name} ahead');
    final model = createPlaybackModel(null, next, oldModel: current, openLiveStream: false);
    model.ignore();
    _preparedNext = PreparedNextItem(key: key, model: model);
    unawaited(model.then((prepared) => _preopenNext(key, prepared)).catchError((Object e) {
      log('Playback: setting up the next item failed: $e');
    }));
  }

  NextItemKey _nextKey(PlaybackModel current, ItemBaseModel next) => (
        currentId: current.item.id,
        nextId: next.id,
        audio: current.mediaStreams?.defaultAudioStreamIndex,
        subtitle: current.mediaStreams?.defaultSubStreamIndex,
      );

  /// Opens the next item's stream ahead and reads its subtitle ahead, for the
  /// step to it to start as it ends.
  Future<void> _preopenNext(NextItemKey key, PlaybackModel? prepared) async {
    if (prepared == null || _preparedNext?.key != key) return;
    final current = ref.read(playBackModel);
    if (current == null || _nextKey(current, prepared.item) != key) return;
    // Without going on by itself, the end of a film is where people stop.
    if (ref.read(videoPlayerSettingsProvider).nextVideoType == AutoNextType.off) return;
    // A picture subtitle the app draws: read only at the switch, the next
    // episode played without it for as long as the server took to hand it
    // over.
    ref.read(videoPlayerProvider).readSubtitlesAhead(prepared);
    if (prepared is! DirectPlaybackModel) return;
    final url = prepared.media?.url;
    if (url == null || url.isEmpty) return;
    await ref.read(videoPlayerProvider).preopenNext(url);
  }

  /// The next item set up for going on from [current] to [next], if there is
  /// one. It stays where it is: the item playing still ticks on towards its
  /// end while the next one loads, and would only set it up a second time.
  Future<PlaybackModel?>? _takePreparedNext(PlaybackModel? current, ItemBaseModel next) {
    final prepared = _preparedNext;
    if (prepared == null || current == null) return null;
    return prepared.takeFor(_nextKey(current, next));
  }

  /// [finishedCurrent] is for going on from the next-up card: whoever takes
  /// the next one from there is done with this one, wherever its credits
  /// start and whatever share of it is left.
  ///
  /// Where the new item starts: going on by itself after the end of this one
  /// ([finishedCurrent]) starts it from the top, as a show plays on. Picked by
  /// hand - from the episodes panel, the queue, or the next and previous
  /// buttons - it starts where it was left, as a play anywhere else does; a
  /// played one from the top. See [startOfNewVideo].
  Future<PlaybackModel?> loadNewVideo(ItemBaseModel newItem, {bool finishedCurrent = false}) async {
    // When SyncPlay is active, route the next/previous episode through
    // the group queue using the lightweight NextItem/PreviousItem
    // endpoints (matches jellyfin-web). Determine direction from the
    // current playback model's queue and fall back to setNewQueue only
    // for non-adjacent jumps (e.g. user picked an arbitrary library item).
    if (ref.read(isSyncPlayActiveProvider)) {
      final syncPlay = ref.read(syncPlayProvider.notifier);
      final current = ref.read(playBackModel);
      // A group load sends no stop report for the item it leaves (the server
      // would pause the group over it), so there is no position for the
      // server to judge and the item is marked outright. A few seconds late,
      // to be the last word: another client on the same account (the web
      // client in the same group) reports its own stop as it steps, and a
      // stop short of the server's 90% writes the resume point straight back.
      //
      // Leaving from inside the closing credits counts the same, as it does
      // for the stop report everywhere else.
      final playback = ref.read(mediaPlaybackProvider);
      final inCredits = current?.mediaSegments?.creditsReached(playback.position, playback.duration) ?? false;
      if ((finishedCurrent || inCredits) && current != null) {
        final finishedId = current.item.id;
        unawaited(
          Future<void>.delayed(const Duration(seconds: 3)).then(
            (_) => ref.read(userProvider.notifier).markAsPlayed(true, finishedId),
          ),
        );
      }
      // Both members reach the end of an episode at the same moment, and
      // both ask to step. The first step moves the group; the second, sent
      // after that queue update had already named the next episode, moved
      // it again, and one member ended up an episode ahead. If the group is
      // no longer on what this player is playing, it has moved, and the
      // queue update that says so is what loads the next episode here.
      final groupItemId = ref.read(syncPlayProvider).playingItemId;
      if (groupItemId != null && current != null && groupItemId != current.item.id) {
        log('SyncPlay: the group has already moved on to $groupItemId; not stepping again');
        return null;
      }
      // The item next to this one in the group's queue is reached the way
      // jellyfin-web reaches it: by asking the server to step, which
      // keeps the queue and its position and tells every member the same
      // thing. Stepping only failed to do anything when the queue held a
      // single item - which is what the fallback below used to send, so
      // after one advance the queue had no next item for anyone, and the
      // web client stayed on the episode it was on.
      //
      // Only when the group's queue has somewhere to step to. A group started
      // from something already playing has a queue of that one item, while
      // the player here still has the queue it was started with - a shuffled
      // show, a library - and offers its next. A step asked of a queue with
      // nothing further in it does nothing at all, and neither did the
      // button. That case falls through to handing the group this queue.
      // Where the group's queue does go on, it decides what comes next,
      // whatever this player's own queue would have named.
      if (current?.nextVideo?.id == newItem.id && syncPlay.nextQueuedItemId != null) {
        await syncPlay.requestNextItem();
        return null;
      }
      if (current?.previousVideo?.id == newItem.id && syncPlay.previousQueuedItemId != null) {
        await syncPlay.requestPreviousItem();
        return null;
      }
      // A jump elsewhere: the whole queue with the item where it sits in
      // it, never a queue of one. The group's own queue when the item is in
      // it - this player's could be cut short, or still the one it had before
      // the group's was known - and from where the item was left, as a play
      // anywhere else starts it: a jump from 0 wrote over that place.
      final group = syncPlay.groupQueue;
      final inGroup = group.positionOf(newItem.id) >= 0;
      final queueIds =
          inGroup ? group.itemIds : current?.playbackQueue.queue.map((e) => e.id).toList() ?? const <String>[];
      final position = inGroup ? group.positionOf(newItem.id) : queueIds.indexOf(newItem.id);
      final resumeAt = newItem.userData.played ? Duration.zero : newItem.userData.playBackPosition;
      await syncPlay.setNewQueue(
        itemIds: position >= 0 ? queueIds : [newItem.id],
        playingItemPosition: position >= 0 ? position : 0,
        startPositionTicks: resumeAt.toRuntimeTicks,
      );
      return null;
    }

    // Paused while the next is asked for: loading, not a pause asked for.
    return ref
        .read(videoPlayerProvider.notifier)
        .whilePreparing(() => _loadNewVideoHere(newItem, finishedCurrent: finishedCurrent));
  }

  /// [loadNewVideo] on this player, outside a group.
  Future<PlaybackModel?> _loadNewVideoHere(ItemBaseModel newItem, {required bool finishedCurrent}) async {
    // A file on this device goes on with the next file of the same show, not
    // with the server's stream of that episode.
    final playingLocal = ref.read(playBackModel);
    if (playingLocal is LocalPlaybackModel) {
      final next = await ref.read(localPlaybackHelper).sibling(playingLocal, newItem);
      if (next == null) return null;
      ref.read(videoPlayerProvider).pause();
      ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(buffering: true));
      final start = await startOfNewVideo(next, finishedCurrent: finishedCurrent);
      unawaited(ref
          .read(videoPlayerProvider.notifier)
          .loadPlaybackItem(next, start, previousFinished: finishedCurrent, goesOn: true)
          .then((loaded) => loaded ? ref.read(localPlaybackHelper).fillTracks(next) : null));
      return next;
    }

    ref.read(videoPlayerProvider).pause();
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(buffering: true));
    final currentModel = ref.read(playBackModel);
    var prepared = await _takePreparedNext(currentModel, newItem)?.catchError((Object _) => null);
    // A transcode is set up on the server for where it starts, and the one
    // set up ahead started at the item's resume point. A direct play's stream
    // starts anywhere.
    if (prepared is TranscodePlaybackModel &&
        await startOfNewVideo(prepared, finishedCurrent: finishedCurrent) !=
            (await prepared.startDuration() ?? Duration.zero)) {
      prepared = null;
    }
    if (prepared != null) log('Playback: going on to ${newItem.name}, set up ahead');
    Future<PlaybackModel?> setUp() async =>
        await createPlaybackModel(
          null,
          newItem,
          oldModel: currentModel,
          // The top is known ahead; a resume point is the fresh one the
          // model is built with.
          startPosition: finishedCurrent ? Duration.zero : null,
          // Watching a download goes on with the next download, rather than
          // switching to the stream for the next episode because the server
          // happens to be in reach.
          preferDownloaded: currentModel is OfflinePlaybackModel,
        ) ??
        await _createOfflinePlaybackModel(
          newItem,
          null,
          await ref.read(syncProvider.notifier).getSyncedItem(newItem.id),
          oldModel: currentModel,
        );

    final asked = ++_nextAsked;
    final newModel = prepared ??
        await setUp() ??
        await _onceServerIsBack(
          setUp,
          // Something else was chosen meanwhile: another item, a stop, or
          // playing on with what was there.
          stillWanted: () =>
              asked == _nextAsked &&
              ref.read(playBackModel)?.item.id == currentModel?.item.id &&
              ref.read(videoPlayerProvider).lastState?.playing != true,
        );
    if (newModel == null) {
      if (asked == _nextAsked) {
        ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(buffering: false));
      }
      return null;
    }
    // The new model inherits oldModel.playbackQueue verbatim, so its
    // mainQueueCurrentId still points at the episode we just left.
    // nextVideo/previousVideo anchor on that id, so without this advance
    // the auto-next overlay keeps offering the episode that is already
    // playing and re-loads it from the start.
    final advancedQueue = currentModel?.playbackQueue.advanceFromCurrentTo(currentModel.item.id, newItem.id);
    final modelToLoad = advancedQueue != null ? newModel.updatePlaybackQueue(advancedQueue) : newModel;
    final start = await startOfNewVideo(modelToLoad, finishedCurrent: finishedCurrent);
    ref.read(videoPlayerProvider.notifier).loadPlaybackItem(modelToLoad, start, previousFinished: finishedCurrent, goesOn: true);
    return modelToLoad;
  }

  /// Counts the items [loadNewVideo] was asked for: only the last one is
  /// still waited for.
  static int _nextAsked = 0;

  /// What [setUp] makes once the server answers, when it failed because the
  /// server is away: an episode ending in the minute a server restarts, or
  /// the Wi-Fi drops, was the end of the evening. Null when the server is
  /// there and has nothing to play, when it is no longer [stillWanted], and
  /// after some ten minutes - counted in tries, so that a computer asleep
  /// does not use them up.
  Future<T?> _onceServerIsBack<T extends Object>(
    Future<T?> Function() setUp, {
    required bool Function() stillWanted,
  }) async {
    final connectivity = ref.read(connectivityStatusProvider.notifier);
    for (var tries = 0; tries < 120 && stillWanted(); tries++) {
      if (await connectivity.serverAnswers()) {
        // Marked offline meanwhile, only downloads would be looked at.
        await connectivity.checkConnectivity();
        // What was connected before is dead, and would be waited on.
        if (tries > 0) ConnectivityStatus.retireConnections();
        if (!stillWanted()) return null;
        final model = await setUp();
        if (model != null) return stillWanted() ? model : null;
        if (await connectivity.serverAnswers()) return null;
      }
      if (tries == 0) log('Playback: the server is away; the next item waits for it');
      await Future<void>.delayed(const Duration(seconds: 5));
    }
    return null;
  }

  /// Where [loadNewVideo] starts [model]: from the top when the item before it
  /// was finished ([finishedCurrent]) or this one is played, and otherwise at
  /// its resume point - the user data the model was built with, fetched with
  /// the full item, not the list entry it was picked from.
  static Future<Duration> startOfNewVideo(PlaybackModel model, {required bool finishedCurrent}) async {
    if (finishedCurrent || model.item.userData.played) return Duration.zero;
    return await model.startDuration() ?? Duration.zero;
  }

  Future<void> loadTVChannel(ChannelModel? channel) async {
    if (channel == null) return;
    await ref.read(videoPlayerProvider.notifier).whilePreparing(() => _loadTVChannel(channel));
  }

  Future<void> _loadTVChannel(ChannelModel channel) async {
    ref.read(videoPlayerProvider).pause();
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(buffering: true));
    final currentModel = ref.read(playBackModel);

    PlaybackModel? serverModel;
    try {
      serverModel = await createPlaybackModel(
        null,
        channel,
        forcedPlaybackType: PlaybackType.tv,
        oldModel: currentModel,
      ).timeout(const Duration(seconds: 8), onTimeout: () {
        return null;
      });
    } catch (e) {
      serverModel = null;
    }

    final newModel = serverModel ??
        await _createOfflinePlaybackModel(
          channel,
          null,
          await ref.read(syncProvider.notifier).getSyncedItem(channel.id),
          oldModel: currentModel,
        );

    if (newModel == null) return;
    ref.read(videoPlayerProvider.notifier).loadPlaybackItem(newModel, Duration.zero);
  }

  Future<OfflinePlaybackModel?> _createOfflinePlaybackModel(
    ItemBaseModel item,
    MediaStreamsModel? streamModel,
    SyncedItem? syncedItem, {
    PlaybackModel? oldModel,
    PlaybackQueueSource? queueSource,
  }) async {
    final ItemBaseModel? syncedItemModel = syncedItem?.itemModel;
    if (syncedItemModel == null || syncedItem == null || !await syncedItem.videoFile.exists()) return null;

    final children = await ref.read(syncProvider.notifier).getSiblings(syncedItem);

    final sizes = await fileSizesOf([for (final child in children) child.videoFile.path]);
    final itemQueue = children.whereIndexed((index, _) => sizes[index] != null).map((e) => e.itemModel).nonNulls;

    return OfflinePlaybackModel(
      item: syncedItemModel,
      syncedItem: syncedItem,
      trickPlay: syncedItem.trickPlayModel,
      mediaSegments: syncedItem.mediaSegments,
      media: Media(url: syncedItem.videoFile.path),
      queue: itemQueue.nonNulls.toList(),
      playbackQueue: oldModel?.playbackQueue,
      queueSource: queueSource ?? oldModel?.queueSource,
      syncedQueue: children,
      mediaStreams: item.streamModel ?? syncedItemModel.streamModel,
    );
  }

  /// The whole playback model built from the sync database alone: no queue
  /// fetch, no item fetch, nothing that needs the server.
  ///
  /// [createPlaybackModel] asks the server for the queue and for the full
  /// item before it ever looks at what has been downloaded, so with the
  /// network off both calls threw and a downloaded episode ended at
  /// "unable to play media" — with the file sitting on disk the whole time.
  Future<OfflinePlaybackModel?> _createLocalOnlyPlaybackModel(
    ItemBaseModel item, {
    PlaybackModel? oldModel,
    List<ItemBaseModel>? libraryQueue,
    PlaybackQueueSource? queueSource,
  }) async {
    final syncNotifier = ref.read(syncProvider.notifier);

    // A show or a season is not itself playable: pick the same next-up
    // episode the online path picks, but out of what has been downloaded.
    ItemBaseModel? target = item;
    if (item is SeriesModel || item is SeasonModel) {
      final queue = oldModel?.queue ?? libraryQueue ?? await _collectLocalQueue(item);
      target = queue.whereType<EpisodeModel>().toList().nextUp;
    }

    if (target == null) return null;

    return _createOfflinePlaybackModel(
      target,
      target.streamModel,
      await syncNotifier.getSyncedItem(target.id),
      oldModel: oldModel,
      queueSource: queueSource,
    );
  }

  /// The episodes of [item] that are on disk, for the offline path's queue.
  /// Mirrors [collectQueue] with the sync database standing in for the server.
  Future<List<ItemBaseModel>> _collectLocalQueue(ItemBaseModel item) async {
    final syncNotifier = ref.read(syncProvider.notifier);
    final synced = await syncNotifier.getSyncedItem(item.id);
    if (synced == null) return [];
    return (await syncNotifier.getNestedChildren(synced)).map((e) => e.itemModel).nonNulls.toList();
  }

  Future<PlaybackModel?> createPlaybackModel(
    BuildContext? context,
    ItemBaseModel? item, {
    PlaybackModel? oldModel,
    List<ItemBaseModel>? libraryQueue,
    PlaybackQueueSource? queueSource,
    bool showPlaybackOptions = false,
    PlaybackType? forcedPlaybackType,
    Duration? startPosition,

    /// [item] was fetched in full just now, so it is not fetched again.
    bool itemIsFresh = false,

    /// Let a plain play of an item that carries its media sources ask for the
    /// playback info while the full item is still on its way; see
    /// [canStartAheadOfFullItem].
    bool startAheadOfFullItem = false,

    /// Play the downloaded copy whenever there is one, online or not - what a
    /// play pressed among the downloads means. Without a copy on disk it plays
    /// the usual way.
    bool preferDownloaded = false,

    /// Let the server open a source that has to be opened first, as a
    /// channel's does. Not for an item that may never play: only a play that
    /// ends closes it again. Such a source then makes no server model.
    bool openLiveStream = true,
  }) async {
    try {
      if (item == null) return null;
      final userId = ref.read(userProvider)?.id;
      if (userId?.isEmpty == true) return null;

      if (preferDownloaded && !ref.read(offlineStateProvider)) {
        final downloaded = await _createLocalOnlyPlaybackModel(
          item,
          oldModel: oldModel,
          libraryQueue: libraryQueue,
          queueSource: queueSource,
        );
        if (downloaded != null) return downloaded;
      }

      // Before the queue fetch, not after it. Both of the calls below need the
      // server, and offline they don't fail fast — the API interceptor retries
      // a connection error twice with backoff first — so the user waited out
      // several seconds of that before being told the episode in their pocket
      // could not be played.
      if (ref.read(offlineStateProvider)) {
        return await _createLocalOnlyPlaybackModel(
          item,
          oldModel: oldModel,
          libraryQueue: libraryQueue,
          queueSource: queueSource,
        );
      }

      // The queue is the rest of the series, and only a show or a season
      // needs it before it knows what to play first. For an episode or a film
      // it is fetched alongside the item rather than in front of it - it is
      // the larger of the two requests, for buttons nobody has pressed yet.
      final knownQueue = oldModel?.queue ?? libraryQueue;
      final queueRequest = knownQueue != null ? Future.value(knownQueue) : collectQueue(item);
      queueRequest.ignore();
      final effectiveQueueSource = oldModel?.queueSource ?? queueSource;

      final firstItemToPlay = switch (item) {
        SeriesModel _ || SeasonModel _ => ((await queueRequest).whereType<EpisodeModel>().toList().nextUp),
        _ => item,
      };

      if (firstItemToPlay == null) return null;

      // Asked for once, when first needed: up front on the usual path, and
      // only once the playback is set up when starting ahead of it.
      Future<Response<ItemBaseModel>>? fullItemFetch;
      Future<Response<ItemBaseModel>> fullItemRequest() =>
          fullItemFetch ??= (itemIsFresh && identical(firstItemToPlay, item)
              ? Future.value(Response(http.Response('', 200), item))
              : api.usersUserIdItemsItemIdGet(itemId: firstItemToPlay.id))
            ..ignore();
      final syncedItemRequest = ref.read(syncProvider.notifier).getSyncedItem(firstItemToPlay.id);
      syncedItemRequest.ignore();

      bool canStartAhead(bool isSynced) =>
          startAheadOfFullItem &&
          !itemIsFresh &&
          canStartAheadOfFullItem(
            item: firstItemToPlay,
            showPlaybackOptions: showPlaybackOptions,
            forcedPlaybackType: forcedPlaybackType,
            isSynced: isSynced,
            nativePlayer: ref.read(videoPlayerSettingsProvider).wantedPlayer == PlayerOptions.nativePlayer,
            casting: ref.read(videoPlayerProvider).isCasting,
          );

      if (canStartAhead(false)) {
        final syncedItem = await syncedItemRequest;
        if (canStartAhead(syncedItem != null && syncedItem.status == TaskStatus.complete)) {
          final aheadModel = await _createServerPlaybackModelAheadOfItem(
            firstItemToPlay,
            fullItemRequest,
            queueRequest: queueRequest,
            oldModel: oldModel,
            queueSource: effectiveQueueSource,
            startPosition: startPosition,
          );
          // A failed queue fails the play, as it did when it was waited for
          // up front.
          await queueRequest;
          if (aheadModel != null) return aheadModel;
          // Otherwise the usual way below.
        }
      }

      final fullItem = (await fullItemRequest()).body;

      if (fullItem == null) {
        // The server answered with nothing. A downloaded copy still plays.
        return await _createLocalOnlyPlaybackModel(
          item,
          oldModel: oldModel,
          libraryQueue: await queueRequest,
          queueSource: effectiveQueueSource,
        );
      }

      SyncedItem? syncedItem = await syncedItemRequest;

      final firstItemIsSynced = syncedItem != null && syncedItem.status == TaskStatus.complete;

      final actualStartPosition = startPosition ?? fullItem.userData.playBackPosition;

      final options = {
        PlaybackType.directStream,
        PlaybackType.transcode,
        if (firstItemIsSynced) PlaybackType.offline,
      };

      final isOffline = ref.read(offlineStateProvider);

      if (firstItemToPlay is AudioModel && firstItemIsSynced) {
        final offlinePlayback = await _createOfflinePlaybackModel(
          fullItem,
          item.streamModel,
          syncedItem,
          oldModel: oldModel,
          queueSource: effectiveQueueSource,
        );

        if (offlinePlayback != null) {
          return offlinePlayback;
        }
      }

      Future<PlaybackModel?> getOfflineModel() => _createOfflinePlaybackModel(
            fullItem,
            item.streamModel,
            syncedItem,
            oldModel: oldModel,
            queueSource: effectiveQueueSource,
          );

      // The queue is waited for after the playback info rather than in front
      // of it; a failed queue still fails the play, once the model is built.
      Future<PlaybackModel?> getServerModel(PlaybackType type) async {
        final model = await _createServerPlaybackModel(
          fullItem,
          item.streamModel,
          forcedPlaybackType ?? type,
          oldModel: oldModel,
          libraryQueue: queueRequest,
          queueSource: effectiveQueueSource,
          startPosition: actualStartPosition,
          openLiveStream: openLiveStream,
        );
        await queueRequest;
        return model;
      }

      if (((showPlaybackOptions || firstItemIsSynced) && !isOffline) && context != null) {
        await queueRequest;
        if (!context.mounted) return null;
        final playbackType = await showPlaybackTypeSelection(
          context: context,
          options: options,
          current: playbackTypeOf(oldModel),
        );

        if (!context.mounted) return null;

        return switch (playbackType) {
          PlaybackType.directStream || PlaybackType.transcode || PlaybackType.tv => await getServerModel(playbackType!),
          PlaybackType.offline => await getOfflineModel(),
          null => null,
        };
      }

      if (isOffline) {
        return await getOfflineModel();
      }

      return await getServerModel(PlaybackType.directStream) ?? await getOfflineModel();
    } catch (e) {
      log("Error creating playback model: ${e.toString()}");
      // Usually the server going away mid-request, which the connectivity
      // probe only notices seconds later. Until it does, this is the only
      // thing standing between the user and a file already on their disk.
      if (item == null) return null;
      return await _createLocalOnlyPlaybackModel(
        item,
        oldModel: oldModel,
        libraryQueue: libraryQueue,
        queueSource: queueSource,
      );
    }
  }

  /// [streams] with the languages remembered for where playback is - the
  /// show for an episode, else the collection or playlist that was played -
  /// and whether those should win over the tracks carried on from [oldModel].
  ///
  /// The show's choice and the rule for the original language are already in
  /// [streams] (see [applyLanguagePreferences]); a collection's or playlist's
  /// choice is only known here. The previous item's tracks carry on within
  /// one show or one collection, where they are the latest word; moving on to
  /// another show with a choice of its own, that choice is.
  ({MediaStreamsModel? streams, bool overrides}) _withPlaybackLanguages(
    ItemBaseModel item,
    MediaStreamsModel? streams,
    PlaybackModel? oldModel,
  ) {
    if (streams == null) return (streams: streams, overrides: false);
    final previous = oldModel?.item;
    final picked = playbackLanguages(
      streams,
      preferences: ref.read(languagePreferencesProvider),
      userId: ref.read(userProvider)?.id,
      seriesId: item is EpisodeModel ? item.parentId : null,
      origin: ref.read(playbackOriginProvider),
      hadPrevious: previous != null,
      previousSeriesId: previous is EpisodeModel ? previous.parentId : null,
    );
    return (streams: picked.streams, overrides: !picked.carryOver);
  }

  Future<PlaybackModel?> _createServerPlaybackModel(
    ItemBaseModel item,
    MediaStreamsModel? streamModel,
    PlaybackType? type, {
    PlaybackModel? oldModel,
    required Future<List<ItemBaseModel>> libraryQueue,
    PlaybackQueueSource? queueSource,
    Duration? startPosition,
    bool openLiveStream = true,
  }) async {
    try {
      final userId = ref.read(userProvider)?.id;
      if (userId?.isEmpty == true) return null;

      // An item picked out of a list carries no sources of its own — a show's
      // episodes are fetched without them, being megabytes of detail about
      // episodes nobody opened — so an empty model has to fall through to the
      // full item, which was just fetched and always has them. It used to fall
      // through only on a null one, and empty is what a list hands over.
      final listedStreamModel =
          streamModel?.versionStreams.isNotEmpty == true ? streamModel : (item.streamModel ?? streamModel);
      final preferred = _withPlaybackLanguages(item, listedStreamModel, oldModel);
      final newStreamModel = preferred.streams;
      final videoPlayerSettings = ref.read(videoPlayerSettingsProvider);
      final maxBitRate = selectPlaybackBitrate(
        homeInternet: ref.read(connectivityStatusProvider).homeInternet,
        maxHomeBitrate: videoPlayerSettings.maxHomeBitrate,
        maxInternetBitrate: videoPlayerSettings.maxInternetBitrate,
      );

      Map<Bitrate, bool> qualityOptions = getVideoQualityOptions(
        VideoQualitySettings(
          maxBitRate: maxBitRate,
          videoBitRate: newStreamModel?.videoStreams.firstOrNull?.bitRate ?? 0,
          videoCodec: newStreamModel?.videoStreams.firstOrNull?.codec,
        ),
      );

      // The previous item's tracks carry on to the next, unless the language
      // preferences have something to say about where playback just went.
      final carryOver = !preferred.overrides;
      // A described track carries on only when someone chose it; one that
      // came in as a file's default stays with that file - see
      // [avoidDescribedAudio].
      final previousAudio = oldModel?.mediaStreams?.currentAudioStream;
      final carriedAudio = previousAudio != null &&
              isDescribedAudio(previousAudio) &&
              !(oldModel?.mediaStreams?.pickedByHand ?? false)
          ? null
          : previousAudio;
      final audioStreamIndex = selectAudioStream(
          carryOver &&
              ref.read(userProvider.select((value) => value?.userConfiguration?.rememberAudioSelections ?? true)),
          carriedAudio,
          newStreamModel?.audioStreams,
          newStreamModel?.fromPreference == true
              ? newStreamModel?.defaultAudioStreamIndex
              : avoidDescribedAudio(newStreamModel?.audioStreams, newStreamModel?.defaultAudioStreamIndex));

      final subStreamIndex = selectSubStream(
          carryOver &&
              ref.read(userProvider.select((value) => value?.userConfiguration?.rememberSubtitleSelections ?? true)),
          oldModel?.mediaStreams?.currentSubStream,
          newStreamModel?.subStreams,
          newStreamModel?.defaultSubStreamIndex);

//Native player does not allow for loading external subtitles with transcoding
      final isNativePlayer =
          ref.read(videoPlayerSettingsProvider.select((value) => value.wantedPlayer == PlayerOptions.nativePlayer));
      final isExternalSub = newStreamModel?.currentSubStream?.isExternal == true;

      // Neither depends on the playback info, so they travel with it rather
      // than after it. Skip markers matter seconds in, trickplay only when
      // the scrubber is hovered; both used to hold the first frame.
      final mediaSegmentsRequest = api.mediaSegmentsGet(id: item.id);
      mediaSegmentsRequest.ignore();
      final trickPlayRequest = api.getTrickPlay(item: item, ref: ref);
      trickPlayRequest.ignore();

      final quality = qualityOptions.enabledFirst.keys.firstOrNull;
      final response = await negotiatePlayback(
        quality: quality,
        request: (body) => api.itemsItemIdPlaybackInfoPost(itemId: item.id, body: body),
        body: PlaybackInfoDto(
          startTimeTicks: startPosition?.toRuntimeTicks,
          audioStreamIndex:
              audioStreamIndex ?? (type == PlaybackType.tv ? null : newStreamModel?.fileAudioStream?.index),
          subtitleStreamIndex: serverSubtitleIndex(subStreamIndex),
          enableTranscoding: true,
          autoOpenLiveStream: openLiveStream,
          deviceProfile: type != PlaybackType.tv
              ? withPictureSubtitlesDrawnIn(
                  await loadVideoProfile(ref, browser: newStreamModel?.currentVersionStream?.browser),
                  serverDraws: ref.read(pgsSubtitlesProvider.notifier).serverDraws(
                        item.id,
                        newStreamModel?.currentVersionStream?.id ?? item.id,
                        subStreamIndex,
                      ),
                )
              : null,
          userId: userId,
          enableDirectPlay: type != PlaybackType.transcode,
          enableDirectStream: type != PlaybackType.transcode,
          alwaysBurnInSubtitleWhenTranscoding: isNativePlayer && isExternalSub,
          maxStreamingBitrate: quality?.bitRate,
          mediaSourceId: newStreamModel?.currentVersionStream?.id,
        ),
      );

      PlaybackInfoResponse? playbackInfo = response.body;

      if (playbackInfo == null) {
        return null;
      }

      final mediaSource = playbackInfo.mediaSources.sourceFor(newStreamModel?.currentVersionStream?.id);

      if (mediaSource == null) {
        return null;
      }
      if (!openLiveStream && mediaSource.requiresOpening == true) return null;

      final mediaStreamsWithUrls = MediaStreamsModel.fromMediaStreamsList(
        playbackInfo.mediaSources,
        ref,
        mediaSourceId: mediaSource.id,
      ).copyWith(
        defaultAudioStreamIndex: audioStreamIndex,
        defaultSubStreamIndex: subStreamIndex,
      );

      final mediaSegments = await mediaSegmentsRequest;
      final trickPlayResp = await trickPlayRequest;
      // A failed queue is the caller's to report; the model is built with
      // what there is.
      final List<ItemBaseModel> queue = await libraryQueue.catchError((Object _) => <ItemBaseModel>[]);

      final trickPlay = trickPlayResp?.body;
      final chapters = item.overview.chapters ?? [];

      final mediaPath = isValidVideoUrl(mediaSource.path ?? "");

      if (type == PlaybackType.tv && mediaPath != null) {
        final tvModel = TvPlaybackModel(
          channel: item as ChannelModel,
          isNativePlayerBackend: isNativePlayer,
          item: item,
          queue: queue,
          playbackQueue: oldModel?.playbackQueue,
          queueSource: queueSource,
          playbackInfo: playbackInfo,
          media: Media(url: mediaPath),
        );
        return tvModel;
      }

      if ((mediaSource.supportsDirectStream ?? false) || (mediaSource.supportsDirectPlay ?? false)) {
        final Map<String, String?> directOptions = {
          'Static': 'true',
          'mediaSourceId': mediaSource.id,
          ...authQueryParameters(ref.read(userProvider)?.credentials.token),
        };

        if (mediaSource.eTag != null) {
          directOptions['Tag'] = mediaSource.eTag;
        }

        if (mediaSource.liveStreamId != null) {
          directOptions['LiveStreamId'] = mediaSource.liveStreamId;
        }

        final playbackUrl = buildServerUrl(
          ref,
          pathSegments: ['Videos', mediaSource.id!, 'stream'],
          queryParameters: directOptions,
        );

        return DirectPlaybackModel(
          item: item,
          queue: queue,
          playbackQueue: oldModel?.playbackQueue,
          queueSource: queueSource,
          mediaSegments: mediaSegments?.body,
          chapters: chapters,
          playbackInfo: playbackInfo,
          trickPlay: trickPlay,
          media: Media(url: mediaPath ?? playbackUrl),
          mediaStreams: mediaStreamsWithUrls,
          bitRateOptions: qualityOptions,
        );
      } else if ((mediaSource.supportsTranscoding ?? false) && mediaSource.transcodingUrl != null) {
        return TranscodePlaybackModel(
          item: item,
          queue: queue,
          playbackQueue: oldModel?.playbackQueue,
          queueSource: queueSource,
          mediaSegments: mediaSegments?.body,
          chapters: chapters,
          trickPlay: trickPlay,
          playbackInfo: playbackInfo,
          media: Media(url: buildServerUrl(ref, relativeUrl: mediaSource.transcodingUrl)),
          mediaStreams: mediaStreamsWithUrls,
          bitRateOptions: qualityOptions,
        );
      }
      return null;
    } catch (e) {
      log(e.toString());
      return null;
    }
  }

  /// The server model built from [item] itself, before the full item: the
  /// playback info, skip markers and (when the item knows of any) trickplay go
  /// out at once instead of after the full item, the slowest request of a
  /// play. The resume position is taken from a fresh copy of the user data
  /// asked for alongside, so it is as current as the full item's was.
  ///
  /// The full item is asked for only once these are back, and merged in when
  /// it lands; see [completeWithFullItem]. Sent alongside them, it held them
  /// all: the server answered every one of them together with it, some 70 ms
  /// in, so nothing was won.
  ///
  /// Null when this cannot stand in for the usual path - the user data could
  /// not be had, or a transcode was set up at a resume position that turned
  /// out stale - and the caller goes the usual way.
  Future<PlaybackModel?> _createServerPlaybackModelAheadOfItem(
    ItemBaseModel item,
    Future<Response<ItemBaseModel>> Function() fullItemRequest, {
    required Future<List<ItemBaseModel>> queueRequest,
    PlaybackModel? oldModel,
    PlaybackQueueSource? queueSource,
    Duration? startPosition,
  }) async {
    final userDataRequest = startPosition == null ? api.userItemsItemIdUserDataGet(itemId: item.id) : null;
    userDataRequest?.ignore();
    final assumedStart = startPosition ?? item.userData.playBackPosition;

    final model = await _createServerPlaybackModel(
      item,
      item.streamModel,
      PlaybackType.directStream,
      oldModel: oldModel,
      libraryQueue: queueRequest,
      queueSource: queueSource,
      startPosition: assumedStart,
    );
    if (model is! DirectPlaybackModel && model is! TranscodePlaybackModel) return null;

    PlaybackModel result = model!;
    if (userDataRequest != null) {
      UserData? freshUserData;
      try {
        freshUserData = (await userDataRequest).body;
      } catch (e) {
        log('Playback: no fresh user data for ${item.id}: $e');
      }
      if (freshUserData == null) return null;
      // A direct play's URL does not depend on where it starts; a transcode's
      // session was set up for that position.
      if (model is TranscodePlaybackModel && freshUserData.playBackPosition != assumedStart) return null;
      result = result.updateUserData(freshUserData) ?? result;
    }

    _pendingFullItem[result] =
        fullItemRequest().then<ItemBaseModel?>((response) => response.body).catchError((Object e) {
      log('Playback: full item for ${item.id} failed: $e');
      return null;
    });
    return result;
  }

  /// Merges the full item [model] was built ahead of into the playback model,
  /// once it lands and as long as the same item is still what is playing.
  /// Called once [model] has been published; a no-op for any other model.
  Future<void> completeWithFullItem(PlaybackModel model) async {
    final pending = _pendingFullItem[model];
    if (pending == null) return;
    _pendingFullItem[model] = null;
    final fullItem = await pending;
    if (fullItem == null) return;

    TrickPlayModel? trickPlay;
    if (model.trickPlay == null && fullItem.overview.trickPlayInfo?.isNotEmpty == true) {
      try {
        trickPlay = (await api.getTrickPlay(item: fullItem, ref: ref))?.body;
      } catch (e) {
        log('Playback: trickplay for ${fullItem.id} failed: $e');
      }
    }

    final current = ref.read(playBackModel);
    if (current == null || current.item.id != fullItem.id) return;
    final merged = mergeFullItem(current, fullItem, trickPlay: trickPlay);
    if (merged == null) return;
    ref.read(playBackModel.notifier).update((state) => identical(state, current) ? merged : state);
  }

  String? isValidVideoUrl(String path) {
    Uri? uri = Uri.tryParse(path);
    return (uri != null && uri.hasScheme && uri.hasAuthority) ? path : null;
  }

  Future<List<ItemBaseModel>> collectQueue(ItemBaseModel model) async {
    switch (model) {
      case EpisodeModel _:
      case SeriesModel _:
      case SeasonModel _:
        final cached = _queueCache.peek(model.streamId);
        if (cached != null && DateTime.now().difference(cached.at) < const Duration(seconds: 10)) {
          return List.of(cached.queue);
        }
        List<EpisodeModel> episodeList = ((await fetchEpisodesFromSeries(model.streamId)).body ?? [])
          ..removeWhere((element) => element.status != EpisodeStatus.available);
        _queueCache[model.streamId] = (at: DateTime.now(), queue: List<ItemBaseModel>.of(episodeList));
        return episodeList;
      default:
        return [];
    }
  }

  Future<Response<List<EpisodeModel>>> fetchEpisodesFromSeries(String seriesId) async {
    // Without streams or sources. These episodes are the queue - what is
    // next, what was before - and each is fetched in full again when its
    // turn comes. With them, a long show was a response of megabytes in
    // front of every episode's first frame.
    final response = await api.showsSeriesIdEpisodesGet(
      seriesId: seriesId,
      fields: [
        ItemFields.overview,
        ItemFields.originaltitle,
        ItemFields.mediasourcecount,
        ItemFields.width,
        ItemFields.height,
      ],
    );
    return Response(response.base, (response.body?.items?.map((e) => EpisodeModel.fromBaseDto(e, ref)).toList() ?? []));
  }

  /// Re-lists the item's subtitle streams from the server and swaps them into
  /// the live playback model without touching playback - the picker updates,
  /// the player keeps going. Returns the streams that were not listed before,
  /// or null when this playback cannot be refreshed (offline, live TV).
  ///
  /// With [scanServer] an admin account first asks the server to scan the
  /// item for new files, which is what makes a subtitle dropped next to the
  /// media by Bazarr (or by hand) show up. The server lists a just-downloaded
  /// subtitle only once its own metadata refresh has run, so [attempts] polls
  /// spaced by [retryDelay] until something new appears.
  Future<List<SubStreamModel>?> refreshSubtitleStreams(
    PlaybackModel playbackModel, {
    bool scanServer = false,
    int attempts = 1,
    Duration retryDelay = const Duration(seconds: 2),
  }) async {
    if (playbackModel is OfflinePlaybackModel || playbackModel is TvPlaybackModel) return null;
    final userId = ref.read(userProvider)?.id;
    if (userId == null || userId.isEmpty) return null;
    final current = playbackModel.mediaStreams;
    if (current == null) return null;

    if (scanServer && (ref.read(userProvider)?.isAdmin ?? false)) {
      await ref.read(userProvider.notifier).refreshMetaData(
            playbackModel.item.id,
            metadataRefreshMode: MetadataRefresh.defaultRefresh,
          );
    }

    String key(SubStreamModel sub) => '${sub.isExternal}|${sub.language}|${sub.codec}|${sub.displayTitle}';
    final before = current.subStreams;
    final known = before.map(key).toSet();

    for (var attempt = 0; attempt < attempts; attempt++) {
      if (attempt > 0) await Future<void>.delayed(retryDelay);
      final response = await api.itemsItemIdPlaybackInfoPost(
        itemId: playbackModel.item.id,
        body: PlaybackInfoDto(
          userId: userId,
          audioStreamIndex: current.defaultAudioStreamIndex,
          subtitleStreamIndex: serverSubtitleIndex(current.defaultSubStreamIndex),
          enableDirectPlay: true,
          enableDirectStream: true,
          enableTranscoding: true,
          deviceProfile: await loadVideoProfile(ref),
          mediaSourceId: current.currentVersionStream?.id,
        ),
      );
      final sources = response.body?.mediaSources;
      if (sources == null || sources.isEmpty) continue;
      final fresh =
          MediaStreamsModel.fromMediaStreamsList(sources, ref, mediaSourceId: current.currentVersionStream?.id).subStreams;

      var added = fresh.where((sub) => !known.contains(key(sub))).toList();
      if (added.isEmpty && fresh.length > before.length) {
        // Same titles, more files: a second copy of a language. The new
        // external files sort last, so those are the ones that arrived.
        final externals = fresh.where((sub) => sub.isExternal).toList();
        added = externals.skip(max(0, externals.length - (fresh.length - before.length))).toList();
      }

      final isLast = attempt == attempts - 1;
      if (added.isNotEmpty || isLast) {
        final latest = ref.read(playBackModel);
        if (latest != null && latest.item.id == playbackModel.item.id) {
          _relistSubtitles(latest, fresh);
        }
        return added;
      }
    }
    return const [];
  }

  /// Shows [fresh] as the subtitles of [playback], with the track that is on
  /// under the number it has now: a file more or less moves those after it.
  /// A device cast to is told too, for the next stream it asks for.
  void _relistSubtitles(PlaybackModel playback, List<SubStreamModel> fresh) {
    final on = playback.mediaStreams?.defaultSubStreamIndex;
    final playing = playback.subStreams?.firstWhereOrNull((sub) => sub.index == on);
    final again = sameSubtitleFile(playing, fresh);
    ref.read(playBackModel.notifier).update((_) => playback.replaceSubtitles(fresh, selectedIndex: again?.index));
    ref.read(videoPlayerProvider).subtitlesRelisted(from: again == null ? null : playing?.index, to: again?.index);
  }

  /// Re-lists an item's subtitles after one of its files was deleted, and
  /// keeps the playing track pointed at its own file.
  ///
  /// The server renumbers what is left of an item's external subtitles once
  /// its refresh lands, so the list the delete was chosen from points at the
  /// wrong files from that moment on - a second delete would take one of
  /// them, and the selected track would be read from another. Waiting for the
  /// new numbering is what makes the rest of the session safe. Returns false
  /// if the deleted stream is still listed after every attempt; the caller
  /// has dropped its row already, so the picker does not offer a file that
  /// is gone.
  Future<bool> awaitSubtitleDeletion(
    PlaybackModel playbackModel,
    int deletedIndex, {
    String? deletedPath,
    int attempts = 5,
    Duration retryDelay = const Duration(milliseconds: 1200),
  }) async {
    if (playbackModel is OfflinePlaybackModel || playbackModel is TvPlaybackModel) return false;
    final userId = ref.read(userProvider)?.id;
    if (userId == null || userId.isEmpty) return false;

    for (var attempt = 0; attempt < attempts; attempt++) {
      if (attempt > 0) await Future<void>.delayed(retryDelay);
      final latest = ref.read(playBackModel);
      if (latest == null || latest.item.id != playbackModel.item.id) return false;
      final current = latest.mediaStreams;
      if (current == null) return false;

      final response = await api.itemsItemIdPlaybackInfoPost(
        itemId: latest.item.id,
        body: PlaybackInfoDto(
          userId: userId,
          audioStreamIndex: current.defaultAudioStreamIndex,
          subtitleStreamIndex: serverSubtitleIndex(current.defaultSubStreamIndex),
          enableDirectPlay: true,
          enableDirectStream: true,
          enableTranscoding: true,
          deviceProfile: await loadVideoProfile(ref),
          mediaSourceId: current.currentVersionStream?.id,
        ),
      );
      final sources = response.body?.mediaSources;
      if (sources == null || sources.isEmpty) continue;
      final fresh =
          MediaStreamsModel.fromMediaStreamsList(sources, ref, mediaSourceId: current.currentVersionStream?.id).subStreams;
      // By file when there is one: the next file along takes the deleted
      // number once the server renumbers.
      final stillListed = deletedPath != null && deletedPath.isNotEmpty
          ? fresh.any((sub) => sub.path == deletedPath)
          : fresh.any((sub) => sub.index == deletedIndex);
      if (stillListed) continue;

      _relistSubtitles(ref.read(playBackModel) ?? latest, fresh);
      return true;
    }
    return false;
  }

  /// Plays on at [quality], where the film is: the quality picker's choice,
  /// or a step of adaptive quality. A cast receiver is handed the new cap
  /// and builds its own stream. The model played at it, or null when there
  /// is nothing playing to switch.
  Future<PlaybackModel?> switchQuality(Bitrate quality) async {
    final playbackModel = ref.read(playBackModel);
    if (playbackModel == null) return null;
    final newModel = await playbackModel.setQualityOption(
      playbackModel.bitRateOptions.map((key, value) => MapEntry(key, key == quality)),
    );
    ref.read(playBackModel.notifier).update((state) => newModel);
    if (newModel == null) return null;
    final player = ref.read(videoPlayerProvider);
    if (player.isCasting) {
      // The receiver negotiates its own stream; hand it the new bitrate cap
      // instead of rebuilding a local stream.
      await player.applyCastQuality(newModel);
    } else {
      try {
        await shouldReload(newModel);
      } catch (error) {
        log('Playback: the new quality could not be asked for: $error');
        unawaited(_reloadOnceServerIsBack(newModel));
      }
    }
    return newModel;
  }

  /// [shouldReload] for a choice made while the server was away: the film
  /// plays on from what was read ahead, and what was chosen comes after.
  /// Let go of once something else plays or was chosen, or once the film
  /// broke off and came back, with the choice, by itself.
  Future<void> _reloadOnceServerIsBack(PlaybackModel chosen) async {
    try {
      await _onceServerIsBack<bool>(
        () async {
          await shouldReload(chosen);
          return true;
        },
        stillWanted: () => identical(ref.read(playBackModel), chosen) && !ref.read(videoPlayerProvider).brokenOff,
      );
    } catch (error) {
      log('Playback: the new quality was not to be had: $error');
    }
  }

  /// [playerHasPicks]: the player was given the tracks already, so an answer
  /// that is the stream it plays need not be loaded.
  Future<void> shouldReload(
    PlaybackModel playbackModel, {
    bool isLocalTrackSwitch = false,
    bool playerHasPicks = false,
  }) async {
    // A step down the recovery ladder holds for the rest of the item: a track
    // or quality switch after it stays on the server's stream.
    await _reload(
      playbackModel,
      isLocalTrackSwitch: isLocalTrackSwitch,
      playerHasPicks: playerHasPicks,
      recovery: ref.read(videoPlayerProvider.notifier).recovery.floorFor(playbackModel.item.id),
    );
  }

  /// Plays the item that failed on through the server, as [attempt] says,
  /// from where it failed (see PlaybackRecovery). Nothing is loaded once the
  /// playback it was for is no longer the one playing.
  Future<RecoveryOutcome> recoverPlayback(RecoveryAttempt attempt) async {
    final model = ref.read(playBackModel);
    if (model is! DirectPlaybackModel && model is! TranscodePlaybackModel) return RecoveryOutcome.unavailable;
    try {
      // The stream failed: what plays on is waited for, whatever it shows.
      return await ref.read(videoPlayerProvider.notifier).whilePreparing(
            () => _reload(
              model!,
              recovery: attempt.request,
              recoveryPosition: attempt.position,
              isCurrent: () => attempt.isCurrent() && isSameStream(ref.read(playBackModel), model),
            ),
          );
    } catch (error) {
      log('Playback recovery: the server could not be asked: $error');
      return RecoveryOutcome.unavailable;
    }
  }

  /// The film playing asked for again as it was - its tracks, its quality,
  /// the step down it may have taken - and loaded at [position], after its
  /// connection broke. The server is asked anew rather than the same address
  /// opened again: it may have restarted and forgotten a conversion, or be
  /// reached another way by now. Throws while the server does not answer.
  Future<RecoveryOutcome> playOn(Duration position, {required bool Function() isCurrent}) async {
    final model = ref.read(playBackModel);
    if (model is! DirectPlaybackModel && model is! TranscodePlaybackModel) return RecoveryOutcome.cancelled;
    return _reload(
      model!,
      recovery: ref.read(videoPlayerProvider.notifier).recovery.floorFor(model.item.id),
      recoveryPosition: position,
      isCurrent: isCurrent,
      samePlanIsFine: true,
    );
  }

  /// Asks the server again for [playbackModel]'s item - its version, tracks
  /// and quality - and loads the answer when it is another stream, or always
  /// for a [recovery] step ([recoveryPosition] set) unless the plan is the
  /// one that failed.
  Future<RecoveryOutcome> _reload(
    PlaybackModel playbackModel, {
    bool isLocalTrackSwitch = false,
    bool playerHasPicks = false,
    RecoveryRequest? recovery,
    Duration? recoveryPosition,
    bool Function()? isCurrent,
    bool samePlanIsFine = false,
  }) async {
    if (playbackModel is OfflinePlaybackModel) {
      return RecoveryOutcome.unavailable;
    }

    // While casting, the remote player rebuilds its own stream on track/quality
    // changes (the Jellyfin receiver via changeStream; DLNA/AirPlay by resolving
    // a fresh URL and reloading). The local stop-and-reload below would build a
    // stream for the *local* device profile and fight the cast, so skip it.
    if (ref.read(videoPlayerProvider).isCasting) {
      return RecoveryOutcome.unavailable;
    }

    final item = playbackModel.item;
    final recovering = recoveryPosition != null;
    // Answers can come back out of order: only the latest reload asked loads
    // its answer, and none once another item loads. A recovery step keeps to
    // its own check - a later switch may load nothing, which would leave the
    // failed stream playing - but its turn still drops older switches.
    final latest = ref.read(videoPlayerProvider.notifier).recovery.beginReload();
    final stillCurrent = isCurrent ?? latest;

    final userId = ref.read(userProvider)?.id;
    if (userId?.isEmpty == true) return RecoveryOutcome.unavailable;

    // Check if syncplay is active and get position from syncplay if so
    final isSyncPlayActive = ref.read(isSyncPlayActiveProvider);
    final Duration currentPosition;

    final shouldReportGroupBuffering = (isSyncPlayActive && !isLocalTrackSwitch);

    if (isSyncPlayActive) {
      // Set reloading state in the player notifier to prevent premature ready reporting
      ref.read(videoPlayerProvider.notifier).setReloading(
            true,
            reportToSyncPlay: false,
          );

      // Estimate the live group position rather than using the stale
      // SyncPlayState.positionTicks (which is frozen at the last server
      // event). Without this the local player reloads at an old position
      // and the drift correction immediately SkipToSyncs forward, producing
      // a visible jump after every audio/subtitle switch.
      final positionTicks = ref.read(syncPlayProvider.notifier).estimateCurrentGroupPositionTicks();
      currentPosition = Duration(milliseconds: ticksToMilliseconds(positionTicks));

      if (shouldReportGroupBuffering) {
        // Report buffering BEFORE stop/reload only when this reload should
        // affect group flow.
        await ref.read(syncPlayProvider.notifier).reportBuffering();
      }
    } else {
      currentPosition = recoveryPosition ??
          ref.read(videoPlayerProvider).reloadPosition(ref.read(mediaPlaybackProvider.select((value) => value.position)));
    }

    final audioIndex = selectAudioStream(
        ref.read(userProvider.select((value) => value?.userConfiguration?.rememberAudioSelections ?? true)),
        playbackModel.mediaStreams?.currentAudioStream,
        playbackModel.audioStreams,
        playbackModel.mediaStreams?.defaultAudioStreamIndex);
    final subIndex = selectSubStream(
        ref.read(userProvider.select((value) => value?.userConfiguration?.rememberSubtitleSelections ?? true)),
        playbackModel.mediaStreams?.currentSubStream,
        playbackModel.subStreams,
        playbackModel.mediaStreams?.defaultSubStreamIndex);

    // A reload that stops short of the player owes the group what it was told.
    void giveUpReload() {
      if (!isSyncPlayActive) return;
      ref.read(videoPlayerProvider.notifier).setReloading(false, reportToSyncPlay: false);
      if (shouldReportGroupBuffering) ref.read(syncPlayProvider.notifier).reportReady();
    }

    final PlaybackInfoResponse playbackInfo;
    try {
      final quality = playbackModel.bitRateOptions.enabledFirst.keys.firstOrNull;
      final response = await negotiatePlayback(
        quality: quality,
        request: (body) => api.itemsItemIdPlaybackInfoPost(itemId: item.id, body: body),
        body: reloadPlaybackInfoBody(
          position: currentPosition,
          audioIndex: audioIndex ?? playbackModel.mediaStreams?.fileAudioStream?.index,
          subIndex: subIndex,
          // A picture track a browser could not read: drawn in by the server.
          deviceProfile: withPictureSubtitlesDrawnIn(
            await loadVideoProfile(
              ref,
              browser: playbackModel.mediaStreams?.currentVersionStream?.browser,
            ),
            serverDraws: ref.read(pgsSubtitlesProvider.notifier).serverDraws(
                  item.id,
                  playbackModel.mediaSourceId,
                  subIndex,
                ),
          ),
          userId: userId,
          quality: quality,
          mediaSourceId: playbackModel.mediaStreams?.currentVersionStream?.id,
          recovery: recovery,
        ),
      );
      playbackInfo = response.bodyOrThrow;
    } catch (_) {
      giveUpReload();
      rethrow;
    }

    // Closed meanwhile (stop() lets go of the model and marks the player
    // disposed; a load under way only lets go of the model): nothing to
    // load into.
    final closed = ref.read(playBackModel) == null &&
        ref.read(mediaPlaybackProvider.select((value) => value.state)) == VideoPlayerState.disposed;
    if (closed || !stillCurrent()) {
      // An overtaken switch leaves the group's state to the reload or load
      // that overtook it, which settles it in turn; nothing follows a close.
      if (isCurrent != null || (closed && latest())) giveUpReload();
      return RecoveryOutcome.cancelled;
    }

    final mediaSource = playbackInfo.mediaSources.sourceFor(playbackModel.mediaStreams?.currentVersionStream?.id);

    final mediaStreamsWithUrls = MediaStreamsModel.fromMediaStreamsList(
      playbackInfo.mediaSources,
      ref,
      mediaSourceId: mediaSource?.id,
    ).copyWith(
      defaultAudioStreamIndex: audioIndex,
      defaultSubStreamIndex: subIndex,
    );

    if (mediaSource == null) {
      giveUpReload();
      return RecoveryOutcome.unavailable;
    }

    PlaybackModel? newModel;

    if ((mediaSource.supportsDirectStream ?? false) || (mediaSource.supportsDirectPlay ?? false)) {
      final Map<String, String?> directOptions = {
        'Static': 'true',
        'mediaSourceId': mediaSource.id,
        ...authQueryParameters(ref.read(userProvider)?.credentials.token),
      };

      if (mediaSource.eTag != null) {
        directOptions['Tag'] = mediaSource.eTag;
      }

      if (mediaSource.liveStreamId != null) {
        directOptions['LiveStreamId'] = mediaSource.liveStreamId;
      }

      final directPlay = buildServerUrl(
        ref,
        pathSegments: ['Videos', mediaSource.id ?? '', 'stream'],
        queryParameters: directOptions,
      );

      final mediaPath = isValidVideoUrl(mediaSource.path ?? "");

      newModel = DirectPlaybackModel(
        item: playbackModel.item,
        queue: playbackModel.queue,
        playbackQueue: playbackModel.playbackQueue,
        queueSource: playbackModel.queueSource,
        mediaSegments: playbackModel.mediaSegments,
        chapters: playbackModel.chapters,
        playbackInfo: playbackInfo,
        trickPlay: playbackModel.trickPlay,
        media: Media(url: mediaPath ?? directPlay),
        mediaStreams: mediaStreamsWithUrls,
        bitRateOptions: playbackModel.bitRateOptions,
      );
    } else if ((mediaSource.supportsTranscoding ?? false) && mediaSource.transcodingUrl != null) {
      newModel = TranscodePlaybackModel(
        item: playbackModel.item,
        queue: playbackModel.queue,
        playbackQueue: playbackModel.playbackQueue,
        queueSource: playbackModel.queueSource,
        mediaSegments: playbackModel.mediaSegments,
        chapters: playbackModel.chapters,
        playbackInfo: playbackInfo,
        trickPlay: playbackModel.trickPlay,
        media: Media(url: buildServerUrl(ref, relativeUrl: mediaSource.transcodingUrl)),
        mediaStreams: mediaStreamsWithUrls,
        bitRateOptions: playbackModel.bitRateOptions,
      );
    }
    if (newModel == null) {
      giveUpReload();
      return RecoveryOutcome.unavailable;
    }
    // A text subtitle on or off changes nothing about a conversion that has
    // none in it: the file is beside it, and mpv shows it already. What plays
    // stays, with the session the server knows it by.
    if (playerHasPicks &&
        playbackModel is TranscodePlaybackModel &&
        newModel is TranscodePlaybackModel &&
        ref.read(videoPlayerProvider).backend == PlayerOptions.libMPV &&
        ((subIndex ?? -1) < 0 || (playbackModel.mediaStreams?.currentSubStream?.url ?? '').isNotEmpty) &&
        planSignature(newModel.media?.url ?? '') == planSignature(playbackModel.media?.url ?? '')) {
      giveUpReload();
      return RecoveryOutcome.samePlan;
    }
    // The stream that just failed, offered again: nothing to load.
    if (recovering &&
        !samePlanIsFine &&
        planSignature(newModel.media?.url ?? '') == planSignature(playbackModel.media?.url ?? '')) {
      giveUpReload();
      return RecoveryOutcome.samePlan;
    }
    if (recovering || newModel.runtimeType != playbackModel.runtimeType || newModel is TranscodePlaybackModel) {
      await ref.read(videoPlayerProvider.notifier).loadPlaybackItem(
            newModel,
            currentPosition,
            waitForSyncPlayCommand: shouldReportGroupBuffering,
            recovering: recovering,
          );
      if (isLocalTrackSwitch) {
        await _ensureLocalTrackSwitchAutoplay();
      }
    } else if (isSyncPlayActive) {
      // If we didn't call loadPlaybackItem, we must reset reloading state
      giveUpReload();
      if (isLocalTrackSwitch) {
        await _ensureLocalTrackSwitchAutoplay();
      }
    }
    return RecoveryOutcome.reloaded;
  }
}

/// Whether [current] still plays the stream [failed] was for. Not the same
/// object: the model is replaced in place while it plays - the full item
/// landing, a subtitle list refreshed, the watched state - and none of that
/// is the person moving on.
bool isSameStream(PlaybackModel? current, PlaybackModel failed) =>
    current != null && current.item.id == failed.item.id && current.media?.url == failed.media?.url;

/// The playback info to ask for when an item that plays is asked for again
/// from [position]: the same version, tracks and quality ceiling. A
/// [recovery] step turns direct play off (and, for a transcode, direct
/// stream), and stream copy of a track a decoder here failed on.
PlaybackInfoDto reloadPlaybackInfoBody({
  required Duration position,
  required int? audioIndex,
  required int? subIndex,
  required DeviceProfile? deviceProfile,
  required String? userId,
  required Bitrate? quality,
  required String? mediaSourceId,
  RecoveryRequest? recovery,
}) =>
    PlaybackInfoDto(
      startTimeTicks: position.toRuntimeTicks,
      audioStreamIndex: audioIndex,
      enableDirectPlay: recovery?.enableDirectPlay ?? true,
      enableDirectStream: recovery?.enableDirectStream ?? true,
      allowVideoStreamCopy: recovery?.allowVideoStreamCopy,
      allowAudioStreamCopy: recovery?.allowAudioStreamCopy,
      subtitleStreamIndex: serverSubtitleIndex(subIndex),
      enableTranscoding: true,
      autoOpenLiveStream: true,
      deviceProfile: deviceProfile,
      userId: userId,
      maxStreamingBitrate: quality?.bitRate,
      mediaSourceId: mediaSourceId,
    );

/// The volume to report to the server for a playback here (0-100), as the
/// person has it: the one other apps controlling this one show.
int reportedVolume(Ref ref) => ref.read(videoPlayerSettingsProvider).internalVolume.round().clamp(0, 100);
