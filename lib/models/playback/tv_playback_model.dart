import 'dart:async';
import 'dart:developer';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:chudder/providers/subtitles/local_subtitles_provider.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/channel_model.dart';
import 'package:chudder/models/items/channel_program.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/live_tv_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/playback_queue_state.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/live_tv_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/src/video_player_helper.g.dart';
import 'package:chudder/util/bitrate_helper.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

/// Where in the programme on air live TV is, and how long the programme is,
/// once a second while it plays.
///
/// Its own provider: the tick used to replace the whole playback model, and
/// every one of the ninety-odd places that watch it - the player page, its
/// controls, the panels - heard of a new model every second.
final liveProgrammeProgressProvider = StateProvider<({Duration position, Duration duration})?>((ref) => null);

class TvPlaybackModel extends PlaybackModel {
  static Timer? _refreshTimer;
  static Timer? _tickTimer;

  static DateTime? _lastScheduledAt;
  static String? _lastGuideProgId;
  static bool _isSwitching = false;

  /// The guide has a hole here, or has run out: nothing was on air when it was
  /// last looked at.
  static bool _inGap = false;

  /// Until when the tick leaves the guide alone. A programme that is not on
  /// air stays that way for as long as a hole in the guide lasts, or for as
  /// long as this device's clock is ahead of the server's, and every tick of
  /// it fetched the whole channel list again.
  static DateTime? _notBefore;

  /// How long a look that found no programme coming up either is good for.
  static const _gapLook = Duration(minutes: 5);

  /// How soon the guide is asked again after it did not answer.
  static const _retryAfter = Duration(seconds: 15);
  final ChannelModel channel;

  final bool isNativePlayerBackend;

  final ChannelProgram? currentProgram;

  ChannelProgram? get playingProgram => currentProgram ?? channel.iCurrentProgram;

  @override
  ItemBaseModel get item => playingProgram?.toItemBaseModel() ?? channel;

  final Duration? position;
  final Duration? duration;

  TvPlaybackModel({
    required this.channel,
    super.playbackInfo,
    required super.item,
    this.position,
    this.duration,
    this.currentProgram,
    this.isNativePlayerBackend = false,
    super.media,
    super.queue,
    super.playbackQueue,
    super.queueSource,
  });

  /// Follows the programme on air. What the last channel showed goes first:
  /// a channel without guide data has no programme to show progress of.
  void startTracking(Ref ref) {
    _stopTimers();
    ref.read(liveProgrammeProgressProvider.notifier).state = null;
    _switchProgram(ref);

    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) => _tick(ref));
  }

  /// Stops following the programme; with [ref], also forgets where in it
  /// live TV was (the next [startTracking] does so either way).
  void stopTracking([Ref? ref]) {
    _stopTimers();
    _isSwitching = false;
    _lastGuideProgId = null;
    if (ref != null) ref.read(liveProgrammeProgressProvider.notifier).state = null;
  }

  @override
  void dispose() {
    stopTracking();
  }

  void _stopTimers() {
    _tickTimer?.cancel();
    _tickTimer = null;
    _refreshTimer?.cancel();
    _refreshTimer = null;
    _lastScheduledAt = null;
    _inGap = false;
    _notBefore = null;
  }

  void _tick(Ref ref) {
    final model = ref.read(playBackModel);
    if (model is! TvPlaybackModel) {
      _stopTimers();
      return;
    }

    final currentProgram = model.playingProgram;
    if (currentProgram == null || !ref.read(mediaPlaybackProvider).playing) {
      return;
    }

    final now = DateTime.now();

    if (!_isProgramValid(currentProgram, now)) {
      if (_notBefore?.isAfter(now) != true) _switchProgram(ref);
      return;
    }

    final start = currentProgram.startDate;
    final end = currentProgram.endDate;
    final newPosition = now.isBefore(start) ? Duration.zero : now.difference(start);
    final newDuration = end.difference(start);

    ref.read(liveProgrammeProgressProvider.notifier).state = (position: newPosition, duration: newDuration);
  }

  bool _isProgramValid(ChannelProgram program, DateTime now) {
    return now.isAfter(program.startDate) && now.isBefore(program.endDate);
  }

  Future<void> _switchProgram(Ref ref) async {
    if (_isSwitching) return;
    _isSwitching = true;
    _notBefore = DateTime.now().add(_retryAfter);
    try {
      final currentModel = ref.read(playBackModel);
      if (currentModel is! TvPlaybackModel) {
        return;
      }

      // Looking again in a gap, only this channel's programmes: the channels
      // are the ones of a moment ago, and fetching them empties the rows of a
      // guide that is open.
      final wasInGap = _inGap;
      final liveTv = ref.read(liveTvProvider.notifier);
      final tempState = wasInGap ? ref.read(liveTvProvider) : await liveTv.fetchDashboard();
      final updatedChannel =
          tempState.channels.firstWhereOrNull((c) => c.id == currentModel.channel.id) ?? currentModel.channel;
      final askedAt = DateTime.now();
      final currentChannelPrograms = wasInGap
          ? await liveTv.fetchProgramsForChannel(updatedChannel.copyChannelWith(startDate: askedAt, endDate: askedAt))
          : await liveTv.fetchPrograms(updatedChannel);

      final now = DateTime.now();
      final onAir = [?updatedChannel.iCurrentProgram, ...currentChannelPrograms]
          .firstWhereOrNull((program) => _isProgramValid(program, now));
      final next = currentChannelPrograms
          .where((program) => program.startDate.isAfter(now))
          .sortedBy((program) => program.startDate)
          .firstOrNull;
      // In a gap the one coming up is shown, if there is one; never one that
      // has ended.
      final prog = onAir ?? next;
      final channelWithPrograms = (prog == null ? updatedChannel.withoutProgress() : updatedChannel)
          .copyChannelWith(programs: currentChannelPrograms);

      final start = prog?.startDate ?? now;
      final end = prog?.endDate ?? now;
      final newPosition = now.isBefore(start) ? Duration.zero : now.difference(start);
      final newDuration = end.difference(start);

      // Re-read in case model changed during async operations
      final latestModel = ref.read(playBackModel);
      if (latestModel is! TvPlaybackModel) {
        _stopTimers();
        return;
      }

      final newModel = latestModel.copyWith(
        channel: channelWithPrograms,
        currentProgram: prog,
        noProgram: prog == null,
        position: newPosition,
        duration: newDuration,
      );

      ref.read(playBackModel.notifier).update((state) => newModel);
      ref.read(liveProgrammeProgressProvider.notifier).state =
          prog == null ? null : (position: newPosition, duration: newDuration);

      _inGap = onAir == null;
      final lookAt = onAir?.endDate ?? next?.startDate ?? now.add(_gapLook);
      _notBefore = lookAt;
      _scheduleRefreshAt(lookAt, ref);

      // Still nothing: the native player's guide has been told so already.
      if (wasInGap && prog == null) return;
      await _sendNativeGuideUpdate(ref, prog, channelWithPrograms, tempState, latestModel.isNativePlayerBackend);
    } catch (_) {
      // Not left to the tick: in a gap with no programme to show it has
      // nothing to go by.
      if (_tickTimer != null) _scheduleRefreshAt(DateTime.now().add(_retryAfter), ref);
      rethrow;
    } finally {
      _isSwitching = false;
    }
  }

  Future<void> _sendNativeGuideUpdate(
    Ref ref,
    ChannelProgram? prog,
    ChannelModel channelWithPrograms,
    LiveTvModel tempState,
    bool isNativePlayerBackend,
  ) async {
    if (!isNativePlayerBackend || tempState.channels.isEmpty) {
      return;
    }

    if (prog?.id != null && _lastGuideProgId == prog?.id) {
      return;
    }

    final context = ref.read(localizationContextProvider);

    var guideProgram = prog != null
        ? GuideProgram(
            id: prog.id,
            channelId: channelWithPrograms.id,
            name: prog.name,
            startMs: prog.startDate.millisecondsSinceEpoch,
            endMs: prog.endDate.millisecondsSinceEpoch,
            overview: prog.overview,
            primaryPoster: prog.images?.primary?.path,
            subTitle: context != null ? prog.subLabel(context.localized) : null,
          )
        : null;

    final newGuide = TVGuideModel(
      currentProgram: guideProgram,
      channels: tempState.channels.map(
        (e) {
          final isCurrentChannel = e.id == channelWithPrograms.id;
          return GuideChannel(
            channelId: e.id,
            name: e.name,
            logoUrl: e.images?.primary?.path,
            programs: isCurrentChannel
                ? channelWithPrograms.programs
                    .map((p) => GuideProgram(
                          id: p.id,
                          channelId: e.id,
                          name: p.name,
                          startMs: p.startDate.millisecondsSinceEpoch,
                          endMs: p.endDate.millisecondsSinceEpoch,
                          primaryPoster: p.images?.primary?.path,
                          overview: p.overview,
                          subTitle: context != null ? p.subLabel(context.localized) : null,
                        ))
                    .toList()
                : [],
            programsLoaded: isCurrentChannel,
          );
        },
      ).toList(),
      startMs: tempState.startDate.millisecondsSinceEpoch,
      endMs: tempState.endDate.millisecondsSinceEpoch,
    );

    try {
      log("Sending TV Guide: ${newGuide.channels.length} channels, current program: ${newGuide.currentProgram?.name}");
      VideoPlayerApi().sendTVGuideModel(newGuide);
    } catch (e, stackTrace) {
      log(e.toString(), stackTrace: stackTrace);
    }
  }

  void _scheduleRefreshAt(DateTime at, Ref ref) {
    if (_lastScheduledAt != null && _lastScheduledAt!.isAtSameMomentAs(at)) {
      return;
    }

    _refreshTimer?.cancel();
    _lastScheduledAt = at;

    final now = DateTime.now();
    final delay = at.isBefore(now) ? const Duration(seconds: 1) : at.difference(now) + const Duration(seconds: 1);

    _refreshTimer = Timer(delay, () {
      _lastScheduledAt = null;
      // Paused, the programme that ended stays: the tick looks for the one on
      // air once it plays again, rather than this at every one missed.
      final model = ref.read(playBackModel);
      final program = model is TvPlaybackModel ? model.playingProgram : null;
      final ended = program != null && !program.endDate.isAfter(DateTime.now());
      if (ended && !ref.read(mediaPlaybackProvider).playing) return;
      _switchProgram(ref);
    });
  }

  @override
  Future<PlaybackModel?> updatePlaybackPosition(Duration position, bool isPlaying, Ref ref) async {
    try {
      // Without a position: a channel has no place to resume at.
      final volume = reportedVolume(ref);
      await ref.read(jellyApiProvider).sessionsPlayingProgressPost(
            body: PlaybackProgressInfo(
              canSeek: true,
              itemId: item.id,
              mediaSourceId: item.id,
              playSessionId: playbackInfo?.playSessionId,
              subtitleStreamIndex: serverSubtitleIndex(item.streamModel?.defaultSubStreamIndex),
              audioStreamIndex: item.streamModel?.defaultAudioStreamIndex,
              volumeLevel: volume,
              playMethod: PlayMethod.directplay,
              isMuted: volume == 0,
              isPaused: !isPlaying,
              repeatMode: RepeatMode.repeatall,
            ),
          );
    } catch (error) {
      log('Could not report live TV: $error');
    }
    return this;
  }

  @override
  Future<PlaybackModel?> playbackStarted(Duration position, Ref ref) async {
    if (_tickTimer == null) {
      startTracking(ref);
    }
    final volume = reportedVolume(ref);
    await ref.read(jellyApiProvider).sessionsPlayingPost(
          body: PlaybackStartInfo(
            canSeek: true,
            itemId: item.id,
            mediaSourceId: item.id,
            playSessionId: playbackInfo?.playSessionId,
            subtitleStreamIndex: serverSubtitleIndex(item.streamModel?.defaultSubStreamIndex),
            audioStreamIndex: item.streamModel?.defaultAudioStreamIndex,
            volumeLevel: volume,
            playMethod: PlayMethod.directplay,
            isMuted: volume == 0,
            isPaused: false,
            repeatMode: RepeatMode.repeatall,
          ),
        );
    return this;
  }

  @override
  Future<PlaybackModel?> playbackStopped(Duration position, Duration? totalDuration, Ref ref) async {
    stopTracking(ref);

    await ref.read(jellyApiProvider).sessionsPlayingStoppedPost(
          body: PlaybackStopInfo(
            itemId: item.id,
            mediaSourceId: item.id,
            playSessionId: playbackInfo?.playSessionId,
          ),
        );
    return this;
  }

  @override
  List<SubStreamModel>? get subStreams => null;

  @override
  List<AudioStreamModel>? get audioStreams => null;

  @override
  PlaybackModel? updateUserData(UserData userData) {
    return copyWith(
      item: item.copyWith(
        userData: userData,
      ),
    );
  }

  @override
  Future<PlaybackModel>? setAudio(AudioStreamModel? model, MediaControlsWrapper player) async => this;

  @override
  Future<PlaybackModel>? setQualityOption(Map<Bitrate, bool> map) async => this;

  @override
  Future<PlaybackModel>? setSubtitle(SubStreamModel? model, MediaControlsWrapper player) async => this;

  @override
  PlaybackModel updatePlaybackQueue(PlaybackQueueState newQueue) => copyWith(playbackQueue: newQueue);

  @override
  PlaybackModel copyWith({
    ChannelModel? channel,
    ChannelProgram? currentProgram,

    /// Lets go of the programme, which a null [currentProgram] keeps.
    bool noProgram = false,
    bool? isNativePlayerBackend,
    PlaybackInfoResponse? playbackInfo,
    ItemBaseModel? item,
    Duration? position,
    Duration? duration,
    Media? media,
    List<ItemBaseModel>? queue,
    PlaybackQueueState? playbackQueue,
    PlaybackQueueSource? queueSource,
  }) =>
      TvPlaybackModel(
        channel: channel ?? this.channel,
        currentProgram: noProgram ? null : currentProgram ?? this.currentProgram,
        isNativePlayerBackend: isNativePlayerBackend ?? this.isNativePlayerBackend,
        playbackInfo: playbackInfo ?? this.playbackInfo,
        item: item ?? this.item,
        position: position ?? this.position,
        duration: duration ?? this.duration,
        media: media ?? this.media,
        queue: queue ?? this.queue,
        playbackQueue: playbackQueue ?? this.playbackQueue,
        queueSource: queueSource ?? this.queueSource,
      );
}
