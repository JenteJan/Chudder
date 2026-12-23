import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import 'package:clock/clock.dart' as time;
import 'package:logging/logging.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/subtitle_settings_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/screens/video_player/components/casting_placeholder.dart';
import 'package:chudder/wrappers/players/base_player.dart';
import 'package:chudder/wrappers/players/cast/cast_media_link.dart';
import 'package:chudder/wrappers/players/cast/cast_message_transport.dart';
import 'package:chudder/wrappers/players/cast/jellyfin_cast_protocol.dart';
import 'package:chudder/wrappers/players/cast/remote_stream.dart';
import 'package:chudder/wrappers/players/local_media_proxy.dart';
import 'package:chudder/wrappers/players/player_states.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

final _log = Logger('Cast.original');

/// Drives a Chromecast through Google's own receiver, which plays files as
/// they are: Matroska, HEVC, HDR, where Jellyfin's receiver has the server
/// encode them. This app picks the stream, hands it over through its own
/// proxy (so the sign-in stays off the device, whose status anyone on the
/// network can read) and reports the progress.
class CastMediaPlayer extends BasePlayer implements RemotePlayer, RemoteStreamPlayer {
  CastMediaPlayer(
    this._link,
    this.deviceName, {
    required RemoteStreamBuilder streamBuilder,
    this.image,
    this.deviceHost,
    this.media,
    this.subtitleBuilder,
    this.knownDuration,
    this.onSessionEnded,
    RemoteStreamLadder? ladder,
    int? initialAudioStreamIndex,
    int? initialSubtitleStreamIndex,
    int? initialMaxBitrate,
    SubtitleSettingsModel subtitleStyle = const SubtitleSettingsModel(),
  }) : _streamBuilder = streamBuilder,
       _subtitleStyle = subtitleStyle,
       _ladder = ladder ?? RemoteStreamLadder(),
       _audioStreamIndex = initialAudioStreamIndex,
       _subtitleStreamIndex = initialSubtitleStreamIndex,
       _maxBitrate = initialMaxBitrate;

  final CastMediaLink _link;

  @override
  final String deviceName;
  final RemoteStreamBuilder _streamBuilder;
  final ImageProvider? image;

  /// The device's address, where known: the proxy answers on that network.
  final String? deviceHost;
  final RemoteMedia? Function()? media;
  final RemoteSubtitleBuilder? subtitleBuilder;
  final Duration? Function()? knownDuration;
  final void Function()? onSessionEnded;

  /// How long a stream may take to begin before the next is tried.
  @visibleForTesting
  Duration startLimit = const Duration(seconds: 20);

  /// The same for a conversion, which the server has to start first.
  @visibleForTesting
  Duration conversionStartLimit = const Duration(seconds: 45);

  /// What is left of a film that is over, at most: the credits a device skips
  /// or counts differently.
  static const endedEarly = Duration(seconds: 30);

  final LocalMediaProxy _proxy = LocalMediaProxy();
  final RemoteStreamLadder _ladder;
  final StreamController<PlayerState> _states = StreamController.broadcast();
  final List<StreamSubscription<Object?>> _subs = [];

  int? _audioStreamIndex;
  int? _subtitleStreamIndex;
  bool _subtitlePicked = false;
  SubtitleSettingsModel _subtitleStyle;
  int? _maxBitrate;

  /// Counts loads; whatever an earlier one still does is void.
  int _load = 0;

  /// Position in the item where the stream on the device begins.
  Duration _offset = Duration.zero;
  Duration _startedAt = Duration.zero;

  /// Where the item was asked to start. A stream on the film's own clock
  /// begins a little before it, and [_startedAt] is then where that is.
  Duration _askedAt = Duration.zero;
  bool _filmTimes = false;
  bool _loaded = false;
  bool _began = false;
  bool _audioOnly = false;
  bool _hasSubtitleTrack = false;
  bool _wantsPlay = true;

  /// The subtitle was put off before the device had the stream it goes with.
  bool _hideOnceSettled = false;

  /// Where a seek was sent, and when: what was said before it comes later.
  Duration? _seekedTo;
  DateTime? _seekedAt;

  /// Play or pause was asked for while the device still loaded, when it takes
  /// neither.
  bool _askedWhileLoading = false;

  /// The device has said that what was loaded plays or stands still.
  bool _settled = false;
  bool _ended = false;
  bool _closed = false;

  /// The device never tells of a picture, not even for what every one plays.
  bool _pictureUntold = false;
  Timer? _startWatch;

  /// Whether a stream is on its way: from [loadVideo] until the device has it.
  bool _loading = false;

  /// The device has said anything at all about what it was handed.
  bool _heard = false;

  final _retries = RemoteStreamRetries();
  Timer? _breakDelay;
  Timer? _stallWatch;

  /// How long the device may wait for more of a stream that played.
  @visibleForTesting
  Duration stallLimit = const Duration(seconds: 45);
  Timer? _seekDelay;
  Duration? _seekTarget;

  @override
  Stream<PlayerState> get stateStream => _states.stream;

  // The receiver only fetches a stream: this app reports for it.
  @override
  bool get reportsOwnProgress => false;

  @override
  bool? get transcoding => _loaded ? _ladder.current?.transcoding : null;

  @override
  int? get remoteVolumeLevel => switch (_link.volumeLevel) {
    final level? => (level * 100).round(),
    null => null,
  };

  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => _link.volumeControl;

  // The stream goes through this app, so it ends with it.
  @override
  bool get canLeavePlaying => false;

  @override
  bool get supportsPlaybackRate => false;

  @override
  Future<void> init(VideoPlayerSettingsModel settings) async {
    _subs.add(_link.status.listen(_onStatus));
    _subs.add(
      _link.linkEvents.listen((event) {
        if (event == CastLinkEvent.ended) _signalEnded('the session is over');
      }),
    );
    unawaited(_link.refreshVolumeControl());
  }

  @override
  Future<void> open(BuildContext context) async {}

  void _update({bool? playing, bool? buffering, bool? completed, bool? error, Duration? position, Duration? duration}) {
    lastState = lastState.update(
      playing: playing,
      buffering: buffering,
      completed: completed,
      error: error,
      position: position,
      duration: duration,
    );
    if (!_states.isClosed) _states.add(lastState);
  }

  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async {
    final load = ++_load;
    _seekDelay?.cancel();
    _seekTarget = null;
    _startWatch?.cancel();
    _stallWatch?.cancel();
    _breakDelay?.cancel();
    _loaded = false;
    _loading = true;
    _heard = false;
    _began = false;
    _settled = false;
    _hideOnceSettled = false;
    _seekedTo = null;
    _askedWhileLoading = false;
    _wantsPlay = play;
    _startedAt = startPosition;
    _askedAt = startPosition;
    _update(buffering: true, playing: play, position: startPosition, completed: false, error: false);

    final stream = await _ladder.open(
      (step) => _streamBuilder(
        audioStreamIndex: _audioStreamIndex,
        subtitleStreamIndex: _subtitleStreamIndex,
        maxBitrate: _maxBitrate,
        startPosition: startPosition,
        step: step,
        subtitlePicked: _subtitlePicked,
      ),
    );
    if (load != _load || _closed) return;
    if (stream == null) {
      if (_retries.devicePlays && _tryAgain(startPosition, 'the server gave no stream')) return;
      return _giveUp('the server has no stream');
    }
    _subtitleStreamIndex = stream.subtitleStreamIndex ?? _subtitleStreamIndex;
    final served = await _proxy.start(stream.url, rendererHost: deviceHost, rendererPort: 8009);
    if (load != _load || _closed) return;
    if (served == null) return _giveUp('this device has no address on the network');

    final about = media?.call();
    final base = Uri.parse(served);
    String? vttUrl;
    _proxy.subtitleUpstreamUrl = null;
    _proxy.subtitleText = null;
    final subtitle = _subtitleStreamIndex;
    if (!stream.drawsSubtitle && subtitle != null && subtitle >= 0 && subtitleBuilder != null) {
      final sidecar = await subtitleBuilder!(subtitle);
      if (load != _load || _closed) return;
      if (sidecar != null) {
        _proxy.subtitleUpstreamUrl = sidecar.url;
        _proxy.subtitleText = sidecar.text;
        _proxy.subtitleStart = stream.startOffset;
        vttUrl = _proxy.vttUrlFor(base);
      }
    }
    _proxy.artUpstreamUrl = about?.artUrl;
    _audioOnly = about?.audio ?? false;
    _hasSubtitleTrack = vttUrl != null;
    _offset = stream.startOffset;
    _filmTimes = stream.filmTimes;
    final runtime = knownDuration?.call();
    final length = runtime == null || runtime <= stream.startOffset ? null : runtime - stream.startOffset;
    _loaded = true;
    _loading = false;
    _log.info(
      'Loading on "$deviceName" from ${startPosition.inSeconds}s: '
      '${stream.transcoding ? 'converted (${stream.step.name})' : 'the original file'}, ${_proxy.contentType}',
    );
    _askedWhileLoading = false;
    _startWatch = Timer(stream.transcoding ? conversionStartLimit : startLimit, () => _failed('it never began', certain: false));
    await _link.load(
      CastMediaLoad(
        url: served,
        contentType: _proxy.contentType,
        title: about?.title ?? 'Chudder',
        subtitle: about?.artist,
        artUrl: about?.artUrl == null ? null : _proxy.artUrlFor(base),
        vttUrl: vttUrl,
        textStyle: vttUrl == null ? null : receiverTextTrackStyle(_subtitleStyle),
        duration: length,
        start: stream.transcoding && !stream.filmTimes ? Duration.zero : (stream.begins ?? startPosition),
        play: _wantsPlay,
        audio: _audioOnly,
      ),
    );
  }

  void _onStatus(CastMediaStatus status) {
    if (!_loaded || _closed) return;
    _heard = true;
    final position = status.position == null ? null : _offset + status.position!;
    if (status.state != CastMediaState.buffering) _stallWatch?.cancel();
    if (_catchesUp(status.state)) return;
    _noteTheirs(status.state);
    switch (status.state) {
      case CastMediaState.failed:
        _failed('error ${status.error ?? 'unknown'}');
      case CastMediaState.finished:
        // A conversion the server broke off ends like a film that is over:
        // that marked it watched and put on the next episode.
        final whole = knownDuration?.call();
        final left = whole == null ? Duration.zero : whole - (_seekTarget ?? lastState.position);
        if (left > endedEarly) return _failed('it ended ${left.inSeconds}s before the end');
        _loaded = false;
        _startWatch?.cancel();
        final total = lastState.duration;
        _update(playing: false, buffering: false, completed: true, position: total > Duration.zero ? total : null);
      case CastMediaState.stopped:
        // Ours are off the books before the receiver confirms them, so this
        // is the television's remote or another phone.
        _signalEnded('stopped on the device');
      case CastMediaState.playing:
        if (_filmTimes && !_began && position != null) {
          // Its first position is where it begins - or 0:00, still before it
          // has the stream.
          final since = position - _startedAt;
          if (since.isNegative || since > const Duration(seconds: 5)) _startedAt = position;
        }
        final under = position == null ? Duration.zero : position - _startedAt;
        if (under > const Duration(milliseconds: 200)) {
          _began = true;
          _startWatch?.cancel();
        }
        if (_missesPicture(status, under)) return;
        // Past the moment a missing picture would have shown.
        if (under > const Duration(seconds: 4)) _ladder.played();
        _retries.played(_ladder.current?.step, under);
        _report(status, position, playing: true, buffering: !_began);
      case CastMediaState.paused:
        _startWatch?.cancel();
        _report(status, position, playing: false, buffering: false);
      case CastMediaState.buffering || CastMediaState.loading:
        // A connection can die without a word: then nothing comes any more and
        // the device waits for ever.
        if (_began && !(_stallWatch?.isActive ?? false)) {
          _stallWatch = Timer(stallLimit, () => _failed('it waits for more of it'));
        }
        _report(status, position, buffering: true);
    }
  }

  /// When play or pause was last sent: what the device says just after may be
  /// from before it.
  DateTime? _commandedAt;

  /// Paused or resumed with the television's own remote: that is what counts
  /// from then on, or the next stream undid it.
  void _noteTheirs(CastMediaState state) {
    if (!_began || (state != CastMediaState.playing && state != CastMediaState.paused)) return;
    final sent = _commandedAt;
    if (sent != null && time.clock.now().difference(sent) < const Duration(seconds: 5)) return;
    _wantsPlay = state == CastMediaState.playing;
  }

  /// Has the device do what was asked for while it loaded, once it can.
  bool _catchesUp(CastMediaState state) {
    if (_settled || (state != CastMediaState.playing && state != CastMediaState.paused)) return false;
    _settled = true;
    if (_hideOnceSettled) unawaited(_link.showSubtitles(false));
    if (!_askedWhileLoading || (state == CastMediaState.playing) == _wantsPlay) return false;
    unawaited(_wantsPlay ? _link.play() : _link.pause());
    return true;
  }

  void _report(CastMediaStatus status, Duration? position, {bool? playing, required bool buffering}) => _update(
    playing: playing,
    buffering: buffering,
    // While a seek waits to be sent the device still says where it was, and
    // one that has yet to begin on the film's clock says 0:00.
    position: _seekTarget == null && (_began || !_filmTimes) && !_beforeSeek(position) ? position : null,
    duration: knownDuration?.call() ?? (status.duration == null ? null : _offset + status.duration!),
    error: false,
  );

  bool _beforeSeek(Duration? position) {
    final to = _seekedTo;
    if (to == null || position == null) return false;
    return (position - to).abs() > const Duration(seconds: 10) &&
        time.clock.now().difference(_seekedAt!) < const Duration(seconds: 8);
  }

  /// A codec the device lacks plays with its sound and a black screen, and
  /// nothing reports it - except that no picture is told of.
  bool _missesPicture(CastMediaStatus status, Duration under) {
    if (status.hasPicture ?? true) return false;
    if (_audioOnly || _pictureUntold || under < const Duration(seconds: 3)) return false;
    if (_ladder.current?.step.next == null) {
      _pictureUntold = true;
      return false;
    }
    _failed('it shows no picture');
    return true;
  }

  void _failed(String why, {bool certain = true}) {
    if (!_loaded || _closed) return;
    _loaded = false;
    _startWatch?.cancel();
    final tried = _ladder.current;
    _log.info('"$deviceName" does not play this (${tried?.format ?? 'unknown format'}, ${tried?.step.name}): $why');
    final from = _seekTarget ?? (_began ? lastState.position : _askedAt);
    // What has played before broke off because of the network or the server,
    // not the file; and one never heard of may not have got there.
    final can = _retries.playedStep == tried?.step || _ladder.hasPlayed;
    // A conversion that is slow to begin gets a second chance before the
    // picture pays for it.
    final slow = !certain && (tried?.transcoding ?? false);
    if ((!_heard || (slow || can && !certain ? _retries.slowStart() : can)) && _tryAgain(from, why)) return;
    if (_ladder.failed(certain: certain)) {
      unawaited(loadVideo('', _wantsPlay, startPosition: from));
    } else {
      _giveUp(why);
    }
  }

  /// Hands the same stream over again from [from], sooner or later; false
  /// when that was done often enough.
  bool _tryAgain(Duration from, String why) {
    final delay = _retries.next(from, began: _began);
    if (delay == null) return false;
    _log.info('$why - again from ${from.inSeconds}s in ${delay.inSeconds}s');
    _loaded = false;
    _loading = true;
    _askedAt = from;
    _began = false;
    _update(buffering: true, playing: _wantsPlay, position: from);
    _breakDelay?.cancel();
    if (delay == Duration.zero) {
      unawaited(loadVideo('', _wantsPlay, startPosition: from));
    } else {
      _breakDelay = Timer(delay, () => loadVideo('', _wantsPlay, startPosition: _askedAt));
    }
    return true;
  }

  void _giveUp(String why) {
    _log.warning('Nothing "$deviceName" plays: $why');
    _loaded = false;
    _loading = false;
    _update(buffering: false, playing: false, error: true);
  }

  void _signalEnded(String why) {
    if (_ended || _closed) return;
    _ended = true;
    _load++;
    _loaded = false;
    _loading = false;
    _startWatch?.cancel();
    _stallWatch?.cancel();
    _breakDelay?.cancel();
    _seekDelay?.cancel();
    _log.info('Session ended: $why');
    onSessionEnded?.call();
  }

  @override
  Future<void> play() async {
    _wantsPlay = true;
    _commandedAt = time.clock.now();
    _askedWhileLoading = !_settled;
    if (!_loaded && !_loading && lastState.error) {
      // Nothing is on the device any more: from where it was, afresh.
      _retries.tryAfresh();
      return loadVideo('', true, startPosition: lastState.position);
    }
    if (_loading) _update(playing: true);
    if (!_loaded) return;
    _update(playing: true);
    await _link.play();
  }

  @override
  Future<void> pause() async {
    _wantsPlay = false;
    _commandedAt = time.clock.now();
    _askedWhileLoading = !_settled;
    if (_loading) _update(playing: false);
    if (!_loaded) return;
    _update(playing: false);
    await _link.pause();
  }

  @override
  Future<void> playOrPause() => lastState.playing ? pause() : play();

  @override
  Future<void> stop() async {
    _load++;
    _startWatch?.cancel();
    _stallWatch?.cancel();
    _breakDelay?.cancel();
    _seekDelay?.cancel();
    final loaded = _loaded;
    _loaded = false;
    _loading = false;
    if (loaded) await _link.stop();
    _update(playing: false, buffering: false);
  }

  @override
  Future<void> seek(Duration position) async {
    if (!_loaded && !_loading) return;
    final target = position < Duration.zero ? Duration.zero : position;
    _seekTarget = target;
    _update(position: target, buffering: true);
    _seekDelay?.cancel();
    // A conversion is not seekable: it starts again at the target, once the
    // presses have settled.
    final converted = _ladder.current?.transcoding ?? false;
    _seekDelay = Timer(Duration(milliseconds: converted ? 700 : 150), () async {
      _seekTarget = null;
      if ((!_loaded && !_loading) || _closed) return;
      if (converted || !_loaded) {
        await loadVideo('', _wantsPlay, startPosition: target);
      } else {
        _startedAt = target;
        _askedAt = target;
        _seekedTo = target;
        _seekedAt = time.clock.now();
        await _link.seek(target);
      }
    });
  }

  @override
  Future<void> setVolume(double volume) => _link.setVolume((volume > 1 ? volume / 100 : volume).clamp(0.0, 1.0));

  @override
  Future<void> setSpeed(double speed) async {}

  @override
  Future<void> loop(bool loop) async {}

  @override
  Future<int> setAudioTrack(AudioStreamModel? model, PlaybackModel playbackModel) async {
    if (model == null) return _audioStreamIndex ?? -1;
    if (model.index != _audioStreamIndex) {
      _audioStreamIndex = model.index;
      await _reload();
    }
    return model.index;
  }

  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async {
    if (model == null) return _subtitleStreamIndex ?? -1;
    final before = _subtitleStreamIndex;
    if (model.index == before) return model.index;
    _subtitleStreamIndex = model.index;
    _subtitlePicked = true;
    // Off is the one change the device makes itself.
    if (model.index < 0 && _hasSubtitleTrack && _loaded) {
      _hideOnceSettled = !_settled;
      if (_settled) await _link.showSubtitles(false);
    } else if (model.index >= 0 || (before ?? -1) >= 0) {
      await _reload();
    }
    return model.index;
  }

  @override
  void updateTrackSelection({int? audioStreamIndex, int? subtitleStreamIndex, int? maxBitrate}) {
    _ladder.newItem();
    _retries.newItem();
    _maxBitrate = maxBitrate;
    _audioStreamIndex = audioStreamIndex;
    _subtitleStreamIndex = subtitleStreamIndex;
    _subtitlePicked = false;
  }

  @override
  void applySubtitleSettings(SubtitleSettingsModel settings) {
    if (settings == _subtitleStyle) return;
    _subtitleStyle = settings;
    if (_loaded && _hasSubtitleTrack) unawaited(_link.styleSubtitles(receiverTextTrackStyle(settings)));
  }

  Future<void> setMaxBitrate(int? maxBitrate) async {
    if (_maxBitrate == maxBitrate) return;
    _maxBitrate = maxBitrate;
    await _reload();
  }

  Future<void> _reload() async {
    // Also while the stream before is still on its way, which has the old
    // choice in it.
    if (_loaded || _loading) await loadVideo('', _wantsPlay, startPosition: _seekTarget ?? lastState.position);
  }

  @override
  Future<Uint8List?> takeScreenshot() async => null;

  @override
  Widget? subtitles(bool showOverlay, {GlobalKey? controlsKey}) => null;

  @override
  Widget? videoWidget(Key key, BoxFit fit, {FilterQuality filterQuality = FilterQuality.low}) =>
      CastingPlaceholder(key: key, deviceName: deviceName, image: image);

  @override
  Future<void> leave() => dispose();

  @override
  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    _load++;
    _startWatch?.cancel();
    _stallWatch?.cancel();
    _breakDelay?.cancel();
    _seekDelay?.cancel();
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    // Not when someone else took the device: theirs would stop.
    await _link.close(stopReceiver: !_ended);
    await _proxy.stop();
    await _states.close();
  }
}
