// Starting a stuck receiver anew: over the desktop's own connection, and
// through the Cast SDK's sessions on a phone.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_chrome_cast/flutter_chrome_cast.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/wrappers/players/cast/cast_message_transport.dart';
import 'package:chudder/wrappers/players/cast/cast_session_start.dart';
import 'package:chudder/wrappers/players/cast/desktop/castv2_channel.dart';
import 'package:chudder/wrappers/players/cast/desktop/desktop_cast_player.dart';
import 'package:chudder/wrappers/players/cast/jellyfin_cast_protocol.dart';
import 'package:chudder/wrappers/players/jellyfin_cast_channel.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

class _Channel implements CastV2Channel {
  _Channel(this.sessionId);

  @override
  final String sessionId;
  final sent = <String>[];
  bool stopped = false;
  bool closed = false;
  bool? runs = true;
  final _messages = StreamController<String>.broadcast();
  final _end = Completer<CastChannelEnd>();

  @override
  Future<bool?> stillRuns({Duration timeout = const Duration(seconds: 5)}) async {
    if (runs == false && !_end.isCompleted) _end.complete(CastChannelEnd.sessionEnded);
    return runs;
  }

  void lose() => _end.complete(CastChannelEnd.connectionLost);

  @override
  String get host => 'tv';
  @override
  int get port => 8009;
  @override
  Stream<String> get customMessages => _messages.stream;
  @override
  Future<CastChannelEnd> get onEnded => _end.future;
  @override
  final volumeControl = ValueNotifier(RemoteVolumeControl.unknown);
  @override
  void sendCustom(String namespace, String json) => sent.add(json);
  @override
  Future<void> stop() async {
    stopped = true;
    if (!_end.isCompleted) _end.complete(CastChannelEnd.closedByUs);
  }

  @override
  Future<void> close() async {
    closed = true;
    if (!_end.isCompleted) _end.complete(CastChannelEnd.closedByUs);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Sessions implements GoogleCastSessionManagerPlatformInterface {
  final log = <String>[];
  final ended = StreamController<CastSessionEvent>.broadcast();
  final _sessions = StreamController<GoogleCastSession?>.broadcast();

  /// How many starts come to nothing first.
  int refusals = 0;
  GoogleCastConnectState _state = GoogleCastConnectState.connected;

  @override
  GoogleCastConnectState get connectionState => _state;
  @override
  Stream<GoogleCastSession?> get currentSessionStream => _sessions.stream;

  @override
  Future<bool> endSessionAndStopCasting() async {
    log.add('stop');
    // Told some time after it was asked for.
    Timer(const Duration(milliseconds: 50), () {
      _state = GoogleCastConnectState.disconnected;
      log.add('stopped');
      ended.add(CastSessionEvent.ended);
    });
    return true;
  }

  @override
  Future<bool> endSession() async => true;

  @override
  Future<bool> startSessionWithDevice(GoogleCastDevice device) async {
    log.add('start');
    if (refusals-- <= 0) _state = GoogleCastConnectState.connected;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('over the desktop\'s connection', () {
    late List<_Channel> opened;
    late List<String?> insteadOf;
    late List<CastLinkEvent> events;
    var failures = 0;
    var taken = false;

    DesktopCastTransport transport(_Channel first) {
      opened = [];
      insteadOf = [];
      events = [];
      final transport = DesktopCastTransport(
        first,
        'app',
        connect:
            (
              host,
              port,
              appId, {
              String? joinSessionId,
              String? insteadOf,
              Duration timeout = const Duration(seconds: 15),
            }) async {
              await Future<void>.delayed(const Duration(seconds: 2));
              if (failures-- > 0) throw TimeoutException('no answer');
              if (taken) throw const CastSessionGoneException('old');
              opened.add(_Channel('new ${opened.length + 1}'));
              _insteadOf(insteadOf);
              return opened.last;
            },
      );
      transport.linkEvents.listen(events.add);
      return transport;
    }

    setUp(() {
      failures = 0;
      taken = false;
      _insteadOf = (session) => insteadOf.add(session);
    });

    test('the app is stopped, started, and spoken to again, and nobody hears of an end', () {
      fakeAsync((async) {
        final old = _Channel('old');
        final link = transport(old);
        bool? back;
        link.restartReceiver().then((value) => back = value);
        expect(link.canRestart, isFalse);
        async.elapse(const Duration(seconds: 3));
        expect(back, isTrue);
        expect(old.stopped, isTrue);
        expect(insteadOf, ['old']);
        expect(link.canRestart, isTrue);
        link.sendMessage('LOAD');
        async.flushMicrotasks();
        expect(opened.single.sent, ['LOAD']);
        expect(events, isEmpty);
      });
    });

    test('it is tried again, and one that never comes back is the end', () {
      fakeAsync((async) {
        failures = 2;
        final link = transport(_Channel('old'));
        bool? back;
        link.restartReceiver().then((value) => back = value);
        async.elapse(const Duration(minutes: 1));
        expect(back, isTrue);
        expect(events, isEmpty);

        failures = 100;
        link.restartReceiver().then((value) => back = value);
        async.elapse(const Duration(minutes: 1));
        expect(back, isFalse);
        expect(events, [CastLinkEvent.ended]);
      });
    });

    for (final (what, runs) in [('and the device says so', false), ('and the connection is dead', null)]) {
      test('someone else took the device $what: nothing of theirs is touched', () {
        fakeAsync((async) {
          taken = true;
          final old = _Channel('old')..runs = runs;
          final link = transport(old);
          bool? back;
          link.restartReceiver().then((value) => back = value);
          async.elapse(const Duration(minutes: 1));
          expect(back, isFalse);
          expect(old.stopped, isFalse);
          expect(insteadOf, isEmpty);
          expect(opened, isEmpty);
          expect(events, [CastLinkEvent.ended]);
        });
      });
    }

    test('someone takes it just as ours is stopped: theirs is left alone', () {
      fakeAsync((async) {
        taken = true;
        final link = transport(_Channel('old'));
        bool? back;
        link.restartReceiver().then((value) => back = value);
        async.elapse(const Duration(minutes: 1));
        expect(back, isFalse);
        expect(opened, isEmpty);
        expect(events, [CastLinkEvent.ended]);
      });
    });

    test('over a dead connection, ours is found again and started anew', () {
      fakeAsync((async) {
        final link = transport(_Channel('old')..runs = null);
        bool? back;
        link.restartReceiver().then((value) => back = value);
        async.elapse(const Duration(minutes: 1));
        expect(back, isTrue);
        expect(opened.first.stopped, isTrue);
        expect(events, isEmpty);
      });
    });

    test('an idle screen is nobody\'s app', () {
      Map<String, dynamic> status(Object? applications) => {
        'type': 'RECEIVER_STATUS',
        'status': {'applications': ?applications},
      };
      expect(receiverStatusShowsAnApp(status(null)), isFalse);
      expect(
        receiverStatusShowsAnApp(
          status([
            {'appId': 'E8C28D3C', 'isIdleScreen': true},
          ]),
        ),
        isFalse,
      );
      expect(
        receiverStatusShowsAnApp(
          status([
            {'appId': 'app', 'sessionId': 'theirs'},
          ]),
        ),
        isTrue,
      );
    });

    test('let go of meanwhile, what comes up is stopped again', () {
      fakeAsync((async) {
        final link = transport(_Channel('old'));
        bool? back;
        link.restartReceiver().then((value) => back = value);
        async.elapse(const Duration(seconds: 1));
        link.close(stopReceiver: true);
        async.elapse(const Duration(seconds: 5));
        expect(back, isFalse);
        expect(opened.single.stopped, isTrue);
        expect(events, isEmpty);
      });
    });

    test('not while the link itself is down', () {
      fakeAsync((async) {
        final old = _Channel('old');
        failures = 100;
        final link = transport(old);
        old.lose();
        async.elapse(const Duration(seconds: 1));
        expect(events, [CastLinkEvent.suspended]);
        expect(link.canRestart, isFalse);
      });
    });
  });

  test('the session of a receiver started anew is the one to come back to', () {
    fakeAsync((async) {
      final anew = <String>[];
      final old = _Channel('old');
      final player = DesktopJellyfinCastPlayer(
        DesktopCastTransport(
          old,
          'app',
          connect:
              (
                host,
                port,
                appId, {
                String? joinSessionId,
                String? insteadOf,
                Duration timeout = const Duration(seconds: 15),
              }) async => _Channel('new'),
        ),
        const JellyfinCastContext(
          serverAddress: 'https://server',
          accessToken: 'token',
          userId: 'user',
          deviceId: 'device',
          serverId: 'server',
          serverVersion: '',
          itemStub: {'Id': 'film', 'Name': 'Film', 'Type': 'Movie', 'MediaType': 'Video', 'IsFolder': false},
          startPosition: Duration.zero,
        ),
        'TV',
        onSessionEnded: () {},
        launchedReceiver: true,
        onSessionId: anew.add,
      );
      void says(String type, {bool paused = false}) => old._messages.add(
        jsonEncode({
          'type': type,
          'data': {
            'ItemId': 'film',
            'PlayState': {'IsPaused': paused, 'PositionTicks': 600000000},
            'NowPlayingItem': {'Id': 'film', 'RunTimeTicks': 36000000000},
          },
        }),
      );
      player.init(VideoPlayerSettingsModel());
      player.loadVideo('', true);
      async.elapse(const Duration(seconds: 5));
      says('playbackprogress');
      async.elapse(const Duration(seconds: 5));
      player.pause();
      says('playbackprogress', paused: true);
      async.elapse(const Duration(minutes: 15));
      expect(anew, isEmpty);
      player.play();
      async.elapse(const Duration(seconds: 10));
      expect(old.stopped, isTrue);
      expect(anew, ['new']);
      expect(player.sessionId, 'new');
      player.leave();
      async.elapse(const Duration(seconds: 1));
    });
  });

  group('through the SDK', () {
    final device = GoogleCastDevice(
      deviceID: 'tv',
      friendlyName: 'TV',
      modelName: null,
      statusText: null,
      deviceVersion: '1',
      isOnLocalNetwork: true,
      category: '',
      uniqueID: 'tv',
    );

    Future<void> restart(_Sessions sessions, {Future<void>? cancel}) => restartCastSession(
      device,
      ended: sessions.ended.stream,
      settled: () async => sessions.log.add('settled'),
      cancel: cancel,
      timeout: const Duration(milliseconds: 100),
      clearStale: () async => false,
      sessionManager: sessions,
    );

    // The SDK's own events, as the app hands them over: a null in their place
    // broke every restart on Android.
    test('the next session waits until the one before is over', () async {
      final sessions = _Sessions();
      await restart(sessions);
      expect(sessions.log, ['stop', 'stopped', 'settled', 'start']);
    });

    test('it is ours only while its receiver answers and the session holds', () async {
      Future<bool> ours(List<bool?> answers, {bool connected = true, bool ends = false}) => castStillOurs(
        ended: ends ? Stream.value(null) : const Stream.empty(),
        answers: () async {
          await Future<void>.delayed(Duration.zero);
          return answers.removeAt(0);
        },
        connected: () => connected,
        settle: Duration.zero,
      );
      expect(await ours([true]), isTrue);
      expect(await ours([false, true]), isTrue);
      expect(await ours([false, false]), isFalse);
      expect(await ours([true], ends: true), isFalse);
      expect(await ours([null]), isTrue);
      expect(await ours([null], connected: false), isFalse);
    });

    test('a start without an answer is tried once more', () async {
      final sessions = _Sessions()..refusals = 1;
      await restart(sessions);
      expect(sessions.log.where((entry) => entry == 'start').length, 2);
    });

    test('called off, it is not started again', () async {
      final sessions = _Sessions()..refusals = 5;
      await expectLater(restart(sessions, cancel: Future.value()), throwsA(isA<CastConnectException>()));
      expect(sessions.log.where((entry) => entry == 'start').length, 1);
    });
  });
}

late void Function(String? session) _insteadOf;
