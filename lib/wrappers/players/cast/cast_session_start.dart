import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter_chrome_cast/flutter_chrome_cast.dart';
import 'package:logging/logging.dart';

import 'package:chudder/wrappers/players/jellyfin_cast_channel.dart';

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

/// Waits until [events] has been silent for [quiet], at most [limit].
///
/// After a change of receiver Android publishes its Cast devices anew, in a
/// few rounds over most of a second. A device chosen in between is connected
/// and dropped again with the entry it was chosen by.
Future<void> untilQuiet(
  Stream<Object?> events, {
  Duration quiet = const Duration(milliseconds: 800),
  Duration limit = const Duration(seconds: 4),
}) async {
  final done = Completer<void>();
  void finish() {
    if (!done.isCompleted) done.complete();
  }

  var silence = Timer(quiet, finish);
  final end = Timer(limit, finish);
  final sub = events.listen((_) {
    silence.cancel();
    silence = Timer(quiet, finish);
  }, onError: (_) {});
  await done.future;
  silence.cancel();
  end.cancel();
  unawaited(sub.cancel());
}

/// Asks the Cast SDK for a session with [device] and waits until it is
/// connected.
///
/// Gives up early when the SDK reports the attempt over (it went from
/// connecting back to no session), when [cancel] completes, or after
/// [timeout]. In every give-up case the SDK's own attempt is ended too, so a
/// slow TV can't pop up connected a minute after the user moved on.
///
/// [clearStale] lets go of a device left chosen by a try that came to nothing.
///
/// Android publishes its devices anew while it starts looking and when a
/// session ends, and drops a session begun with an entry it has just replaced
/// within milliseconds. That says nothing about the TV, so a refusal that
/// quick is tried once more when the devices have [settled].
Future<void> startCastSession(
  GoogleCastDevice device, {
  required Duration timeout,
  Future<void>? cancel,
  Future<bool> Function()? clearStale,
  Future<void> Function()? settled,
  GoogleCastSessionManagerPlatformInterface? sessionManager,
}) async {
  settled ??= Platform.isAndroid ? () => untilQuiet(GoogleCastDiscoveryManager.instance.devicesStream) : null;
  var cancelled = false;
  unawaited(cancel?.then((_) => cancelled = true));
  final tried = Stopwatch()..start();
  Future<void> attempt() => _startCastSession(
        device,
        timeout: timeout,
        cancel: cancel,
        clearStale: clearStale,
        sessionManager: sessionManager,
      );
  try {
    await attempt();
  } on CastConnectException catch (error) {
    final replaced = error.failure == CastConnectFailure.refused && tried.elapsed < const Duration(seconds: 2);
    if (!replaced || settled == null) rethrow;
    await settled();
    if (cancelled) throw const CastConnectException(CastConnectFailure.cancelled);
    _log.info('Asking "${device.friendlyName}" once more, now that the devices have settled');
    await attempt();
  }
}

/// Whether the session the SDK holds is still that of our own app: not when
/// [ended] tells otherwise meanwhile, or the receiver does not [answers].
/// Where it cannot be asked, the SDK gets a moment to catch up with what it
/// slept through.
Future<bool> castStillOurs({
  required Stream<Object?> ended,
  required Future<bool?> Function() answers,
  required bool Function() connected,
  Duration settle = const Duration(seconds: 2),
}) async {
  var over = false;
  final sub = ended.listen((_) => over = true);
  try {
    var answer = await answers();
    // One answer can get lost.
    if (answer == false && !over) answer = await answers();
    if (answer == null) await Future<void>.delayed(settle);
    return !over && answer != false && connected();
  } finally {
    unawaited(sub.cancel());
  }
}

/// Ends the session with [device] and the app on it, and begins another there.
///
/// [ended] tells of the end of a session, which the SDK reports some time after
/// it was asked for: a session asked for before that gets the old one, or none.
Future<void> restartCastSession(
  GoogleCastDevice device, {
  required Stream<Object?> ended,
  required Future<void> Function() settled,
  Future<void>? cancel,
  Duration timeout = const Duration(seconds: 20),
  Duration endTimeout = const Duration(seconds: 5),
  Future<bool> Function()? clearStale,
  GoogleCastSessionManagerPlatformInterface? sessionManager,
}) async {
  final sessions = sessionManager ?? GoogleCastSessionManager.instance;
  // Taken to nothing first: the stream is one of the SDK's own events, and a
  // timeout on that has no null to give.
  final over = ended.first.then<void>((_) {}).timeout(endTimeout, onTimeout: () {});
  await sessions.endSessionAndStopCasting().timeout(endTimeout, onTimeout: () => false);
  await over;
  await settled();
  for (var last = false; ; last = true) {
    try {
      return await startCastSession(
        device,
        timeout: timeout,
        cancel: cancel,
        clearStale: clearStale,
        settled: settled,
        sessionManager: sessionManager,
      );
    } on CastConnectException catch (error) {
      if (last || error.failure == CastConnectFailure.cancelled) rethrow;
    }
  }
}

Future<void> _startCastSession(
  GoogleCastDevice device, {
  required Duration timeout,
  Future<void>? cancel,
  Future<bool> Function()? clearStale,
  GoogleCastSessionManagerPlatformInterface? sessionManager,
}) async {
  clearStale ??= Platform.isAndroid ? JellyfinCastChannel.instance.clearStaleRoute : null;
  Future<void> letGo() async {
    try {
      if (await clearStale?.call() ?? false) _log.info('Let go of a device chosen before without a session');
    } catch (error) {
      _log.fine('Clearing the chosen device: $error');
    }
  }

  await letGo();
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
  unawaited(
    cancel?.then((_) {
      if (!outcome.isCompleted) outcome.complete(CastConnectFailure.cancelled);
    }),
  );

  try {
    await sessions.startSessionWithDevice(device);
    if (sessions.connectionState == GoogleCastConnectState.connected && !outcome.isCompleted) {
      outcome.complete(null);
    }
    final failure = await outcome.future;
    if (failure == null) return;
    _log.warning(
      'Cast session to "${device.friendlyName}" did not start: ${failure.name}'
      '${failure == CastConnectFailure.noAnswer ? ' after ${timeout.inSeconds}s' : ''}',
    );
    try {
      await sessions.endSession().timeout(const Duration(seconds: 3));
    } catch (error) {
      _log.fine('Ending the unfinished Cast session: $error');
    }
    await letGo();
    throw CastConnectException(failure);
  } finally {
    timer.cancel();
    await sub.cancel();
  }
}
