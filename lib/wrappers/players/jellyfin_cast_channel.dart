import 'dart:async';
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

import 'package:chudder/wrappers/players/cast/cast_drop_check.dart';

final _log = Logger('Cast.session');

/// A granular Cast SDK session lifecycle event, relayed from the native
/// `SessionManagerListener` (see MainActivity). These are the single source of
/// truth for connection state — `suspended` is transient (the SDK
/// auto-reconnects after a network blip) and must NOT be treated as an end.
enum CastSessionEvent {
  started,
  startFailed,
  ended,
  suspended,
  resumed,
  resumeFailed,

  /// Ended for this app, and nothing says that the device stopped.
  lost;

  static CastSessionEvent? fromName(String? name) =>
      CastSessionEvent.values.where((e) => e.name == name).firstOrNull;
}

/// Bridges to the native Cast custom-message channel (see MainActivity), used to
/// talk to the Jellyfin Cast receiver over its `urn:x-cast:com.connectsdk`
/// namespace. The native side sends/receives on the active Cast session that
/// `flutter_chrome_cast` manages (same CastContext singleton).
class JellyfinCastChannel {
  JellyfinCastChannel._();
  static final JellyfinCastChannel instance = JellyfinCastChannel._();

  static const _channel = MethodChannel('uk.jentejan.chudder/cast');
  final StreamController<String> _messages = StreamController<String>.broadcast();
  final StreamController<CastSessionEvent> _sessionEvents = StreamController<CastSessionEvent>.broadcast();
  final StreamController<Map<Object?, Object?>> _mediaStatus = StreamController.broadcast();
  bool _handlerInstalled = false;

  /// Raw JSON messages received from the receiver on the registered namespace.
  Stream<String> get messages => _messages.stream;

  /// Session lifecycle events from the native Cast SDK listener (Android).
  /// Only flows after [startSessionMonitoring].
  Stream<CastSessionEvent> get sessionEvents => _sessionEvents.stream;

  /// What Google's receiver says of the media it plays, as MainActivity puts
  /// it (Android). Only flows while [watchMedia] is on.
  Stream<Map<Object?, Object?>> get mediaStatus => _mediaStatus.stream;

  /// Turns [mediaStatus] on for the session there is, or off.
  Future<bool> watchMedia(bool on) async {
    _ensureHandler();
    return await _channel.invokeMethod<bool>('watchMedia', {'on': on}) ?? false;
  }

  /// How Google's receiver draws the subtitles, as its messages have it.
  Future<void> setTextTrackStyle(Map<String, Object> style) =>
      _channel.invokeMethod('setTextTrackStyle', {'style': jsonEncode(style)});

  /// The names of the SDK's `CastReasonCodes`.
  static Object? _reasonName(Object? reason) => switch (reason) {
        0 => 'unknown',
        1 => 'internal error',
        2 => 'stopped',
        3 => 'receiver app not running',
        4 => 'start failed',
        5 => 'resume failed',
        6 => 'socket error: network lost or device off',
        7 => 'timeout',
        8 => 'network error',
        9 => 'route changed',
        10 => 'app launch error',
        11 => 'cancelled',
        _ => reason,
      };

  void _ensureHandler() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      final args = call.arguments as Map?;
      switch (call.method) {
        case 'onCastMessage':
          final message = args?['message'] as String?;
          if (message != null && !_messages.isClosed) _messages.add(message);
        case 'onMediaStatus':
          if (args != null && !_mediaStatus.isClosed) _mediaStatus.add(args);
        case 'onSessionEvent':
          var event = CastSessionEvent.fromName(args?['event'] as String?);
          // 2 is a session stopped on purpose, 3 one whose app is gone.
          if (event == CastSessionEvent.ended && args?['reason'] != 2 && args?['reason'] != 3) {
            event = CastSessionEvent.lost;
          }
          _log.info('SDK session event: ${args?['event']} (detail: ${args?['detail']}'
              '${args?['reason'] == null ? '' : ', reason: ${_reasonName(args?['reason'])}'})');
          // 2 is a session stopped on purpose, 11 one called off.
          if (args case {'address': final String address, 'reason': final int reason} when reason != 2 && reason != 11) {
            unawaited(checkAfterDrop(address));
          }
          if (event != null && !_sessionEvents.isClosed) _sessionEvents.add(event);
      }
    });
  }

  /// Registers the native `SessionManagerListener` that feeds [sessionEvents].
  /// Requires the Cast SDK (CastContext) to already be initialized. Idempotent.
  Future<void> startSessionMonitoring() async {
    _ensureHandler();
    await _channel.invokeMethod('startSessionMonitoring');
  }

  /// Registers a message-received callback for [namespace] on the active
  /// session. The native side remembers the namespace and re-attaches it when
  /// a session restarts or resumes, so this only needs to be called once per
  /// connect.
  Future<void> registerNamespace(String namespace) async {
    _ensureHandler();
    await _channel.invokeMethod('registerNamespace', {'namespace': namespace});
  }

  /// Sends [message] (a JSON string) on [namespace] to the receiver.
  Future<void> sendMessage(String namespace, String message) async {
    await _channel.invokeMethod('sendMessage', {'namespace': namespace, 'message': message});
  }

  /// Stores the receiver app the Cast SDK starts with (Android). The SDK reads
  /// its options once per process — sometimes before Dart runs, when a tap on
  /// its notification brings a killed app back — so the choice lives natively.
  /// Returns whether the running SDK already uses it; false means the change
  /// applies from the next start of the app.
  Future<bool> setReceiverAppId(String appId) async {
    _ensureHandler();
    return await _channel.invokeMethod<bool>('setReceiverAppId', {'appId': appId}) ?? false;
  }

  /// Asks the watched receiver where it really is (Android); the answer comes
  /// over [mediaStatus].
  Future<void> askMediaStatus() => _channel.invokeMethod('askMediaStatus');

  /// Asks the receiver app of the session for a sign of life (Android): false
  /// when it does not answer, so that it is gone or someone else's by now; null
  /// where the native side has no way to ask.
  Future<bool?> receiverAnswers() async {
    _ensureHandler();
    try {
      return await _channel.invokeMethod<bool>('receiverAnswers').timeout(const Duration(seconds: 6), onTimeout: () => false);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return false;
    }
  }

  /// Lets go of a device the system still has chosen though no session came of
  /// it (Android), so that it can be chosen again. Returns whether there was.
  Future<bool> clearStaleRoute() async {
    _ensureHandler();
    return await _channel.invokeMethod<bool>('clearStaleRoute') ?? false;
  }

  /// Whether the session's device takes volume commands (Android): `fixed`,
  /// `variable`, or null when that is not known. Read from the media route the
  /// Cast SDK publishes for the device, which carries the receiver's volume
  /// control type.
  Future<String?> volumeHandling() async {
    _ensureHandler();
    try {
      return await _channel.invokeMethod<String>('volumeHandling');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// The session the Cast SDK holds right now, connected or resuming (Android),
  /// as the device's id and name; null when there is none.
  Future<({String deviceId, String deviceName, bool connected})?> currentSession() async {
    _ensureHandler();
    final result = await _channel.invokeMethod<Map>('currentSession');
    if (result == null) return null;
    final deviceId = result['deviceId'] as String?;
    if (deviceId == null) return null;
    return (
      deviceId: deviceId,
      deviceName: result['deviceName'] as String? ?? 'Chromecast',
      connected: result['connected'] as bool? ?? false,
    );
  }
}
