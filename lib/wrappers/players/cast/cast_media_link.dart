import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:logging/logging.dart';

import 'package:chudder/wrappers/players/cast/cast_message_transport.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

final _log = Logger('Cast.media');

/// The namespace every Cast receiver takes media commands on.
const castMediaNamespace = 'urn:x-cast:com.google.cast.media';

/// Google's Default Media Receiver, which plays a file on every Chromecast.
const googleReceiverAppId = 'CC1AD845';

enum CastMediaState {
  loading,
  buffering,
  playing,
  paused,
  finished,
  failed,
  stopped,

  /// There is nothing on it any more, and how that came to be was not heard.
  gone,
}

/// What the receiver says of the media it was handed last.
@immutable
class CastMediaStatus {
  const CastMediaStatus(this.state, {this.position, this.duration, this.hasPicture, this.error});

  final CastMediaState state;
  final Duration? position;
  final Duration? duration;

  /// Whether the receiver decodes a picture; null where it is not told.
  final bool? hasPicture;

  /// The receiver's own error number.
  final int? error;
}

/// What a playlist (HLS) is announced as.
const playlistContentType = 'application/x-mpegURL';

/// What is handed to the receiver.
@immutable
class CastMediaLoad {
  const CastMediaLoad({
    required this.url,
    required this.contentType,
    required this.title,
    this.subtitle,
    this.artUrl,
    this.vttUrl,
    this.textStyle,
    this.duration,
    this.start = Duration.zero,
    this.play = true,
    this.audio = false,
    this.throughApp = true,
  });

  final String url;
  final String contentType;
  final String title;
  final String? subtitle;
  final String? artUrl;
  final String? vttUrl;

  /// How the subtitle looks, as [receiverTextTrackStyle] has it.
  final Map<String, Object>? textStyle;

  /// Told along for a stream that carries no length of its own.
  final Duration? duration;
  final Duration start;
  final bool play;
  final bool audio;

  /// Whether the device gets it through this app, which then stays awake for it.
  final bool throughApp;
}

/// The media commands of Google's receiver. The phone goes through the Cast
/// SDK, the desktop speaks the protocol itself; what is done with them is
/// `CastMediaPlayer`'s.
abstract class CastMediaLink {
  /// Only about what [load] handed over last.
  Stream<CastMediaStatus> get status;
  Stream<CastLinkEvent> get linkEvents;

  Future<void> load(CastMediaLoad media);
  Future<void> play();
  Future<void> pause();

  /// Done once the stop went out. The device takes none for a load it has not
  /// said anything of yet: that one is stopped as soon as it does, or it
  /// began with nobody there to control it.
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> showSubtitles(bool show);

  /// Changes how they look while they are shown.
  Future<void> styleSubtitles(Map<String, Object> style);

  Future<void> setVolume(double level);
  double? get volumeLevel;
  ValueListenable<RemoteVolumeControl> get volumeControl;
  Future<void> refreshVolumeControl();

  /// Whether [restart] can do something now.
  bool get canRestart;

  /// Starts the receiver on the device anew, for one that is stuck: nothing
  /// else gets it to play again. The cast goes on, so no [linkEvents] tell of
  /// it, unless it does not come back: then this is false and the session over.
  Future<bool> restart();

  Future<void> close({required bool stopReceiver});
}

/// [CastMediaLink] over a [CastMessageTransport] on [castMediaNamespace].
class MessageCastMediaLink implements CastMediaLink {
  MessageCastMediaLink(this._transport, {double? Function()? volumeLevel}) : _volumeLevel = volumeLevel {
    _messages = _transport.messages.listen(_onMessage);
    _links = _transport.linkEvents.listen((event) {
      if (event == CastLinkEvent.resumed) _send({'type': 'GET_STATUS'});
    });
    // The receiver tells of changes, not of time passing.
    _poll = Timer.periodic(const Duration(seconds: 1), (_) {
      // And of a load only once, in an answer that can get lost.
      if (_mediaSession != null || _loadRequest != null) _send({'type': 'GET_STATUS'});
    });
  }

  final CastMessageTransport _transport;
  final double? Function()? _volumeLevel;
  final _status = StreamController<CastMediaStatus>.broadcast();
  late final StreamSubscription<String> _messages;
  late final StreamSubscription<CastLinkEvent> _links;
  late final Timer _poll;

  int _requestId = 1;
  int? _loadRequest;
  String? _url;
  int? _mediaSession;

  /// The session last heard of, and the one there was when the last load went
  /// out: the same film from the server has the same address each time, so that
  /// does not tell a last word about the one before from the first of the next.
  int? _lastSession;
  int? _sessionBefore;
  bool _closed = false;
  Completer<void>? _stopOwed;

  void _stopDone() {
    _stopOwed?.complete();
    _stopOwed = null;
  }

  @override
  Stream<CastMediaStatus> get status => _status.stream;

  @override
  Stream<CastLinkEvent> get linkEvents => _transport.linkEvents;

  int _send(Map<String, dynamic> message) {
    final id = _requestId++;
    if (!_closed) unawaited(_transport.sendMessage(jsonEncode({...message, 'requestId': id})));
    return id;
  }

  Future<void> _command(String type, [Map<String, dynamic> more = const {}]) async {
    final session = _mediaSession;
    if (session == null) return;
    _send({'type': type, 'mediaSessionId': session, ...more});
  }

  @override
  Future<void> load(CastMediaLoad media) async {
    _stopDone();
    _url = media.url;
    _mediaSession = null;
    _sessionBefore = _lastSession;
    _loadRequest = _send({
      'type': 'LOAD',
      'autoplay': media.play,
      'currentTime': media.start.inMilliseconds / 1000,
      if (media.vttUrl != null) 'activeTrackIds': [1],
      'media': {
        'contentId': media.url,
        'contentType': media.contentType,
        'streamType': 'BUFFERED',
        if (media.contentType == playlistContentType) ...{'hlsSegmentFormat': 'fmp4', 'hlsVideoSegmentFormat': 'fmp4'},
        if (media.duration case final duration?) 'duration': duration.inMilliseconds / 1000,
        'metadata': {
          'metadataType': media.audio ? 3 : 0,
          'title': media.title,
          media.audio ? 'artist' : 'subtitle': ?media.subtitle,
          if (media.artUrl case final art?)
            'images': [
              {'url': art},
            ],
        },
        if (media.vttUrl case final vtt?)
          'tracks': [
            {
              'trackId': 1,
              'type': 'TEXT',
              'subtype': 'SUBTITLES',
              'trackContentId': vtt,
              'trackContentType': 'text/vtt',
              'name': 'Subtitles',
            },
          ],
        'textTrackStyle': ?media.textStyle,
      },
    });
  }

  void _onMessage(String raw) {
    final Object? message;
    try {
      message = jsonDecode(raw);
    } catch (_) {
      return;
    }
    if (message is! Map<String, dynamic> || _url == null) return;
    switch (message['type']) {
      case 'LOAD_FAILED' || 'INVALID_REQUEST' when message['requestId'] == _loadRequest:
        _fail(message);
      // Comes without a request of its own; before the first status of a load
      // it may still be about the one before.
      case 'ERROR' when _mediaSession != null || message['requestId'] == _loadRequest:
        _fail(message);
      case 'MEDIA_STATUS':
        final list = message['status'];
        if (list is! List) return;
        if (list.isEmpty && _mediaSession != null) {
          _mediaSession = null;
          _loadRequest = null;
          return _add(const CastMediaStatus(CastMediaState.gone));
        }
        for (final status in list.whereType<Map<String, dynamic>>()) {
          _onStatus(status);
        }
    }
  }

  void _fail(Map<String, dynamic> message) {
    final error = (message['detailedErrorCode'] as num?)?.toInt();
    _log.info('Receiver: ${message['type']} ${error ?? message['reason'] ?? ''}');
    _mediaSession = null;
    _loadRequest = null;
    _stopDone();
    _add(CastMediaStatus(CastMediaState.failed, error: error));
  }

  void _onStatus(Map<String, dynamic> status) {
    final session = (status['mediaSessionId'] as num?)?.toInt();
    // They only go up, unless the receiver began anew without our doing.
    if (session != null && session < (_sessionBefore ?? session)) _sessionBefore = null;
    if (session != null && session == _sessionBefore) return;
    final media = status['media'];
    // A status can still be about the item before this one, and only some of
    // them name what they are about.
    final id = media is Map ? media['contentId'] : null;
    if (id != null) {
      if (id != _url) return;
      _mediaSession = session;
      if (_stopOwed != null) {
        unawaited(_command('STOP'));
        _stopDone();
      }
    }
    if (_mediaSession == null || session != _mediaSession) return;
    _lastSession = session;

    Duration? seconds(Object? value) => value is num ? Duration(milliseconds: (value * 1000).round()) : null;
    final state = switch ((status['playerState'], status['idleReason'])) {
      ('PLAYING', _) => CastMediaState.playing,
      ('PAUSED', _) => CastMediaState.paused,
      ('BUFFERING', _) => CastMediaState.buffering,
      ('LOADING', _) => CastMediaState.loading,
      ('IDLE', 'FINISHED') => CastMediaState.finished,
      ('IDLE', 'ERROR') => CastMediaState.failed,
      ('IDLE', 'CANCELLED' || 'INTERRUPTED') => CastMediaState.stopped,
      _ => null,
    };
    if (state == null) return;
    if (status['playerState'] == 'IDLE') {
      _mediaSession = null;
      _loadRequest = null;
    }
    _add(
      CastMediaStatus(
        state,
        position: seconds(status['currentTime']),
        duration: media is Map ? seconds(media['duration']) : null,
        hasPicture: status['videoInfo'] is Map,
      ),
    );
  }

  void _add(CastMediaStatus status) {
    if (!_status.isClosed) _status.add(status);
  }

  @override
  Future<void> play() => _command('PLAY');

  @override
  Future<void> pause() => _command('PAUSE');

  @override
  Future<void> stop() async {
    if (_mediaSession != null || _loadRequest == null || _closed) return _command('STOP');
    await (_stopOwed ??= Completer<void>()).future;
  }

  @override
  Future<void> seek(Duration position) => _command('SEEK', {'currentTime': position.inMilliseconds / 1000});

  @override
  Future<void> showSubtitles(bool show) => _command('EDIT_TRACKS_INFO', {
    'activeTrackIds': [if (show) 1],
  });

  @override
  Future<void> styleSubtitles(Map<String, Object> style) => _command('EDIT_TRACKS_INFO', {'textTrackStyle': style});

  @override
  Future<void> setVolume(double level) => _transport.setVolume(level);

  @override
  double? get volumeLevel => _volumeLevel?.call();

  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => _transport.volumeControl;

  @override
  Future<void> refreshVolumeControl() => _transport.refreshVolumeControl();

  @override
  bool get canRestart => switch (_transport) {
    final RestartsReceiver receiver => !_closed && receiver.canRestart,
    _ => false,
  };

  @override
  Future<bool> restart() async {
    _url = null;
    _mediaSession = null;
    _lastSession = null;
    _sessionBefore = null;
    _loadRequest = null;
    return switch (_transport) {
      final RestartsReceiver receiver => receiver.restartReceiver(),
      _ => false,
    };
  }

  @override
  Future<void> close({required bool stopReceiver}) async {
    if (_closed) return;
    _closed = true;
    _stopDone();
    _poll.cancel();
    unawaited(_messages.cancel());
    unawaited(_links.cancel());
    await _transport.close(stopReceiver: stopReceiver);
    await _status.close();
  }
}
