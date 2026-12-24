// How often Home asks for its rows by itself: seldom while the server is heard
// telling the app what changes, every two minutes as soon as that is in doubt.

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/websocket/jellyfin_websocket.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket_provider.dart';
import 'package:chudder/providers/websocket/socket_hearing.dart';
import 'package:chudder/screens/dashboard/home_refresh.dart';

class _Socket extends JellyfinWebSocketController {
  final said = StreamController<Map<String, dynamic>>.broadcast(sync: true);
  final states = StreamController<WebSocketConnectionState>.broadcast(sync: true);

  @override
  WebSocketConnectionState build() => WebSocketConnectionState.connected;

  @override
  Stream<Map<String, dynamic>> get messages => said.stream;

  @override
  Stream<WebSocketConnectionState> get connectionState => states.stream;
}

void main() {
  test("the app's socket is heard by what comes in on it, and lost with it", () {
    final socket = _Socket();
    final container = ProviderContainer(
      overrides: [jellyfinWebSocketControllerProvider.overrideWith(() => socket)],
    );
    addTearDown(container.dispose);
    final hearing = container.read(socketHearingProvider);
    expect(hearing.since, isNull, reason: 'connected is not enough');
    socket.said.add(const {'MessageType': 'KeepAlive'});
    expect(hearing.since, isNotNull);
    socket.states.add(WebSocketConnectionState.reconnecting);
    expect(hearing.since, isNull);
    socket.states.add(WebSocketConnectionState.connected);
    expect(hearing.since, isNull);
  });

  /// A Home looked at all along: its checks each minute, and the minutes it
  /// asked at. The first load is at 0.
  void home(
    void Function(FakeAsync async, SocketHearing hearing, List<int> asked) body, {
    bool Function()? casting,
    bool Function()? upToDate,
    Future<void> Function()? refresh,
  }) {
    fakeAsync((async) {
      final hearing = SocketHearing();
      final asked = <int>[];
      final schedule = HomeRefreshSchedule(
        toldSince: () => (casting?.call() ?? false) ? null : hearing.since,
        upToDate: upToDate,
      );
      void run() => schedule.run(() {
        asked.add(async.elapsed.inMinutes);
        return refresh?.call() ?? Future<void>.value();
      }).ignore();

      run();
      for (var minute = 1; minute <= 120; minute++) {
        async.elapseAfterTimers(minute, () {
          if (schedule.due) run();
        });
      }
      body(async, hearing, asked);
    });
  }

  /// The server's answer to a keep-alive, every half minute from now on.
  void speaks(FakeAsync async, SocketHearing hearing, {required int minutes}) {
    for (var i = 0; i < minutes * 2; i++) {
      hearing.heard();
      async.elapse(const Duration(seconds: 30));
    }
  }

  test('with no socket Home asks every two minutes', () {
    home((async, hearing, asked) {
      async.elapse(const Duration(minutes: 10, seconds: 30));
      expect(asked, [0, 2, 4, 6, 8, 10]);
    });
  });

  test('a socket that is connected and says nothing changes nothing', () {
    home((async, hearing, asked) {
      hearing.onState(WebSocketConnectionState.connected);
      async.elapse(const Duration(minutes: 10, seconds: 30));
      expect(asked, [0, 2, 4, 6, 8, 10]);
    });
  });

  test('while the server is heard Home asks every fifteen minutes', () {
    home((async, hearing, asked) {
      speaks(async, hearing, minutes: 50);
      // Once more after the first load, which was before the first word.
      expect(asked, [0, 2, 17, 32, 47]);
    });
  });

  test('a socket gone silent has Home asking every two minutes again', () {
    home((async, hearing, asked) {
      speaks(async, hearing, minutes: 6);
      expect(asked, [0, 2]);
      async.elapse(const Duration(minutes: 6));
      // The last word was at five and a half; at seven it is still no silence.
      expect(asked, [0, 2, 8, 10, 12]);
    });
  });

  test('a reconnect is followed by one refresh', () {
    home((async, hearing, asked) {
      speaks(async, hearing, minutes: 6);
      hearing.onState(WebSocketConnectionState.reconnecting);
      hearing.onState(WebSocketConnectionState.connecting);
      hearing.onState(WebSocketConnectionState.connected);
      speaks(async, hearing, minutes: 12);
      expect(asked, [0, 2, 7]);
    });
  });

  test('messages that come back after a gap count as a reconnect', () {
    home((async, hearing, asked) {
      speaks(async, hearing, minutes: 4);
      // The computer slept: no word of the socket going, only none said.
      async.elapse(const Duration(seconds: 80));
      speaks(async, hearing, minutes: 10);
      expect(asked, [0, 2, 6], reason: 'the last word was 110 s before the next');
    });
  });

  test('with a cast running Home asks every two minutes, and once more after it', () {
    var casting = false;
    home(casting: () => casting, (async, hearing, asked) {
      speaks(async, hearing, minutes: 5);
      expect(asked, [0, 2]);
      casting = true;
      speaks(async, hearing, minutes: 6);
      expect(asked, [0, 2, 6, 8, 10]);
      casting = false;
      speaks(async, hearing, minutes: 10);
      expect(asked, [0, 2, 6, 8, 10, 12], reason: 'then the socket is enough again');
    });
  });

  test('rows whose last fetch failed are asked for again in two minutes', () {
    var answered = true;
    home(upToDate: () => answered, (async, hearing, asked) {
      speaks(async, hearing, minutes: 5);
      answered = false;
      speaks(async, hearing, minutes: 4);
      expect(asked, [0, 2, 6, 8]);
    });
  });

  test('a refresh that fails does not count', () {
    var fails = false;
    home(refresh: () => fails ? Future.error('gone') : Future.value(), (async, hearing, asked) {
      speaks(async, hearing, minutes: 16);
      expect(asked, [0, 2]);
      fails = true;
      speaks(async, hearing, minutes: 4);
      expect(asked, [0, 2, 17, 19]);
    });
  });
}

extension on FakeAsync {
  /// [check] at [minute], as the page's own timer.
  void elapseAfterTimers(int minute, void Function() check) =>
      run((_) => Future<void>.delayed(Duration(minutes: minute), check));
}
