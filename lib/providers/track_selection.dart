import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/providers/subtitles/local_subtitles_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';

final _log = Logger('Playback');

/// Switches what plays to [audio]: the player's track, the playback's model,
/// and the stream from the server where that has to change. Local-only in a
/// SyncPlay group, so the group is not paused for a track change.
///
/// The one way to switch audio, for the player's picker, the system's media
/// controls and remote control alike. Carried out by [TrackSwitcher], which
/// outlives whatever asked: a picker closed while the server is still being
/// asked does not take the switch with it. Done when the switch is.
Future<void> selectAudioTrack(ProviderReader read, AudioStreamModel audio) =>
    read(trackSwitchProvider.notifier).selectAudio(audio);

/// Switches what plays to [subtitle], as [selectAudioTrack] does audio. A file
/// on this device is the player's alone: there is nothing for the server to
/// set up, and asking it could start a transcode.
///
/// [again]: picked even when it is the track playing, for the stream to be
/// asked for anew (a picture track the server is now to draw in).
Future<void> selectSubtitleTrack(ProviderReader read, SubStreamModel subtitle, {bool again = false}) =>
    read(trackSwitchProvider.notifier).selectSubtitle(subtitle, again: again);

/// The subtitle picked for [model] (-1: none): the one asked for while a
/// switch is under way, else the one playing. What a picker ticks and the
/// subtitle key toggles from, so a press made before the last switch is done
/// sees that switch.
int pickedSubtitleIndex(PlaybackModel? model, PendingTrackPicks pending) =>
    pending.subtitleFor(model)?.index ?? model?.mediaStreams?.defaultSubStreamIndex ?? -1;

/// The audio track picked for [model], as [pickedSubtitleIndex] has it.
int? pickedAudioIndex(PlaybackModel? model, PendingTrackPicks pending) =>
    pending.audioFor(model)?.index ?? model?.mediaStreams?.defaultAudioStreamIndex;

/// The subtitle key: off when a subtitle is on, else back on - the one on
/// last ([lastOn]), or the only one there is. Read from the last press's
/// pick while its switch is under way, so three quick presses are off, on,
/// off. Null when there is nothing to toggle; [ask] when there are several
/// subtitles and none was on before, for the caller to show the picker.
({int? lastOn, bool ask})? toggleSubtitles(ProviderReader read, {int? lastOn}) {
  final playbackModel = read(playBackModel);
  final subStreams = playbackModel?.subStreams;
  // A television can't be given a file kept on this device.
  final casting = read(videoPlayerProvider).isCasting;
  final available =
      subStreams?.where((s) => s.index != -1 && !(casting && s.isLocalFile)).toList() ?? const <SubStreamModel>[];
  if (subStreams == null || available.isEmpty) return null;

  final picked = pickedSubtitleIndex(playbackModel, read(trackSwitchProvider));
  final current = casting ? serverSubtitleIndex(picked) : picked;
  if (current != -1) {
    unawaited(selectSubtitleTrack(read, SubStreamModel.no()));
    return (lastOn: current, ask: false);
  }
  if (lastOn != null) {
    unawaited(selectSubtitleTrack(read, available.firstWhere((s) => s.index == lastOn, orElse: () => available.first)));
    return (lastOn: lastOn, ask: false);
  }
  if (available.length == 1) {
    unawaited(selectSubtitleTrack(read, available.first));
    return (lastOn: null, ask: false);
  }
  return (lastOn: null, ask: true);
}

/// The audio track of what plays with the server's [index], if there is one.
AudioStreamModel? audioTrackWithIndex(ProviderReader read, int index) =>
    read(playBackModel)?.audioStreams?.where((stream) => stream.index == index).firstOrNull;

/// The subtitle of what plays with the server's [index] (-1: none), if there
/// is one.
SubStreamModel? subtitleTrackWithIndex(ProviderReader read, int index) =>
    read(playBackModel)?.subStreams?.where((stream) => stream.index == index).firstOrNull;

/// The tracks asked for while a switch is under way; none when no switch is.
class PendingTrackPicks {
  const PendingTrackPicks({this.itemId, this.audio, this.subtitle});

  static const none = PendingTrackPicks();

  /// The item the picks are for.
  final String? itemId;
  final AudioStreamModel? audio;
  final SubStreamModel? subtitle;

  AudioStreamModel? audioFor(PlaybackModel? model) => model != null && model.item.id == itemId ? audio : null;
  SubStreamModel? subtitleFor(PlaybackModel? model) => model != null && model.item.id == itemId ? subtitle : null;
}

final trackSwitchProvider = NotifierProvider<TrackSwitcher, PendingTrackPicks>(TrackSwitcher.new);

/// A pick not yet made. [firm]: made even when it is the track playing -
/// asked for on its own rather than on the way through a run of presses.
/// [again]: the stream is asked for anew even when nothing changed.
class _Wish<T> {
  const _Wish(this.track, {required this.firm, this.again = false});
  final T track;
  final bool firm;
  final bool again;
}

/// What a stream from the server was asked for with: its address and the
/// tracks.
typedef _Asked = ({String? url, int? audio, int subtitle});

_Asked _askedFor(PlaybackModel model) => (
      url: model.media?.url,
      audio: model.mediaStreams?.defaultAudioStreamIndex,
      subtitle: model.mediaStreams?.defaultSubStreamIndex ?? -1,
    );

/// Carries out track switches one at a time, and of a quick run of them asks
/// the server for the stream once.
///
/// A switch is the player's pick and, for a stream from the server, the
/// stream asked for again: on a transcode, a load. Each switch used to run on
/// its own, from the playback model as it was when it was asked for, and in
/// the widget that asked: three presses of the subtitle key read the same old
/// state, so the second and the third both turned the subtitle on, each with
/// a load of its own; each wrote its old model back over the stream loaded
/// meanwhile; and a picker closed before the server answered dropped the
/// switch. Here a switch asked for while another runs waits for it, and the
/// picks are made on what plays by then. The stream is asked for once the
/// picks have stopped coming for a moment ([settle]), and not at all when
/// they came back to what it was asked for with.
///
/// Its state is what has been asked for and is not done yet; see
/// [pickedSubtitleIndex].
class TrackSwitcher extends Notifier<PendingTrackPicks> {
  @override
  PendingTrackPicks build() => PendingTrackPicks.none;

  /// How long the server is not asked after a pick, for a key pressed again
  /// meanwhile to be one switch with it.
  @visibleForTesting
  static Duration settle = const Duration(milliseconds: 350);

  _Wish<AudioStreamModel>? _audio;
  _Wish<SubStreamModel>? _subtitle;

  /// A pick made that the server has not been asked about yet.
  bool _reloadOwed = false;

  /// A pick made [_Wish.again].
  bool _askAgain = false;

  /// What the stream playing was asked for with.
  _Asked? _streamAsked;

  bool _hasPicks(PlaybackModel model) =>
      (_lastAudio == null || model.mediaStreams?.defaultAudioStreamIndex == _lastAudio!.track.index) &&
      (_lastSubtitle == null || (model.mediaStreams?.defaultSubStreamIndex ?? -1) == _lastSubtitle!.track.index);

  Completer<void>? _running;

  /// The last picks made in this run, made again where something else wrote
  /// the model meanwhile.
  _Wish<AudioStreamModel>? _lastAudio;
  _Wish<SubStreamModel>? _lastSubtitle;

  Future<void> selectAudio(AudioStreamModel audio) {
    final model = ref.read(playBackModel);
    if (model == null) return Future.value();
    _forgetOtherItem(model);
    _audio = _Wish(audio, firm: _running == null);
    state = PendingTrackPicks(itemId: model.item.id, audio: audio, subtitle: state.subtitle);
    return _run();
  }

  Future<void> selectSubtitle(SubStreamModel subtitle, {bool again = false}) {
    final model = ref.read(playBackModel);
    if (model == null) return Future.value();
    _forgetOtherItem(model);
    _subtitle = _Wish(subtitle, firm: again || _running == null, again: again);
    state = PendingTrackPicks(itemId: model.item.id, audio: state.audio, subtitle: subtitle);
    return _run();
  }

  void _forgetOtherItem(PlaybackModel model) {
    if (state.itemId == null || state.itemId == model.item.id) return;
    _audio = null;
    _subtitle = null;
    _lastAudio = null;
    _lastSubtitle = null;
    // A run going on carries on with this item, from what it plays.
    _reloadOwed = false;
    _askAgain = false;
    _streamAsked = _askedFor(model);
    state = PendingTrackPicks.none;
  }

  Future<void> _run() {
    final running = _running;
    if (running != null) return running.future;
    final done = _running = Completer<void>();
    unawaited(_work(done));
    return done.future;
  }

  Future<void> _work(Completer<void> done) async {
    try {
      final first = ref.read(playBackModel);
      _streamAsked = first == null ? null : _askedFor(first);
      while (_audio != null || _subtitle != null || _reloadOwed) {
        final model = ref.read(playBackModel);
        if (model == null || model.item.id != state.itemId) break;
        try {
          if (ref.read(isSyncPlayActiveProvider)) {
            await ref.read(syncPlayProvider.notifier).runLocalOnly(() => _step(model));
          } else {
            await _step(model);
          }
        } catch (error, stackTrace) {
          // A step that failed (the server not reached) ends that step only:
          // later picks still go. What the stream was asked with is not
          // known now, so the next pick asks whatever it is.
          _log.warning('Track switch failed: $error', error, stackTrace);
          _reloadOwed = false;
          _askAgain = false;
          _streamAsked = null;
        }
      }
    } catch (error, stackTrace) {
      _log.warning('Track switch failed: $error', error, stackTrace);
    } finally {
      _audio = null;
      _subtitle = null;
      _lastAudio = null;
      _lastSubtitle = null;
      _reloadOwed = false;
      _askAgain = false;
      _streamAsked = null;
      if (ref.mounted) state = PendingTrackPicks.none;
      _running = null;
      done.complete();
      // For the app this one is controlled from, which shows the tracks.
      if (ref.mounted) ref.read(videoPlayerProvider.notifier).reportNow();
    }
  }

  /// Makes the picks asked for so far on [model], and asks the server for
  /// the stream once no later pick has come for a moment.
  Future<void> _step(PlaybackModel model) async {
    final audio = _audio;
    final subtitle = _subtitle;
    _audio = null;
    _subtitle = null;
    final player = ref.read(videoPlayerProvider);

    // A pick that comes back to what plays, on the way through a run of
    // presses, is no pick.
    var picked = model;
    if (audio != null && (audio.firm || audio.track.index != model.defaultAudioStream?.index)) {
      _lastAudio = audio;
      picked = picked is TranscodePlaybackModel && !player.isCasting
          // The stream has only the track it was asked for: there is nothing
          // for the player to pick, the reload brings the new one. A device cast
          // to makes its own stream, and has to hear of it.
          ? picked.copyWith(mediaStreams: () => picked.mediaStreams?.copyWith(defaultAudioStreamIndex: audio.track.index))
          : await picked.setAudio(audio.track, player) ?? picked;
      _reloadOwed = true;
    }
    if (subtitle != null && (subtitle.firm || subtitle.track.index != model.defaultSubStream?.index)) {
      _lastSubtitle = subtitle;
      if (picked is TranscodePlaybackModel) {
        // Shown (or hidden) at once where the player can, without the server
        // waiting on it: the reload brings the stream with it anyway. The
        // player's own pick count drops a pick that a later one overtook.
        final current = picked;
        unawaited(player.setSubtitleTrack(subtitle.track, current).then<void>((_) {},
            onError: (Object error) => _log.warning('Subtitle pick on the player failed: $error')));
        picked = current.copyWith(
            mediaStreams: () => current.mediaStreams?.copyWith(defaultSubStreamIndex: subtitle.track.index));
      } else {
        picked = await picked.setSubtitle(subtitle.track, player) ?? picked;
      }
      if (!subtitle.track.isLocalFile) _reloadOwed = true;
      if (subtitle.again) _askAgain = true;
    }

    if (!identical(picked, model)) {
      final now = ref.read(playBackModel);
      if (!isSameStream(now, model)) {
        // Another stream was loaded while the player picked (a quality
        // switch, a recovery step): the picks went to the one before it, and
        // are made again on the new one unless a later pick replaced them.
        _reloadOwed = false;
        if (now == null || now.item.id != model.item.id) return;
        _streamAsked = _askedFor(now);
        _audio ??= audio == null ? null : _Wish(audio.track, firm: true);
        _subtitle ??= subtitle == null ? null : _Wish(subtitle.track, firm: true, again: subtitle.again);
        return;
      }
      // Only the tracks: what else came in meanwhile (the full item, a
      // refreshed subtitle list) stays.
      final streams = picked.mediaStreams;
      ref.read(playBackModel.notifier).update((now) => now == null || !isSameStream(now, model)
          ? now
          : withTracks(now, streams?.defaultAudioStreamIndex, streams?.defaultSubStreamIndex) ?? picked);
    }

    if (!_reloadOwed) return;
    await Future<void>.delayed(settle);
    // A later pick is made first, and the server asked once for all.
    if (_audio != null || _subtitle != null) return;
    _reloadOwed = false;
    final current = ref.read(playBackModel);
    if (current == null || current.item.id != model.item.id) return;
    if (!isSameStream(current, picked) || !_hasPicks(current)) {
      // Another load or a model written meanwhile (a quality step, a
      // recovery step) without these picks: made again on what plays now.
      if (!isSameStream(current, picked)) _streamAsked = _askedFor(current);
      _audio ??= _lastAudio == null ? null : _Wish(_lastAudio!.track, firm: true);
      _subtitle ??= _lastSubtitle == null
          ? null
          : _Wish(_lastSubtitle!.track, firm: true, again: _lastSubtitle!.again);
      return;
    }
    final again = _askAgain;
    _askAgain = false;
    // The picks came back to what the stream has: nothing to ask.
    if (!again && _askedFor(current) == _streamAsked) return;
    await ref.read(playbackModelHelper).shouldReload(
          current,
          isLocalTrackSwitch: true,
          playerHasPicks: !again,
        );
    final loaded = ref.read(playBackModel);
    _streamAsked = loaded == null ? null : _askedFor(loaded);
  }
}

/// [model] with the audio track [audio] and subtitle [subtitle] picked; null
/// for a kind of playback that has no such copy.
PlaybackModel? withTracks(PlaybackModel model, int? audio, int? subtitle) {
  MediaStreamsModel? tracks(MediaStreamsModel? streams) =>
      streams?.copyWith(defaultAudioStreamIndex: audio, defaultSubStreamIndex: subtitle);
  return switch (model) {
    TranscodePlaybackModel m => m.copyWith(mediaStreams: () => tracks(m.mediaStreams)),
    DirectPlaybackModel m => m.copyWith(mediaStreams: () => tracks(m.mediaStreams)),
    _ => null,
  };
}
