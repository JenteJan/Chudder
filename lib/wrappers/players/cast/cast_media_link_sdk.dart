import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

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
  SdkCastMediaLink._(this._device, {required bool androidStatus}) {
    _subs.add(
      _session.linkEvents.listen((event) {
        // Our own restart ends one session and begins the next.
        if (_restarting || _links.isClosed) return;
        _suspended = event == CastLinkEvent.suspended;
        _links.add(event);
      }),
    );
    if (androidStatus) {
      _subs.add(JellyfinCastChannel.instance.mediaStatus.listen(_onAndroidStatus));
      return;
    }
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
    final link = SdkCastMediaLink._(device, androidStatus: Platform.isAndroid);
    if (Platform.isAndroid) await JellyfinCastChannel.instance.watchMedia(true);
    return link;
  }

  // The session, its volume and its end are the SDK's whatever the receiver.
  final NativeCastTransport _session = NativeCastTransport();
  final GoogleCastDevice _device;
  final _links = StreamController<CastLinkEvent>.broadcast();
  final _closed = Completer<void>();
  bool _suspended = false;
  bool _restarting = false;
  final _status = StreamController<CastMediaStatus>.broadcast();
  final List<StreamSubscription<Object?>> _subs = [];

  /// Names the load the receiver's status is about. The address does not: the
  /// app serves every file at the same one.
  String? _contentId;
  int _loads = 0;
  bool _seen = false;
  CastMediaState? _state;

  /// Still to be given to the receiver, which only takes it for media it has.
  Map<String, Object>? _styleOwed;

  GoogleCastRemoteMediaClientPlatformInterface get _client => GoogleCastRemoteMediaClient.instance;

  @override
  Stream<CastMediaStatus> get status => _status.stream;

  @override
  Stream<CastLinkEvent> get linkEvents => _links.stream;

  @override
  Future<void> load(CastMediaLoad media) async {
    final id = _contentId = '${++_loads} ${media.url}';
    _seen = false;
    _state = null;
    _styleOwed = media.textStyle;
    await _client.loadMedia(
      GoogleCastMediaInformation(
        contentId: id,
        contentUrl: Uri.parse(media.url),
        contentType: media.contentType,
        streamType: CastMediaStreamType.buffered,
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
    _add(status);
  }

  void _add(CastMediaStatus status) {
    if (!_status.isClosed) _status.add(status);
  }

  @override
  Future<void> play() => _client.play();

  @override
  Future<void> pause() => _client.pause();

  @override
  Future<void> stop() {
    _contentId = null;
    return _client.stop();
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
  Future<void> setVolume(double level) => _session.setVolume(level);

  @override
  double? get volumeLevel => null;

  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => _session.volumeControl;

  @override
  Future<void> refreshVolumeControl() => _session.refreshVolumeControl();

  /// Not on iOS, where the app hears of a session's end from the plugin itself
  /// and would take the cast for over.
  @override
  bool get canRestart => Platform.isAndroid && !_closed.isCompleted && !_suspended && !_restarting;

  /// The SDK has no way to start the app again within a session, so this ends
  /// that one, receiver and all, and begins another with the same device.
  @override
  Future<bool> restart() async {
    if (!canRestart) return false;
    _restarting = true;
    _contentId = null;
    try {
      await restartCastSession(
        _device,
        ended: JellyfinCastChannel.instance.sessionEvents.where((event) => event == CastSessionEvent.ended),
        settled: () => untilQuiet(GoogleCastDiscoveryManager.instance.devicesStream),
        cancel: _closed.future,
      );
      if (_closed.isCompleted) {
        await _session.close(stopReceiver: true);
        return false;
      }
      if (!await JellyfinCastChannel.instance.watchMedia(true)) throw StateError('no media to listen to');
      return true;
    } catch (error) {
      _log.warning('The receiver did not start again: $error');
      if (!_links.isClosed) _links.add(CastLinkEvent.ended);
      return false;
    } finally {
      _restarting = false;
    }
  }

  @override
  Future<void> close({required bool stopReceiver}) async {
    if (!_closed.isCompleted) _closed.complete();
    for (final sub in _subs) {
      await sub.cancel();
    }
    if (Platform.isAndroid) await JellyfinCastChannel.instance.watchMedia(false);
    await _session.close(stopReceiver: stopReceiver);
    await _status.close();
    await _links.close();
  }
}
