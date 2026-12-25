// The devices of the simulated evening: Google's receiver on a Chromecast and
// a DLNA television, both around the same [TvEngine].
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:clock/clock.dart' as time;
import 'package:flutter/foundation.dart';

import 'package:chudder/wrappers/players/cast/cast_message_transport.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import 'sim_net.dart';
import 'sim_server.dart';

abstract class SimDevice {
  SimDevice(this.server, this.proxy, this.random) {
    tv = TvEngine(server, proxy, random, onChange: tell, onEnd: ended);
  }
  final SimServer server;
  final SimHttpServer Function() proxy;
  final Random random;
  late final TvEngine tv;

  /// How many streams or items it was handed.
  int loads = 0;

  /// The number its receiver gives to what is on, from one.
  int get mediaSession => 0;

  /// The app has told it to stop, whether or not it has heard that yet.
  bool dismissed = false;

  /// The conversion it plays and is meant to.
  int? get conversion => dismissed || tv.state == TvState.idle ? null : tv.plan?['id'] as int?;

  /// The link is down: nothing gets through either way.
  bool linkDown = false;
  Duration lag = const Duration(milliseconds: 30);
  bool closed = false;
  void link(CastLinkEvent event) {}

  /// [f] once a message sent now is there, never before the one before it.
  void later(void Function() f, {required bool toPhone}) {
    final now = time.clock.now();
    var due = now.add(lag);
    final last = _last[toPhone];
    if (last != null && last.isAfter(due)) due = last;
    _last[toPhone] = due;
    server.net.phone.zone.parent!.run(() => Timer(due.difference(now), f));
  }

  final _last = <bool, DateTime>{};

  void tell();
  void ended(TvEnd end);

  /// With its own remote.
  void remoteStop();
  void remotePause() => tv.pause();
  void remotePlay() => tv.play();

  /// Another phone puts something else on.
  void takeOver();
}

/// Google's receiver, over the media namespace.
class SimChromecast extends SimDevice implements CastMessageTransport, RestartsReceiver {
  SimChromecast(super.server, super.proxy, super.random) {
    tv.hasScreensaver = true;
  }

  /// A key on the remote wakes it, as far as is known.
  @override
  void remotePlay() {
    tv.covered = false;
    super.remotePlay();
  }

  SimPhone get _phone => server.net.phone;
  final _messages = StreamController<String>.broadcast();
  final _links = StreamController<CastLinkEvent>.broadcast();
  int _session = 0;
  @override
  int get mediaSession => _session;
  String? _idle;
  Map<String, Object?>? _media;
  int? _pendingLoad;
  bool _theirs = false;
  int _idleAsks = 0;

  /// Something of ours was started or loaded over what someone else put on.
  int trampled = 0;

  /// The receiver closed after some minutes with nothing on.
  bool idledOut = false;

  void forgetsMedia() => _idleAsks = 1;

  /// How often its receiver was started anew.
  int restarts = 0;
  bool _restarting = false;

  @override
  bool get canRestart => !_lost && !_restarting;

  @override
  Future<bool> restartReceiver() async {
    // As the real transports do (cast_receiver_restart_test).
    if (_theirs) {
      link(CastLinkEvent.ended);
      return false;
    }
    restarts++;
    _restarting = true;
    tv
      ..halt()
      ..stuck = false
      ..covered = false;
    _session = 0;
    _media = null;
    for (var tries = 0; tries < 4; tries++) {
      await Future<void>.delayed(Duration(milliseconds: 2000 + random.nextInt(3000)));
      if (closed) return false;
      if (_lost) continue;
      _restarting = false;
      return true;
    }
    link(CastLinkEvent.ended);
    return false;
  }

  bool get _lost => linkDown || server.net.cut || closed;

  @override
  void link(CastLinkEvent event) => _phone.deliver(() {
    if (!closed) _links.add(event);
  });

  void _say(Map<String, Object?> message) {
    if (_lost) return;
    final raw = jsonEncode(message);
    later(
      toPhone: true,
      () => _phone.deliver(() {
        if (!closed) _messages.add(raw);
      }),
    );
  }

  @override
  void tell({int request = 0}) {
    if (_session == 0) return;
    // What is over it tells of once or twice, and then has no media at all.
    if (tv.state != TvState.idle) _idleAsks = 0;
    if (tv.state == TvState.idle && !_theirs && request != 0 && ++_idleAsks > 1) {
      return _say({'type': 'MEDIA_STATUS', 'requestId': request, 'status': <Object>[]});
    }
    final state = switch (tv.state) {
      TvState.idle => 'IDLE',
      TvState.loading || TvState.buffering => 'BUFFERING',
      TvState.playing => 'PLAYING',
      TvState.paused => 'PAUSED',
    };
    _say({
      'type': 'MEDIA_STATUS',
      'requestId': request,
      'status': [
        {
          'mediaSessionId': _session,
          'playerState': state,
          'idleReason': ?_idle,
          'currentTime': _theirs ? 40 : (tv.knowsPlace ? tv.clock : 0),
          if (tv.state != TvState.idle && tv.plan != null) 'videoInfo': {'width': 1920, 'height': 1080},
          if (request == 0 || random.nextBool()) 'media': ?_media,
        },
      ],
    });
  }

  @override
  void ended(TvEnd end) {
    _idle = end == TvEnd.finished ? 'FINISHED' : 'ERROR';
    // With nothing on, the receiver closes by itself after five minutes.
    final session = _session;
    final loaded = loads;
    _phone.zone.parent!.run(
      () => Timer(const Duration(minutes: 5), () {
        if (closed || _restarting || loads != loaded || _session != session || tv.state != TvState.idle) return;
        idledOut = true;
        link(CastLinkEvent.ended);
      }),
    );
    if (_pendingLoad case final request? when end == TvEnd.broke && tv.plan == null) {
      _say({'type': 'LOAD_FAILED', 'requestId': request, 'detailedErrorCode': 905});
      return;
    }
    tell();
  }

  @override
  void remoteStop() {
    tv.halt();
    _idle = 'CANCELLED';
    tell();
  }

  @override
  void takeOver() {
    tv.halt();
    _idle = 'INTERRUPTED';
    tell();
    _session++;
    _theirs = true;
    _idle = null;
    _media = {'contentId': 'http://elsewhere/other.mp4'};
    _say({
      'type': 'MEDIA_STATUS',
      'requestId': 0,
      'status': [
        {'mediaSessionId': _session, 'playerState': 'PLAYING', 'currentTime': 3, 'media': _media},
      ],
    });
    // Before anything of ours played there is only the end of the session.
    _phone.zone.parent!.run(() => Timer(const Duration(seconds: 2), () => link(CastLinkEvent.ended)));
  }

  @override
  Stream<String> get messages => _messages.stream;
  @override
  Stream<CastLinkEvent> get linkEvents => _links.stream;

  @override
  Future<void> sendMessage(String json) async {
    if (_lost) return;
    if (json.contains('"STOP"')) dismissed = true;
    if (json.contains('"LOAD"')) dismissed = false;
    later(toPhone: false, () => _take(jsonDecode(json) as Map<String, Object?>));
  }

  void _take(Map<String, Object?> message) {
    if (_theirs) {
      if (message['type'] == 'LOAD') trampled++;
      return;
    }
    final request = message['requestId']! as int;
    final type = message['type'];
    final clock = (message['currentTime'] as num?)?.toDouble() ?? 0;
    switch (type) {
      case 'LOAD':
        // A last word about the one before.
        tell();
        loads++;
        _session++;
        _idle = null;
        _pendingLoad = request;
        _media = message['media']! as Map<String, Object?>;
        final tracks = _media!['tracks'] as List?;
        tv.load(
          Uri.parse(_media!['contentId']! as String),
          start: clock,
          play: message['autoplay'] == true,
          subtitle: tracks == null ? null : Uri.parse((tracks.first as Map)['trackContentId'] as String),
        );
      case _ when message['mediaSessionId'] != null && message['mediaSessionId'] != _session:
        return;
      // It takes neither until it has begun.
      case 'PLAY' when tv.state != TvState.loading:
        tv.play();
      case 'PAUSE' when tv.state != TvState.loading:
        tv.pause();
      case 'STOP':
        remoteStop();
        return;
      case 'SEEK':
        tv.seek(clock);
      case 'EDIT_TRACKS_INFO':
        if (message['activeTrackIds'] case final List<Object?> on) tv.sidecarOn = on.isNotEmpty;
    }
    tell(request: request);
  }

  @override
  Future<void> setVolume(double level) async {}
  @override
  final ValueNotifier<RemoteVolumeControl> volumeControl = ValueNotifier(RemoteVolumeControl.adjustable);
  @override
  Future<void> refreshVolumeControl() async {}

  @override
  Future<void> close({required bool stopReceiver}) async {
    // Out of reach it plays on.
    if (stopReceiver && !_lost) tv.halt();
    closed = true;
    unawaited(_messages.close());
    unawaited(_links.close());
  }
}

/// A DLNA television with the manners of the LG: its clock starts at 0:00 with
/// the stream, it seeks only while the file itself plays, wants a Stop before
/// another address, and forgets a conversion that stood still for long.
class SimDlnaTv extends SimDevice {
  SimDlnaTv(super.server, super.proxy, super.random) {
    server.net.hosts['tv'] = (method, uri, headers, body) => _answer(body);
  }

  bool off = false;
  Uri? _handed;
  Uri? _subtitle;
  String? others;
  DateTime? _pausedAt;

  /// Asks for the time, in tests on a virtual clock.
  DateTime Function() now = DateTime.now;

  @override
  void tell() {}

  /// Says no to every Pause, as some do for a conversion.
  bool refusesPause = false;
  int pausesAsked = 0;

  bool _stoppedByEnd = false;
  @override
  void ended(TvEnd end) => _stoppedByEnd = true;

  @override
  void remoteStop() => tv.halt();

  @override
  void takeOver() {
    tv.halt();
    others = 'http://elsewhere/other.mp4';
  }

  SimAnswer _error(int code) => SimAnswer(
    500,
    text: '<UPnPError><errorCode>$code</errorCode><errorDescription>no</errorDescription></UPnPError>',
  );

  SimAnswer _reply(String body) => SimAnswer(200, text: '<s:Envelope><s:Body>$body</s:Body></s:Envelope>');

  String get _state => others != null
      ? 'PLAYING'
      : switch (tv.state) {
          TvState.idle => _handed == null ? 'NO_MEDIA_PRESENT' : 'STOPPED',
          TvState.loading || TvState.buffering => 'TRANSITIONING',
          TvState.playing => 'PLAYING',
          TvState.paused => 'PAUSED_PLAYBACK',
        };

  static String _time(double seconds) {
    final s = seconds.floor();
    String two(int n) => '$n'.padLeft(2, '0');
    return '${s ~/ 3600}:${two(s ~/ 60 % 60)}:${two(s % 60)}';
  }

  static String _tag(String body, String name) =>
      (RegExp('<$name>(.*?)</$name>', dotAll: true).firstMatch(body)?[1] ?? '')
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&quot;', '"')
          .replaceAll('&apos;', "'")
          .replaceAll('&amp;', '&');

  Future<SimAnswer> _answer(String body) async {
    if (off) throw const SocketException('No route to host');
    final action = RegExp(r'<u:(\w+) ').firstMatch(body)?[1];
    // What was put on it by someone else is stopped like anything else.
    switch (action) {
      case 'GetTransportInfo':
        return _reply('<CurrentTransportState>$_state</CurrentTransportState>');
      case 'GetPositionInfo':
        final playing = tv.state != TvState.idle && tv.state != TvState.loading;
        return _reply(
          '<TrackDuration>${tv.plan?['file'] == true ? _time(tv.film.length.toDouble()) : '0:00:03'}</TrackDuration>'
          '<TrackURI>${(others ?? '${_handed ?? ''}').replaceAll('&', '&amp;')}</TrackURI>'
          '<RelTime>${others != null
              ? '0:00:40'
              : playing
              ? _time(max(0, tv.clock))
              : '0:00:00'}</RelTime>',
        );
      case 'Stop':
        others = null;
        tv.halt();
      case 'SetAVTransportURI':
        if (tv.state != TvState.idle) return _error(701);
        _handed = Uri.parse(_tag(body, 'CurrentURI'));
        final subtitle = RegExp(r'http[^<"]*?/sub\.srt').firstMatch(_tag(body, 'CurrentURIMetaData'))?[0];
        _subtitle = subtitle == null ? null : Uri.parse(subtitle);
      case 'Play':
        final handed = _handed;
        if (handed == null) return _error(701);
        if (tv.state == TvState.idle) {
          loads++;
          _stoppedByEnd = false;
          tv.load(handed, subtitle: _subtitle);
          // Answers once it has had a look.
          await Future<void>.delayed(const Duration(milliseconds: 800));
        } else if (tv.state == TvState.paused) {
          final stood = _pausedAt == null ? Duration.zero : now().difference(_pausedAt!);
          if (tv.plan?['file'] != true && stood > const Duration(minutes: 5)) return _error(501);
          tv.play();
        }
      case 'Pause':
        pausesAsked++;
        if (tv.state != TvState.playing || refusesPause) return _error(701);
        tv.pause();
        _pausedAt = now();
      case 'Seek':
        if (tv.state != TvState.playing || tv.hung) return _error(501);
        final parts = _tag(body, 'Target').split(':').map(num.parse).toList();
        if (!tv.seek((parts[0] * 3600 + parts[1] * 60 + parts[2]).toDouble())) return _error(710);
      case 'GetVolume':
        return _reply('<CurrentVolume>20</CurrentVolume>');
    }
    return _reply('');
  }

  bool get stoppedByEnd => _stoppedByEnd;
}
