import 'dart:async';

import 'package:flutter_chrome_cast/flutter_chrome_cast.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/cast/cast_session_start.dart';

/// Stands in for the Cast SDK: [start] decides what the session stream does
/// after a startSessionWithDevice.
class _FakeSessions implements GoogleCastSessionManagerPlatformInterface {
  _FakeSessions(this.start);

  final void Function(_FakeSessions sessions) start;
  final _controller = StreamController<GoogleCastSession?>.broadcast();
  GoogleCastConnectState _state = GoogleCastConnectState.disconnected;
  int endCalls = 0;

  void emit(GoogleCastConnectState? state) {
    if (state != null) _state = state;
    _controller.add(state == null ? null : _session(state));
  }

  @override
  Stream<GoogleCastSession?> get currentSessionStream => _controller.stream;

  @override
  GoogleCastConnectState get connectionState => _state;

  @override
  Future<bool> startSessionWithDevice(GoogleCastDevice device) async {
    start(this);
    return true;
  }

  @override
  Future<bool> endSession() async {
    endCalls++;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

GoogleCastSession _session(GoogleCastConnectState state) => _Session(
      device: _device,
      sessionID: 's',
      connectionState: state,
      currentDeviceMuted: false,
      currentDeviceVolume: 1,
      deviceStatusText: '',
    );

class _Session extends GoogleCastSession {
  _Session({
    required super.device,
    required super.sessionID,
    required super.connectionState,
    required super.currentDeviceMuted,
    required super.currentDeviceVolume,
    required super.deviceStatusText,
  });
}

final _device = GoogleCastDevice(
  deviceID: 'tv',
  friendlyName: 'TV Living Room',
  modelName: 'Google TV',
  statusText: null,
  deviceVersion: '1',
  isOnLocalNetwork: true,
  category: 'cast',
  uniqueID: 'tv',
);

Future<CastConnectFailure?> _run(_FakeSessions sessions, {Duration timeout = const Duration(seconds: 20), Future<void>? cancel}) async {
  try {
    await startCastSession(_device, timeout: timeout, cancel: cancel, sessionManager: sessions);
    return null;
  } on CastConnectException catch (error) {
    return error.failure;
  }
}

void main() {
  test('connects when the SDK reports connected', () async {
    final sessions = _FakeSessions((s) {
      s.emit(GoogleCastConnectState.connecting);
      scheduleMicrotask(() => s.emit(GoogleCastConnectState.connected));
    });
    expect(await _run(sessions), isNull);
    expect(sessions.endCalls, 0);
  });

  test('a failed start ends the wait at once instead of after the timeout', () async {
    final sessions = _FakeSessions((s) {
      s.emit(GoogleCastConnectState.connecting);
      Timer(const Duration(milliseconds: 50), () => s.emit(null));
    });
    final watch = Stopwatch()..start();
    expect(await _run(sessions), CastConnectFailure.refused);
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    expect(sessions.endCalls, 1);
  });

  test('a stale empty session before the attempt starts is not a failure', () async {
    final sessions = _FakeSessions((s) {
      s.emit(null);
      s.emit(GoogleCastConnectState.connecting);
      Timer(const Duration(milliseconds: 20), () => s.emit(GoogleCastConnectState.connected));
    });
    expect(await _run(sessions), isNull);
  });

  test('a silent TV times out and the SDK attempt is ended', () async {
    final sessions = _FakeSessions((s) => s.emit(GoogleCastConnectState.connecting));
    expect(await _run(sessions, timeout: const Duration(milliseconds: 100)), CastConnectFailure.noAnswer);
    expect(sessions.endCalls, 1);
  });

  test('cancel stops waiting and ends the SDK attempt', () async {
    final cancel = Completer<void>();
    final sessions = _FakeSessions((s) {
      s.emit(GoogleCastConnectState.connecting);
      Timer(const Duration(milliseconds: 30), cancel.complete);
    });
    final watch = Stopwatch()..start();
    expect(await _run(sessions, cancel: cancel.future), CastConnectFailure.cancelled);
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    expect(sessions.endCalls, 1);
  });
}
