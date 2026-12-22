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

/// [CastMediaLink] over the Google Cast SDK, on phones and tablets.
class SdkCastMediaLink implements CastMediaLink {
  SdkCastMediaLink._() {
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
    return SdkCastMediaLink._();
  }

  // The session, its volume and its end are the SDK's whatever the receiver.
  final NativeCastTransport _session = NativeCastTransport();
  final _status = StreamController<CastMediaStatus>.broadcast();
  final List<StreamSubscription<Object?>> _subs = [];
  String? _url;
  bool _seen = false;
  CastMediaState? _state;

  GoogleCastRemoteMediaClientPlatformInterface get _client => GoogleCastRemoteMediaClient.instance;

  @override
  Stream<CastMediaStatus> get status => _status.stream;

  @override
  Stream<CastLinkEvent> get linkEvents => _session.linkEvents;

  @override
  Future<void> load(CastMediaLoad media) async {
    _url = media.url;
    _seen = false;
    _state = null;
    await _client.loadMedia(
      GoogleCastMediaInformation(
        contentId: media.url,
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
    if (status == null || _url == null) return;
    final id = status.mediaInformation?.contentId;
    // Still about the item before this one.
    if (id != null && id.isNotEmpty && id != _url) return;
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

  void _add(CastMediaStatus status) {
    if (!_status.isClosed) _status.add(status);
  }

  @override
  Future<void> play() => _client.play();

  @override
  Future<void> pause() => _client.pause();

  @override
  Future<void> stop() {
    _url = null;
    return _client.stop();
  }

  @override
  Future<void> seek(Duration position) => _client.seek(GoogleCastMediaSeekOption(position: position));

  @override
  Future<void> showSubtitles(bool show) => _client.setActiveTrackIDs([if (show) 1]);

  @override
  Future<void> setVolume(double level) => _session.setVolume(level);

  @override
  double? get volumeLevel => null;

  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => _session.volumeControl;

  @override
  Future<void> refreshVolumeControl() => _session.refreshVolumeControl();

  @override
  Future<void> close({required bool stopReceiver}) async {
    for (final sub in _subs) {
      await sub.cancel();
    }
    await _session.close(stopReceiver: stopReceiver);
    await _status.close();
  }
}
