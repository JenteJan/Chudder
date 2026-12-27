import 'dart:async';
import 'dart:io' show Platform;

import 'package:clock/clock.dart' as time;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;

import 'package:flutter_chrome_cast/flutter_chrome_cast.dart';
import 'package:logging/logging.dart';

import 'package:chudder/wrappers/players/cast/cast_media_link.dart';
import 'package:chudder/wrappers/players/cast/cast_message_transport.dart';
import 'package:chudder/wrappers/players/cast/cast_session_start.dart';
import 'package:chudder/wrappers/players/jellyfin_cast_channel.dart';
import 'package:chudder/wrappers/players/jellyfin_cast_player.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

final _log = Logger('Cast.media.sdk');

/// The status in an [event] of [JellyfinCastChannel.mediaStatus], for the load
/// named [contentId]; null when it is about another one, or says nothing yet.
/// [seen] is whether that load was heard of before.
@visibleForTesting
CastMediaStatus? androidMediaStatus(Map<Object?, Object?> event, {required String contentId, required bool seen}) {
  if (event['error'] case final int error) {
    // The load before this one, given up for it.
    if (event['type'] == 'LOAD_CANCELLED') return null;
    return CastMediaStatus(CastMediaState.failed, error: error);
  }
  if (event['contentId'] != contentId) return null;
  // The numbers of the SDK's MediaStatus.
  final state = switch ((event['playerState'], event['idleReason'])) {
    (2, _) => CastMediaState.playing,
    (3, _) => CastMediaState.paused,
    (4, _) => CastMediaState.buffering,
    (5, _) => CastMediaState.loading,
    (1, 1) when seen => CastMediaState.finished,
    (1, 2) when seen => CastMediaState.stopped,
    (1, 4) => CastMediaState.failed,
    _ => null,
  };
  if (state == null) return null;
  Duration? time(String key) => switch (event[key]) {
    final int ms when ms >= 0 => Duration(milliseconds: ms),
    _ => null,
  };
  final duration = time('duration');
  return CastMediaStatus(
    state,
    position: time('position'),
    duration: duration == Duration.zero ? null : duration,
    hasPicture: event['picture'] as bool?,
  );
}

/// [CastMediaLink] over the Google Cast SDK, on phones and tablets.
class SdkCastMediaLink implements CastMediaLink {
  @visibleForTesting
  SdkCastMediaLink(GoogleCastDevice device, {required bool androidStatus})
    : _session = NativeCastTransport(device: device, reopen: _watchMedia) {
    if (androidStatus) {
      _subs.add(JellyfinCastChannel.instance.mediaStatus.listen(_onAndroidStatus));
      return;
    }
    // Only as the session began. What the television's remote does to it later
    // is not passed on.
    _volume = GoogleCastSessionManager.instance.currentSession?.currentDeviceVolume.toDouble();
    _subs.add(_client.mediaStatusStream.listen(_onStatus));
    _subs.add(
      _client.playerPositionStream.listen((position) {
        if (_state == CastMediaState.playing) _add(CastMediaStatus(CastMediaState.playing, position: position));
      }),
    );
  }

  /// Starts a session with [device] on the receiver the SDK was set up with.
  static Future<SdkCastMediaLink> connect(GoogleCastDevice device, {Future<void>? cancel}) async {
    await startCastSession(device, timeout: const Duration(seconds: 20), cancel: cancel);
    if (Platform.isAndroid) {
      try {
        await JellyfinCastChannel.instance.startSessionMonitoring();
      } catch (error) {
        _log.warning('Could not start native session monitoring: $error');
      }
    }
    final link = SdkCastMediaLink(device, androidStatus: Platform.isAndroid);
    if (Platform.isAndroid) await JellyfinCastChannel.instance.watchMedia(true);
    return link;
  }

  // The session, its volume and its end are the SDK's whatever the receiver.
  final NativeCastTransport _session;

  static Future<void> _watchMedia() async {
    if (!await JellyfinCastChannel.instance.watchMedia(true)) throw StateError('no media to listen to');
  }

  final _status = StreamController<CastMediaStatus>.broadcast();
  final List<StreamSubscription<Object?>> _subs = [];

  /// Names the load the receiver's status is about. The address does not: the
  /// app serves every file at the same one.
  String? _contentId;
  int _loads = 0;
  bool _seen = false;
  CastMediaState? _state;

  /// A load that was stopped before the receiver said anything of it.
  ({String id, Completer<void> done})? _stopOwed;

  void _stopDone() {
    _stopOwed?.done.complete();
    _stopOwed = null;
  }

  /// Stops it now, if this is that one.
  void _stopIfOwed(String? id) {
    if (id == null || _stopOwed?.id != id) return;
    unawaited(_client.stop());
    _stopDone();
  }

  /// How often the receiver is asked where it is while it plays. In between the
  /// SDK only counts on, so a picture that stands still would go unseen.
  static const askEvery = Duration(seconds: 5);
  DateTime? _askedAt;
  bool _throughApp = true;

  /// Still to be given to the receiver, which only takes it for media it has.
  Map<String, Object>? _styleOwed;

  GoogleCastRemoteMediaClientPlatformInterface get _client => GoogleCastRemoteMediaClient.instance;

  @override
  Stream<CastMediaStatus> get status => _status.stream;

  @override
  Stream<CastLinkEvent> get linkEvents => _session.linkEvents;

  @override
  Future<void> load(CastMediaLoad media) async {
    _stopDone();
    final id = _contentId = '${++_loads} ${media.url}';
    _seen = false;
    _state = null;
    _askedAt = null;
    _throughApp = media.throughApp;
    _styleOwed = media.textStyle;
    await _client.loadMedia(
      GoogleCastMediaInformation(
        contentId: id,
        contentUrl: Uri.parse(media.url),
        contentType: media.contentType,
        streamType: CastMediaStreamType.buffered,
        hlsVideoSegmentFormat: media.contentType == playlistContentType ? HlsVideoSegmentFormat.fmp4 : null,
        duration: media.duration,
        metadata: GoogleCastGenericMediaMetadata(
          title: media.title,
          subtitle: media.subtitle,
          images: [if (media.artUrl case final art?) GoogleCastImage(url: Uri.parse(art))],
        ),
        tracks: [
          if (media.vttUrl case final vtt?)
            GoogleCastMediaTrack(
              trackId: 1,
              type: TrackType.text,
              subtype: TextTrackType.subtitles,
              trackContentId: vtt,
              trackContentType: 'text/vtt',
              name: 'Subtitles',
            ),
        ],
      ),
      autoPlay: media.play,
      playPosition: media.start,
      activeTrackIds: [if (media.vttUrl != null) 1],
    );
  }

  void _onStatus(GoggleCastMediaStatus? status) {
    if (status != null && status.playerState != CastMediaPlayerState.idle) {
      _stopIfOwed(status.mediaInformation?.contentId);
    }
    if (status == null || _contentId == null) return;
    final id = status.mediaInformation?.contentId;
    // Still about the item before this one.
    if (id != null && id.isNotEmpty && id != _contentId) return;
    final state = switch ((status.playerState, status.idleReason)) {
      (CastMediaPlayerState.playing, _) => CastMediaState.playing,
      (CastMediaPlayerState.paused, _) => CastMediaState.paused,
      (CastMediaPlayerState.buffering, _) => CastMediaState.buffering,
      (CastMediaPlayerState.loading, _) => CastMediaState.loading,
      // The end of the item before can arrive just after a load.
      (CastMediaPlayerState.idle, GoogleCastMediaIdleReason.finished) when _seen => CastMediaState.finished,
      (CastMediaPlayerState.idle, GoogleCastMediaIdleReason.cancelled) when _seen => CastMediaState.stopped,
      (CastMediaPlayerState.idle, GoogleCastMediaIdleReason.error) => CastMediaState.failed,
      _ => null,
    };
    if (state == null) return;
    _seen = true;
    _state = state;
    _add(CastMediaStatus(state, duration: status.mediaInformation?.duration));
  }

  void _onAndroidStatus(Map<Object?, Object?> event) {
    if (event['volume'] case final num volume) _volume = volume.toDouble();
    if (_stopOwed case final owed? when androidMediaStatus(event, contentId: owed.id, seen: false) != null) {
      _stopIfOwed(owed.id);
    }
    final load = _contentId;
    if (load == null) return;
    final status = androidMediaStatus(event, contentId: load, seen: _seen);
    if (status == null) return;
    _seen = true;
    _state = status.state;
    if (_styleOwed case final style? when _state == CastMediaState.playing || _state == CastMediaState.paused) {
      _styleOwed = null;
      unawaited(styleSubtitles(style));
    }
    _askNowAndThen();
    _add(status);
  }

  /// Goes by what comes in and has no timer of its own, and leaves a phone the
  /// television does without alone in the background: it may sleep.
  void _askNowAndThen() {
    if (_state != CastMediaState.playing) {
      _askedAt = null;
      return;
    }
    final now = time.clock.now();
    final asked = _askedAt ??= now;
    if (now.difference(asked) < askEvery) return;
    final away = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.paused || AppLifecycleState.hidden || AppLifecycleState.detached => true,
      _ => false,
    };
    if (away && !_throughApp) return;
    _askedAt = now;
    unawaited(
      JellyfinCastChannel.instance.askMediaStatus().catchError((Object error) {
        _log.fine('Asking the receiver where it is: $error');
      }),
    );
  }

  void _add(CastMediaStatus status) {
    if (!_status.isClosed) _status.add(status);
  }

  @override
  Future<void> play() => _client.play();

  @override
  Future<void> pause() => _client.pause();

  @override
  Future<void> stop() async {
    final id = _contentId;
    _contentId = null;
    if (id == null || _seen) return _client.stop();
    final owed = (id: id, done: Completer<void>());
    _stopDone();
    _stopOwed = owed;
    await owed.done.future;
  }

  @override
  Future<void> seek(Duration position) => _client.seek(GoogleCastMediaSeekOption(position: position));

  @override
  Future<void> showSubtitles(bool show) => _client.setActiveTrackIDs([if (show) 1]);

  /// Not on iOS: the plugin there has no edge and only whole sizes.
  @override
  Future<void> styleSubtitles(Map<String, Object> style) async {
    if (!Platform.isAndroid) return;
    try {
      await JellyfinCastChannel.instance.setTextTrackStyle(style);
    } catch (error) {
      _log.warning('The subtitles keep the look they have: $error');
    }
  }

  @override
  Future<void> setVolume(double level) {
    _volume = level;
    return _session.setVolume(level);
  }

  /// The device's volume, 0 to 1, as last said or set.
  double? _volume;

  @override
  double? get volumeLevel => _volume;

  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => _session.volumeControl;

  @override
  Future<void> refreshVolumeControl() => _session.refreshVolumeControl();

  @override
  bool get canRestart => _session.canRestart;

  @override
  Future<bool> restart() {
    _contentId = null;
    return _session.restartReceiver();
  }

  @override
  Future<void> close({required bool stopReceiver}) async {
    _stopDone();
    for (final sub in _subs) {
      await sub.cancel();
    }
    if (Platform.isAndroid) await JellyfinCastChannel.instance.watchMedia(false);
    await _session.close(stopReceiver: stopReceiver);
    await _status.close();
  }
}
