import 'dart:async';

import 'package:flutter_chrome_cast/flutter_chrome_cast.dart';
import 'package:logging/logging.dart';

final _log = Logger('Cast.session');

/// Why a cast connect did not get through. The picker turns this into a plain
/// sentence; the technical detail only goes to the cast log.
enum CastConnectFailure {
  /// The device never answered in time (asleep, off, or a poor Wi-Fi link).
  noAnswer,

  /// The device answered but the Cast SDK gave up on the session.
  refused,

  /// The user stopped waiting.
  cancelled,
}

class CastConnectException implements Exception {
  const CastConnectException(this.failure, [this.detail]);

  final CastConnectFailure failure;
  final String? detail;

  @override
  String toString() => 'CastConnectException(${failure.name}${detail == null ? '' : ': $detail'})';
}

/// Asks the Cast SDK for a session with [device] and waits until it is
/// connected.
///
/// Gives up early when the SDK reports the attempt over (it went from
/// connecting back to no session), when [cancel] completes, or after
/// [timeout]. In every give-up case the SDK's own attempt is ended too, so a
/// slow TV can't pop up connected a minute after the user moved on.
Future<void> startCastSession(
  GoogleCastDevice device, {
  required Duration timeout,
  Future<void>? cancel,
  GoogleCastSessionManagerPlatformInterface? sessionManager,
}) async {
  final sessions = sessionManager ?? GoogleCastSessionManager.instance;
  final outcome = Completer<CastConnectFailure?>();
  var started = false;
  final sub = sessions.currentSessionStream.listen((session) {
    final state = session?.connectionState;
    _log.fine('Session state: ${state?.name}');
    if (outcome.isCompleted) return;
    if (state == GoogleCastConnectState.connected) {
      outcome.complete(null);
    } else if (state == GoogleCastConnectState.connecting) {
      started = true;
    } else if (started && (session == null || state == GoogleCastConnectState.disconnected)) {
      // The SDK's onSessionStartFailed lands here: the session it was
      // building is gone.
      outcome.complete(CastConnectFailure.refused);
    }
  });
  final timer = Timer(timeout, () {
    if (!outcome.isCompleted) outcome.complete(CastConnectFailure.noAnswer);
  });
  unawaited(cancel?.then((_) {
    if (!outcome.isCompleted) outcome.complete(CastConnectFailure.cancelled);
  }));

  try {
    await sessions.startSessionWithDevice(device);
    if (sessions.connectionState == GoogleCastConnectState.connected && !outcome.isCompleted) {
      outcome.complete(null);
    }
    final failure = await outcome.future;
    if (failure == null) return;
    _log.warning('Cast session to "${device.friendlyName}" did not start: ${failure.name}'
        '${failure == CastConnectFailure.noAnswer ? ' after ${timeout.inSeconds}s' : ''}');
    try {
      await sessions.endSession().timeout(const Duration(seconds: 3));
    } catch (error) {
      _log.fine('Ending the unfinished Cast session: $error');
    }
    throw CastConnectException(failure);
  } finally {
    timer.cancel();
    await sub.cancel();
  }
}
