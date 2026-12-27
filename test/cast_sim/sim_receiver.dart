// The Jellyfin receiver of the simulated evening: it fetches the film from the
// server by itself, so it plays on whatever happens to the phone.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'package:chudder/wrappers/players/cast/cast_message_transport.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import 'sim_devices.dart';
import 'sim_net.dart';
import 'sim_server.dart';

/// What the receiver shows, for the evening to look at.
class ReceiverEngine extends TvEngine {
  ReceiverEngine(super.server, super.proxy, super.random, {required super.onChange, required super.onEnd});

  double at = 0;

  /// The subtitle drawn into the picture, and the text track beside it.
  int burnt = -1;
  int text = -1;

  @override
  double? get filmAt => state == TvState.idle || state == TvState.loading ? null : at;
  @override
  double get clock => at;
  @override
  int get subtitleShown => burnt >= 0 ? burnt : text;
}

class SimReceiver extends SimDevice implements CastMessageTransport, AsksMediaStatus, RestartsReceiver {
  SimReceiver(super.server, super.proxy, super.random);

  @override
  // ignore: overridden_fields
  late final ReceiverEngine tv = ReceiverEngine(server, proxy, random, onChange: tell, onEnd: ended);

  SimPhone get _phone => server.net.phone;
  final _messages = StreamController<String>.broadcast();
  final _links = StreamController<CastLinkEvent>.broadcast();

  List<String> _items = const [];
  int _index = 0;
  Timer? _tick;
  int _serverGone = 0;
  int _secondsLeft = 0;

  /// How much of the film it has with the server away.
  late final _ahead = 5 + random.nextInt(40);

  /// How long the server takes to say how the film is to be played: until then
  /// the receiver is silent.
  Duration infoTime = Duration.zero;
  bool _paused = false;

  // What follows is as the receiver's source has it (maincontroller.ts and
  // playbackManager.ts of 1.3.2).

  /// The track its state has, which is not always what is to be seen.
  int _subtitle = -1;
  int _sessions = 0;
  String get _session => 'session-$_sessions';

  /// A new stream is on its way; the running one goes on until it is there.
  bool _changing = false;
  int _asked = 0;

  /// Before 1.3.2 it said that it stopped when a new stream took the place of
  /// the running one, and put its idle screen over it.
  bool old = false;

  /// Always turns on a text track of its own, and not only now and then.
  bool picksText = false;

  /// How many commands for another stream get lost in it.
  int ignores = 0;

  /// It was seen without a film: its idle screen, and the screensaver soon.
  int idleScreens = 0;

  /// The streams it made by itself in place of another.
  int changes = 0;

  /// With text tracks in the stream only when the server named a selection.
  static const _textTracks = {3, 4};

  void _changeStream({int? audio, int? subtitle}) {
    final plan = tv.plan!;
    if (ignores > 0) {
      ignores--;
      return;
    }
    _changing = true;
    final asked = ++_asked;
    final (film, at, sound, track, cap) = (
      plan['film']! as int,
      // What still loads says that it is at the start.
      tv.state == TvState.loading ? 0.0 : tv.at,
      audio ?? plan['audio']! as int,
      subtitle ?? _subtitle,
      _cap,
    );
    final wait = infoTime > Duration.zero ? infoTime : Duration(milliseconds: 200 + random.nextInt(1500));
    _phone.zone.parent!.run(
      () => Timer(wait, () {
        // Restarted or on to something else.
        if (asked != _asked || closed || _restarting || _theirs) return;
        if (server.down) return _say('connectionerror');
        loads++;
        changes++;
        _begin(film, at, audio: sound, subtitle: track, cap: cap);
        _changing = false;
        if (!old) return;
        // Of the new one, as that is what its state describes by then.
        _say('playbackstop', _state(placeless: true));
        idleScreens++;
        tv.covered = true;
      }),
    );
  }

  void _setSubtitle(int index) {
    final drawn = _subtitle == imageSubtitle;
    if (index == -1) {
      if (drawn) return _changeStream(subtitle: -1);
      _subtitle = tv.text = -1;
    } else if (_textTracks.contains(index) || drawn) {
      // It says that it is on, whether there is such a track or not.
      if (_textTracks.contains(index)) tv.text = index;
      _subtitle = index;
    } else {
      _changeStream(subtitle: index);
    }
  }

  /// Every command brings the cap along.
  int _cap = 0;

  /// How many of the streams it is given next the device refuses. Its receiver
  /// says nothing of that and goes on telling that it plays; only the media
  /// status has it, as measured.
  int refuses = 0;
  int _media = 0;
  @override
  int get mediaSession => _media;
  bool _refused = false;

  void breakOff() {
    _refused = true;
    _tick?.cancel();
    tv.state = TvState.loading;
    // The one time it is told can get lost.
    if (random.nextBool()) return;
    _tellMedia();
    // And can come with the word of an ordinary stop, as measured.
    if (random.nextBool()) _say('playbackstop', _state(placeless: true));
  }

  void _tellMedia() {
    if (_lost) return;
    final raw = jsonEncode({
      'type': 'MEDIA_STATUS',
      'status': [
        if (tv.plan != null)
          {
            'mediaSessionId': _media,
            'playerState': _refused
                ? 'IDLE'
                : switch (tv.state) {
                    TvState.playing => 'PLAYING',
                    TvState.paused => 'PAUSED',
                    _ => 'BUFFERING',
                  },
            if (_refused) 'idleReason': 'ERROR',
          },
      ],
    });
    later(
      toPhone: true,
      () => _phone.deliver(() {
        if (!closed) _messages.add(raw);
      }),
    );
  }

  @override
  Future<void> askMediaStatus() async {
    if (!_lost) later(toPhone: false, _tellMedia);
  }

  /// Paused for ten minutes it is behind the screensaver, as measured: then
  /// there is only sound, and nothing new begins.
  int _stood = 0;
  int restarts = 0;
  bool _theirs = false;

  /// Something of ours was started over what someone else put on.
  int trampled = 0;
  bool _restarting = false;

  /// Just started, it does not listen yet.
  bool _deaf = false;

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
    _idle();
    // The new one counts its loads from one again, as measured.
    _media = 0;
    tv.covered = false;
    for (var tries = 0; tries < 4; tries++) {
      await Future<void>.delayed(Duration(milliseconds: 2000 + random.nextInt(3000)));
      if (closed) return false;
      if (_lost) continue;
      _restarting = false;
      _deaf = random.nextBool();
      _phone.zone.parent!.run(() => Timer(const Duration(seconds: 2), () => _deaf = false));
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

  void _say(String type, [Map<String, Object?>? data]) {
    if (_lost) return;
    final raw = jsonEncode({'type': type, 'data': data ?? _state()});
    later(
      toPhone: true,
      () => _phone.deliver(() {
        if (!closed) _messages.add(raw);
      }),
    );
  }

  Map<String, Object?> _state({bool placeless = false}) {
    final plan = tv.plan;
    if (plan == null) {
      return {
        'PlayState': {'IsPaused': false, 'PositionTicks': 0, 'VolumeLevel': 40},
      };
    }
    final film = plan['film']! as int;
    return {
      'ItemId': 'film-$film',
      'PlayState': {
        'IsPaused': _paused,
        // While it loads it reports the start, whatever place it was given.
        'PositionTicks': placeless || tv.state == TvState.loading ? 0 : (tv.at * 10000000).round(),
        'AudioStreamIndex': plan['audio'],
        'SubtitleStreamIndex': _subtitle,
        'PlaySessionId': _session,
        'VolumeLevel': 40,
      },
      'NowPlayingItem': {'Id': 'film-$film'},
    };
  }

  @override
  void tell() => _say('playstatechange');
  @override
  void ended(TvEnd end) {}

  void _start(int film, double at, {required int audio, required int subtitle, required int cap}) {
    // As measured: it asks the server how to play it, gets no answer, and says
    // nothing ever again.
    if (server.down) return _idle();
    if (infoTime > Duration.zero) {
      _idle();
      _phone.zone.parent!.run(
        () => Timer(infoTime, () => _begin(film, at, audio: audio, subtitle: subtitle, cap: cap)),
      );
      return;
    }
    _begin(film, at, audio: audio, subtitle: subtitle, cap: cap);
  }

  void _begin(int film, double at, {required int audio, required int subtitle, required int cap}) {
    final drawn = subtitle == imageSubtitle;
    tv.plan = {
      'film': film,
      'begin': 0.0,
      'first': 0.0,
      'audio': audio,
      'cap': cap,
      'burnt': drawn ? subtitle : -1,
    };
    _sessions++;
    _subtitle = subtitle;
    tv
      ..state = TvState.loading
      ..at = at
      ..covered = tv.covered && !old
      ..burnt = drawn ? subtitle : -1
      ..text = drawn ? -1 : subtitle;
    // The television switches one on that has its language, of which the
    // receiver knows nothing.
    if (subtitle < 0 && (picksText || random.nextInt(4) == 0)) tv.text = 3;
    _paused = false;
    _media++;
    _refused = false;
    _secondsLeft = 2 + random.nextInt(9);
    _tick?.cancel();
    _tick = _phone.zone.parent!.run(() => Timer.periodic(const Duration(seconds: 1), (_) => _second()));
    _say('playbackstart');
  }

  int _sinceTold = 0;
  void _second() {
    if (server.down) {
      // What it has ahead lasts a while; then it says it cannot go on.
      if (++_serverGone > _ahead && tv.state != TvState.idle && tv.state != TvState.paused) {
        if (_serverGone.isEven) return breakOff();
        _say('playbackerror');
        return _idle();
      }
      if (tv.state == TvState.loading) return;
    } else {
      _serverGone = 0;
    }
    _stood = tv.state == TvState.paused ? _stood + 1 : 0;
    if (_stood >= 600) tv.covered = true;
    if (tv.state == TvState.loading) {
      if (tv.covered && !old) return;
      if (--_secondsLeft > 0) return;
      if (refuses > 0) {
        refuses--;
        return breakOff();
      }
      tv.state = TvState.playing;
      return tell();
    }
    if (tv.state != TvState.playing) return;
    tv.at += 1;
    if (tv.at >= tv.film.length) return _finished();
    if (++_sinceTold % 5 == 0) _say('playbackprogress');
  }

  void _finished() {
    _say('playbackstop', _state(placeless: true));
    if (_index + 1 >= _items.length) return _idle();
    _index++;
    final film = int.parse(_items[_index].split('-').last);
    _start(film, 0, audio: defaultAudio, subtitle: -1, cap: tv.plan!['cap']! as int);
  }

  void _idle() {
    _tick?.cancel();
    if (tv.plan != null) idleScreens++;
    tv
      ..state = TvState.idle
      ..plan = null;
  }

  void _stop() {
    if (tv.plan == null) return;
    _say('playbackstop', _state(placeless: true));
    _idle();
  }

  @override
  void remoteStop() => _stop();
  @override
  void remotePause() => _pause(true);
  @override
  void remotePlay() {
    // A key wakes it, as far as is known.
    tv.covered = false;
    _pause(false);
  }

  @override
  void takeOver() {
    _stop();
    _theirs = true;
    _phone.zone.parent!.run(() => Timer(const Duration(seconds: 1), () => link(CastLinkEvent.ended)));
  }

  void _pause(bool paused) {
    if (tv.state != TvState.playing && tv.state != TvState.paused) return;
    _paused = paused;
    tv.state = paused ? TvState.paused : TvState.playing;
    tell();
  }

  @override
  Stream<String> get messages => _messages.stream;
  @override
  Stream<CastLinkEvent> get linkEvents => _links.stream;

  @override
  Future<void> sendMessage(String json) async {
    if (_lost) return;
    later(toPhone: false, () => _take(jsonDecode(json) as Map<String, Object?>));
  }

  void _take(Map<String, Object?> message) {
    if (_theirs && message['command'] == 'PlayNow') trampled++;
    if (_deaf || _restarting || _theirs) return;
    _cap = message['maxBitrate'] as int? ?? 0;
    final options = message['options']! as Map<String, Object?>;
    switch (message['command']) {
      case 'Identify':
        // With the very type of a stop.
        _say('playbackstop');
      case 'PlayNow':
        loads++;
        _asked++;
        _changing = false;
        _say('volumechange', {
          'PlayState': {'IsPaused': false, 'PositionTicks': 0, 'VolumeLevel': 40},
        });
        if (tv.plan != null) _stop();
        _items = [for (final item in options['items']! as List) (item as Map)['Id'] as String];
        _index = 0;
        _start(
          int.parse(_items.first.split('-').last),
          (options['startPositionTicks']! as num) / 10000000,
          audio: options['audioStreamIndex'] as int? ?? defaultAudio,
          subtitle: options['subtitleStreamIndex']! as int,
          cap: message['maxBitrate'] as int? ?? 0,
        );
      case 'Stop':
        final going = tv.plan;
        _phone.zone.parent!.run(
          () => Timer(Duration(milliseconds: 100 + random.nextInt(1500)), () {
            if (identical(tv.plan, going)) _stop();
          }),
        );
      case 'Pause':
        _pause(true);
      case 'Unpause':
        _pause(false);
      case 'Seek' when tv.plan != null:
        // Of the running stream; the one on its way begins where it was to.
        final film = tv.plan!['film']! as int;
        final paused = _paused;
        final to = min((options['position']! as num).toDouble(), tv.film.length - 1.0);
        if (!_changing && random.nextBool()) {
          // A conversion begins again there, the old one said to be stopped.
          final plan = tv.plan!;
          _say('playbackstop', _state(placeless: true));
          _start(film, to, audio: plan['audio']! as int, subtitle: _subtitle, cap: plan['cap']! as int);
        } else {
          tv.at = to;
          _paused = paused;
          tell();
        }
      case 'SetSubtitleStreamIndex':
        if (tv.plan == null) return;
        _setSubtitle(options['index']! as int);
        tell();
      case 'SetAudioStreamIndex':
        if (tv.plan == null) return;
        _changeStream(audio: options['index']! as int);
        tell();
    }
  }

  @override
  Future<void> setVolume(double level) async {}
  @override
  final ValueNotifier<RemoteVolumeControl> volumeControl = ValueNotifier(RemoteVolumeControl.adjustable);
  @override
  Future<void> refreshVolumeControl() async {}

  @override
  Future<void> close({required bool stopReceiver}) async {
    closed = true;
    if (stopReceiver) _idle();
    unawaited(_messages.close());
    unawaited(_links.close());
  }
}
