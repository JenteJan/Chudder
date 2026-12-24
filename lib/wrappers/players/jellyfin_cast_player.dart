import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier, kIsWeb;
import 'package:flutter_chrome_cast/flutter_chrome_cast.dart';
import 'package:logging/logging.dart';

import 'package:chudder/wrappers/players/cast/cast_message_transport.dart';
import 'package:chudder/wrappers/players/cast/cast_session_start.dart';
import 'package:chudder/wrappers/players/cast/jellyfin_cast_protocol.dart';
import 'package:chudder/wrappers/players/cast/jellyfin_receiver_player.dart';
import 'package:chudder/wrappers/players/jellyfin_cast_channel.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

final _log = Logger('Cast.jellyfin.native');

/// [CastMessageTransport] over the native Google Cast SDK: custom-namespace
/// messaging via the `flutter_chrome_cast` MethodChannel bridge
/// ([JellyfinCastChannel]), and device volume / teardown via the SDK's session
/// manager.
class NativeCastTransport implements CastMessageTransport, RestartsReceiver {
  /// Of the session with [device], else of the one the SDK holds. [reopen] is
  /// what has to be set up again on a session begun anew.
  NativeCastTransport({GoogleCastDevice? device, this.reopen}) : _device = device {
    _sessionSub = _sessionLinks.listen((event) {
      // Our own restart ends one session and begins the next.
      if (_restarting || _links.isClosed) return;
      _suspended = event == CastLinkEvent.suspended;
      _links.add(event);
    });
  }

  final GoogleCastDevice? _device;
  final Future<void> Function()? reopen;
  final _links = StreamController<CastLinkEvent>.broadcast();
  late final StreamSubscription<CastLinkEvent> _sessionSub;
  final _closed = Completer<void>();
  bool _suspended = false;
  bool _restarting = false;

  @override
  Stream<String> get messages => JellyfinCastChannel.instance.messages;

  @override
  Stream<CastLinkEvent> get linkEvents => _links.stream;

  /// Android relays the SDK's session lifecycle natively; a suspension there is
  /// transient (the SDK reconnects on its own) and only an end or a failed
  /// resume is final. iOS has no such bridge — the provider watches the
  /// plugin's session stream there instead.
  Stream<CastLinkEvent> get _sessionLinks => JellyfinCastChannel.instance.sessionEvents
      .map((event) => switch (event) {
            CastSessionEvent.suspended => CastLinkEvent.suspended,
            CastSessionEvent.resumed => CastLinkEvent.resumed,
            CastSessionEvent.ended => CastLinkEvent.ended,
            CastSessionEvent.lost || CastSessionEvent.resumeFailed => CastLinkEvent.lost,
            CastSessionEvent.started || CastSessionEvent.startFailed => null,
          })
      .where((event) => event != null)
      .cast<CastLinkEvent>();

  @override
  Future<void> sendMessage(String json) => JellyfinCastChannel.instance.sendMessage(jellyfinCastNamespace, json);

  @override
  Future<void> setVolume(double level) async {
    GoogleCastSessionManager.instance.setDeviceVolume(level);
  }

  /// Not on iOS, where the app hears of a session's end from the plugin itself
  /// and would take the cast for over.
  @override
  bool get canRestart => !kIsWeb && Platform.isAndroid && !_closed.isCompleted && !_suspended && !_restarting;

  /// The SDK has no way to start the app again within a session, so this ends
  /// that one, receiver and all, and begins another with the same device.
  @override
  Future<bool> restartReceiver() async {
    final device = _device ?? GoogleCastSessionManager.instance.currentSession?.device;
    if (!canRestart || device == null) return false;
    _restarting = true;
    try {
      if (!await _stillOurs()) {
        _log.info('The device is not ours any more - leaving it alone');
        if (!_links.isClosed) _links.add(CastLinkEvent.ended);
        return false;
      }
      await restartCastSession(
        device,
        ended: JellyfinCastChannel.instance.sessionEvents.where((event) => event == CastSessionEvent.ended || event == CastSessionEvent.lost),
        settled: () => untilQuiet(GoogleCastDiscoveryManager.instance.devicesStream),
        cancel: _closed.future,
      );
      if (_closed.isCompleted) {
        await _endSession();
        return false;
      }
      await reopen?.call();
      return true;
    } catch (error) {
      _log.warning('The receiver did not start again: $error');
      if (!_links.isClosed) _links.add(CastLinkEvent.ended);
      return false;
    } finally {
      _restarting = false;
    }
  }

  /// Whether our own receiver still runs there. Asleep until now, this phone
  /// has not heard yet that someone else took the device: starting over it
  /// would stop what they watch.
  Future<bool> _stillOurs() => castStillOurs(
    ended: _sessionLinks.where((event) => event.isOver),
    answers: JellyfinCastChannel.instance.receiverAnswers,
    connected: () => GoogleCastSessionManager.instance.connectionState == GoogleCastConnectState.connected,
  );

  final _volumeControl = ValueNotifier(RemoteVolumeControl.unknown);

  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => _volumeControl;

  /// Android only: the plugin does not pass the receiver's volume control type
  /// on, so it is read from the device's media route natively. iOS stays
  /// unknown, which keeps the volume controls as they were.
  @override
  Future<void> refreshVolumeControl() async {
    if (kIsWeb || !Platform.isAndroid) return;
    final handling = await JellyfinCastChannel.instance.volumeHandling();
    final control = switch (handling) {
      'fixed' => RemoteVolumeControl.fixed,
      'variable' => RemoteVolumeControl.adjustable,
      _ => null,
    };
    // An unanswered ask keeps what was known.
    if (control != null) _volumeControl.value = control;
  }

  @override
  Future<void> close({required bool stopReceiver}) async {
    if (!_closed.isCompleted) _closed.complete();
    unawaited(_sessionSub.cancel());
    unawaited(_links.close());
    // Left playing, the Cast session is not ended: the receiver takes the
    // last sender signing off for a stop - twice the TV came back empty after
    // "keep playing on the TV". It goes when the app does, the way a phone
    // that walks out of range goes, after which the TV played on; until then
    // the app is simply no longer listening, and picks it up again when asked.
    if (!stopReceiver) {
      _log.info('Leaving the Cast session open, so the TV plays on');
      return;
    }
    await _endSession();
  }

  Future<void> _endSession() async {
    final sessions = GoogleCastSessionManager.instance;
    // Bounded: if the platform channel never replies (session already dead,
    // SDK wedged), teardown must still complete or the whole player swap —
    // and with it disconnect() — hangs forever.
    try {
      await sessions.endSessionAndStopCasting().timeout(const Duration(seconds: 5));
    } catch (error) {
      _log.warning('Ending the Cast session did not complete cleanly: $error');
    }
  }
}

/// The native (mobile) Jellyfin Cast receiver player. Adds the SDK-specific
/// timing logic on top of [JellyfinReceiverPlayer]: rejoin detection,
/// media-status-as-acknowledgment, and stop-before-PlayNow for a live receiver.
class JellyfinCastPlayer extends JellyfinReceiverPlayer {
  JellyfinCastPlayer._(super.transport, super.context, super.deviceName, {required super.onSessionEnded});

  // Set on any sign of life (custom message or active media status), until the
  // receiver is started anew — a live receiver has its listener registered, so one send suffices.
  bool _receiverAlive = false;

  /// A receiver that said nothing on connect was booted by it.
  @override
  bool get launchedReceiver => !_rejoined;

  /// Whether the receiver announced itself on connect: a session that was
  /// already there.
  bool _rejoined = false;
  CastMediaPlayerState? _lastMediaState;

  /// Connects to [device] (launching the receiver app id the SDK was set up
  /// with) and registers the Jellyfin message namespace.
  static Future<JellyfinCastPlayer> connect(
    GoogleCastDevice device,
    JellyfinCastContext context, {
    required void Function() onSessionEnded,
    Duration timeout = const Duration(seconds: 20),
    Future<void>? cancel,
  }) async {
    _log.info('Starting Jellyfin cast session with "${device.friendlyName}"');
    final sessions = GoogleCastSessionManager.instance;
    final alreadyConnected = sessions.connectionState == GoogleCastConnectState.connected &&
        sessions.currentSession?.device?.deviceID == device.deviceID;

    if (!alreadyConnected) {
      await startCastSession(device, timeout: timeout, cancel: cancel);
    }
    return _open(device.friendlyName, context, device: device, onSessionEnded: onSessionEnded);
  }

  /// Attaches to the session the Cast SDK already holds — one it resumed on
  /// its own after the app was closed and opened again.
  static Future<JellyfinCastPlayer> attach(
    String deviceName,
    JellyfinCastContext context, {
    required void Function() onSessionEnded,
  }) {
    _log.info('Rejoining the Cast session on "$deviceName"');
    return _open(deviceName, context, onSessionEnded: onSessionEnded);
  }

  static Future<JellyfinCastPlayer> _open(
    String deviceName,
    JellyfinCastContext context, {
    GoogleCastDevice? device,
    required void Function() onSessionEnded,
  }) async {
    await JellyfinCastChannel.instance.registerNamespace(jellyfinCastNamespace);
    // Android relays the SDK's granular session lifecycle (started/suspended/
    // resumed/ended) natively; iOS has no such bridge and keeps the provider's
    // currentSessionStream fallback.
    if (!kIsWeb && Platform.isAndroid) {
      try {
        await JellyfinCastChannel.instance.startSessionMonitoring();
      } catch (error) {
        _log.warning('Could not start native session monitoring: $error');
      }
    }
    _log.info('Jellyfin cast session connected to "$deviceName"');
    final transport = NativeCastTransport(
      device: device,
      reopen: () => JellyfinCastChannel.instance.registerNamespace(jellyfinCastNamespace),
    );
    final player = JellyfinCastPlayer._(transport, context, deviceName, onSessionEnded: onSessionEnded);

    // A rejoined receiver announces itself right after connect, but the first
    // loadVideo runs before that lands — catch it here so loadVideo takes the
    // safe stop-before-PlayNow path instead of treating a live receiver as a
    // cold boot (which races its internal stop event and wedges the display).
    try {
      await JellyfinCastChannel.instance.messages.first.timeout(const Duration(milliseconds: 1500));
      player._receiverAlive = true;
      player._rejoined = true;
      _log.info('Receiver is already live (rejoined session)');
    } on TimeoutException {
      // Fresh receiver boot — the PlayNow retry schedule handles its startup.
    }
    return player;
  }

  @override
  Future<void> onInit() async {
    // The Cast media status reacts to PlayNow (LOADING) well before the
    // receiver's first custom message — use it as the earliest acknowledgment
    // so the retry loop stops before it can restart playback, and as the idle
    // signal that confirms a Stop.
    subs.add(GoogleCastRemoteMediaClient.instance.mediaStatusStream.listen((status) {
      final state = status?.playerState;
      _lastMediaState = state;
      if (state == CastMediaPlayerState.loading ||
          state == CastMediaPlayerState.buffering ||
          state == CastMediaPlayerState.playing) {
        markAcknowledged('media status ${state!.name}');
      }
      if (state == CastMediaPlayerState.idle) confirmReceiverStopped();
      if (state != null) {
        final broke = state == CastMediaPlayerState.idle && status?.idleReason == GoogleCastMediaIdleReason.error;
        noteMedia(state.name.toUpperCase(), broke: broke);
      }
    }));
  }

  @override
  void receiverStartedAnew() {
    _receiverAlive = false;
    _lastMediaState = null;
  }

  @override
  void markAcknowledged(String via) {
    _receiverAlive = true;
    super.markAcknowledged(via);
  }

  /// Whether the receiver currently has a stream (a rejoined session can carry
  /// a zombie stream from a previous cast).
  bool get _mediaActive =>
      _lastMediaState == CastMediaPlayerState.loading ||
      _lastMediaState == CastMediaPlayerState.buffering ||
      _lastMediaState == CastMediaPlayerState.playing ||
      _lastMediaState == CastMediaPlayerState.paused;

  @override
  Future<void> beginPlayback() async {
    if (!_receiverAlive) {
      startPlayNowAttempts();
      return;
    }
    // A live receiver may still hold a previous stream; PlayNow on top of it
    // races the late stop event and wedges the display. Always stop and wait
    // for idle first (a cheap no-op on an already-idle receiver), then a single
    // PlayNow — the listener is registered, so a duplicate would restart it.
    _log.info('Stopping any active stream on "$deviceName" before PlayNow${_mediaActive ? ' (media active)' : ''}');
    await stopReceiverAndWait(const Duration(seconds: 3));
    _log.info('PlayNow → "$deviceName" (receiver alive, single send)');
    final options = playNowOptions;
    if (options != null) await sendCommand('PlayNow', options);
  }
}
