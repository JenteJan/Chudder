import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:chudder/wrappers/players/cast/cast_message_transport.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

/// What a [FakeCastReceiver] makes of a stream it is given.
enum CastVerdict { plays, refuses, breaks, noPicture, hangs, stuck }

/// Google's receiver as the app meets it over the media namespace: loads,
/// runs a clock, tells its status on request, and answers for the item before
/// just after a load, as real ones do.
class FakeCastReceiver implements CastMessageTransport, RestartsReceiver {
  /// Goes on saying where it was after a seek, as one still fetching does.
  bool slowSeeks = false;

  FakeCastReceiver({this.judge});

  final CastVerdict Function(int load)? judge;

  /// Looks at the stream before it gives up on it, as a real one does.
  Future<void> _look(String url) async {
    try {
      final uri = Uri.parse(url);
      if (!uri.hasAuthority) return;
      // The app's own address is this computer's; it listens on all of them.
      final request = await HttpClient().getUrl(uri.replace(host: '127.0.0.1'));
      await (await request.close()).first;
    } catch (_) {}
  }

  final _messages = StreamController<String>.broadcast();
  final _links = StreamController<CastLinkEvent>.broadcast();
  final List<Map<String, dynamic>> loads = [];
  final List<String> commands = [];
  final List<double> volumes = [];
  bool? closedWithStop;

  /// Whether it can be started anew, how long that takes, and how often it was.
  @override
  bool canRestart = false;
  Duration restartTime = const Duration(milliseconds: 50);
  int restarts = 0;

  @override
  Future<bool> restartReceiver() async {
    restarts++;
    _session = 0;
    _media = null;
    _clock.stop();
    await Future<void>.delayed(restartTime);
    return true;
  }

  /// The picture stops, and nothing is said of it.
  void freeze() {
    _base = position;
    _clock
      ..stop()
      ..reset();
  }

  /// Says nothing of a load until it plays or stands still, as an old
  /// Chromecast does for seconds.
  bool quietLoads = false;

  int _session = 0;
  String _state = 'IDLE';
  String? _idleReason;
  Duration _base = Duration.zero;
  final Stopwatch _clock = Stopwatch();
  Map<String, dynamic>? _media;
  CastVerdict _verdict = CastVerdict.plays;

  Duration get position => _base + _clock.elapsed;

  @override
  Stream<String> get messages => _messages.stream;

  @override
  Stream<CastLinkEvent> get linkEvents => _links.stream;

  void link(CastLinkEvent event) => _links.add(event);

  void _say(Map<String, dynamic> message) => _messages.add(jsonEncode(message));

  void _tell({int request = 0}) => _say({
    'type': 'MEDIA_STATUS',
    'requestId': request,
    'status': [
      {
        'mediaSessionId': _session,
        'playerState': _state,
        'idleReason': ?_idleReason,
        'currentTime': position.inMilliseconds / 1000,
        if (_verdict != CastVerdict.noPicture && _verdict != CastVerdict.hangs) 'videoInfo': {'width': 1920, 'height': 1080},
        'media': ?_media,
      },
    ],
  });

  /// The item ends, is stopped by someone else, or breaks off.
  void end(String reason) {
    _state = 'IDLE';
    _idleReason = reason;
    _clock.stop();
    _tell();
  }

  @override
  Future<void> sendMessage(String json) async {
    final message = jsonDecode(json) as Map<String, dynamic>;
    final request = message['requestId'] as int;
    final type = message['type'] as String;
    if (type != 'GET_STATUS') commands.add(type);
    switch (type) {
      case 'LOAD':
        // A last word about the one before.
        if (_media != null) _tell();
        loads.add(message);
        _verdict = judge?.call(loads.length) ?? CastVerdict.plays;
        if (_verdict == CastVerdict.refuses) {
          await _look((message['media'] as Map)['contentId'] as String);
          _say({'type': 'LOAD_FAILED', 'requestId': request, 'detailedErrorCode': 905});
          return;
        }
        _session++;
        _media = message['media'] as Map<String, dynamic>;
        _base = Duration(milliseconds: ((message['currentTime'] as num) * 1000).round());
        _idleReason = null;
        _state = 'BUFFERING';
        _clock.reset();
        if (!quietLoads) scheduleMicrotask(() => _tell(request: request));
        if (_verdict == CastVerdict.hangs || _verdict == CastVerdict.stuck) return;
        final session = _session;
        if (_verdict == CastVerdict.breaks) await _look(_media!['contentId'] as String);
        Timer(const Duration(milliseconds: 300), () {
          if (session != _session) return;
          if (_verdict == CastVerdict.breaks) return end('ERROR');
          _state = message['autoplay'] == true ? 'PLAYING' : 'PAUSED';
          if (_state == 'PLAYING') _clock.start();
          _tell();
        });
      case 'PLAY':
        _state = 'PLAYING';
        _clock.start();
      case 'PAUSE':
        _state = 'PAUSED';
        _clock.stop();
      case 'STOP':
        end('CANCELLED');
      case 'SEEK':
        if (slowSeeks) break;
        _base = Duration(milliseconds: ((message['currentTime'] as num) * 1000).round());
        _clock.reset();
    }
    if (type != 'LOAD' && type != 'STOP' && _session > 0) _tell(request: request);
  }

  @override
  Future<void> setVolume(double level) async => volumes.add(level);

  @override
  final ValueNotifier<RemoteVolumeControl> volumeControl = ValueNotifier(RemoteVolumeControl.adjustable);

  @override
  Future<void> refreshVolumeControl() async {}

  @override
  Future<void> close({required bool stopReceiver}) async {
    closedWithStop = stopReceiver;
    _session++;
    await _messages.close();
    await _links.close();
  }
}
