import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:logging/logging.dart';

import 'package:chudder/wrappers/players/cast/cast_media_link.dart' show castMediaNamespace;
import 'package:chudder/wrappers/players/cast/cast_message_transport.dart';
import 'package:chudder/wrappers/players/cast/desktop/cast_mdns_discovery.dart';
import 'package:chudder/wrappers/players/cast/desktop/castv2_channel.dart';
import 'package:chudder/wrappers/players/cast/jellyfin_cast_protocol.dart';
import 'package:chudder/wrappers/players/cast/jellyfin_receiver_player.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

final _log = Logger('Cast.jellyfin.desktop');

/// How long to keep trying to get a dropped link back, and how far apart —
/// about a minute in all, the window in which a Wi-Fi hiccup or a sleeping
/// laptop usually comes back.
const _reconnectDelays = [
  Duration(seconds: 1),
  Duration(seconds: 2),
  Duration(seconds: 4),
  Duration(seconds: 8),
  Duration(seconds: 15),
  Duration(seconds: 30),
];

/// How long before each try to start the receiver again.
const _restartDelays = [Duration.zero, Duration(seconds: 2), Duration(seconds: 5), Duration(seconds: 10)];

/// [CastMessageTransport] over a raw CASTV2 socket — the desktop counterpart to
/// `NativeCastTransport` (mobile SDK) and `_WebCastTransport` (Cast Web Sender).
///
/// The desktop has no session manager to hold the session through a dropped
/// connection, so this does what the SDKs do: a lost link is reported as a
/// suspension and the same receiver session is rejoined, and only a session
/// the device itself ended — or one that cannot be reached for a minute —
/// ends the cast.
class DesktopCastTransport implements CastMessageTransport, RestartsReceiver, AsksMediaStatus {
  DesktopCastTransport(
    this._channel,
    this._appId, {
    this.namespace = jellyfinCastNamespace,
    @visibleForTesting this.connect = CastV2Channel.connect,
  }) {
    _watch(_channel);
  }

  CastV2Channel _channel;
  final String _appId;

  /// Opens a channel; [CastV2Channel.connect] but in tests.
  final Future<CastV2Channel> Function(
    String host,
    int port,
    String appId, {
    String? joinSessionId,
    String? insteadOf,
    Duration timeout,
  }) connect;

  /// The namespace [sendMessage] speaks on.
  final String namespace;
  final _messages = StreamController<String>.broadcast();
  final _linkEvents = StreamController<CastLinkEvent>.broadcast();
  StreamSubscription<String>? _messagesSub;
  bool _closed = false;
  bool _stopOnceBack = false;

  bool _restarting = false;

  /// The link is being got back, or the receiver started anew.
  bool _away = false;

  /// The receiver app's session on the device, for rejoining it later.
  String get sessionId => _channel.sessionId;

  @override
  Stream<String> get messages => _messages.stream;

  @override
  Stream<CastLinkEvent> get linkEvents => _linkEvents.stream;

  final _volumeControl = ValueNotifier(RemoteVolumeControl.unknown);
  CastV2Channel? _volumeSource;

  /// The device's volume (0-1) as it last said.
  double? get volumeLevel => _channel.volumeLevel;

  void _followVolumeControl() {
    final control = _channel.volumeControl.value;
    if (control != RemoteVolumeControl.unknown) _volumeControl.value = control;
  }

  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => _volumeControl;

  /// Every receiver status carries it, so there is nothing to ask for.
  @override
  Future<void> refreshVolumeControl() async {}

  void _watch(CastV2Channel channel) {
    _volumeSource?.volumeControl.removeListener(_followVolumeControl);
    _volumeSource = channel;
    channel.volumeControl.addListener(_followVolumeControl);
    _followVolumeControl();
    unawaited(_messagesSub?.cancel());
    _messagesSub = channel.customMessages.listen((message) {
      if (!_messages.isClosed) _messages.add(message);
    });
    unawaited(channel.onEnded.then((reason) {
      // While the receiver is started anew, that sees to it.
      if (_closed || _restarting || !identical(channel, _channel)) return;
      switch (reason) {
        case CastChannelEnd.sessionEnded:
          _emit(CastLinkEvent.ended);
        case CastChannelEnd.connectionLost:
          unawaited(_reconnect());
        case CastChannelEnd.closedByUs:
          break;
      }
    }));
  }

  Future<void> _reconnect() async {
    final lost = _channel;
    _log.info('Link to ${lost.host} lost — rejoining session ${lost.sessionId}');
    _away = true;
    _emit(CastLinkEvent.suspended);
    for (final delay in _reconnectDelays) {
      await Future<void>.delayed(delay);
      if (_closed) return;
      try {
        final channel = await connect(
          lost.host,
          lost.port,
          _appId,
          joinSessionId: lost.sessionId,
          timeout: const Duration(seconds: 8),
        );
        if (_closed) {
          await channel.close();
          return;
        }
        _channel = channel;
        _watch(channel);
        _away = false;
        _log.info('Rejoined session ${lost.sessionId} on ${lost.host}');
        _emit(CastLinkEvent.resumed);
        return;
      } on CastSessionGoneException {
        _log.info('Session ${lost.sessionId} ended while the link was down');
        _emit(CastLinkEvent.ended);
        return;
      } catch (error) {
        _log.fine('Rejoin attempt failed: $error');
      }
    }
    _log.warning('Could not reach ${lost.host} again — ending the cast');
    _emit(CastLinkEvent.ended);
  }

  @override
  bool get canRestart => !_closed && !_away;

  @override
  Future<bool> restartReceiver() async {
    if (!canRestart) return false;
    _away = _restarting = true;
    try {
      return await _restart();
    } finally {
      _restarting = false;
    }
  }

  /// Whether our own app still runs on the device, by the device itself.
  Future<bool> _stillOurs() async {
    final runs = await _channel.stillRuns();
    if (runs != null || _closed) return runs ?? false;
    // No answer: the connection is dead, so over another one.
    for (final delay in _restartDelays) {
      await Future<void>.delayed(delay);
      if (_closed) return false;
      try {
        final channel = await connect(
          _channel.host,
          _channel.port,
          _appId,
          joinSessionId: _channel.sessionId,
          timeout: const Duration(seconds: 8),
        );
        if (_closed) {
          await (_stopOnceBack ? channel.stop() : channel.close());
          return false;
        }
        unawaited(_channel.close());
        _channel = channel;
        _watch(channel);
        return true;
      } on CastSessionGoneException {
        return false;
      } catch (error) {
        _log.info('Asking ${_channel.host} what it runs failed: $error');
      }
    }
    return false;
  }

  Future<bool> _restart() async {
    if (!await _stillOurs()) {
      if (_closed) return false;
      _log.info('$_appId on ${_channel.host} is not ours any more - leaving it alone');
      _emit(CastLinkEvent.ended);
      return false;
    }
    if (_closed) return false;
    final old = _channel;
    // Its end is ours, so nobody hears of it.
    await old.stop();
    for (final delay in _restartDelays) {
      if (!_closed) await Future<void>.delayed(delay);
      if (_closed) return false;
      try {
        final channel = await connect(old.host, old.port, _appId, insteadOf: old.sessionId);
        if (_closed) {
          await (_stopOnceBack ? channel.stop() : channel.close());
          return false;
        }
        _channel = channel;
        _watch(channel);
        _away = false;
        _log.info('$_appId started anew on ${old.host} (session ${channel.sessionId})');
        return true;
      } on CastSessionGoneException {
        _log.info('Someone else took ${old.host} meanwhile');
        break;
      } catch (error) {
        _log.info('Starting $_appId anew on ${old.host} failed: $error');
      }
    }
    _emit(CastLinkEvent.ended);
    return false;
  }

  void _emit(CastLinkEvent event) {
    if (!_linkEvents.isClosed) _linkEvents.add(event);
  }

  @override
  Future<void> sendMessage(String json) async => _channel.sendCustom(namespace, json);

  int _asked = 0;

  @override
  Future<void> askMediaStatus() async =>
      _channel.sendCustom(castMediaNamespace, jsonEncode({'type': 'GET_STATUS', 'requestId': ++_asked}));

  @override
  Future<void> setVolume(double level) async {
    _channel.setVolume(level);
  }

  @override
  Future<void> close({required bool stopReceiver}) async {
    if (_closed) return;
    _closed = true;
    _stopOnceBack = stopReceiver;
    _volumeSource?.volumeControl.removeListener(_followVolumeControl);
    await (stopReceiver ? _channel.stop() : _channel.close());
    await _messagesSub?.cancel();
    await _messages.close();
    await _linkEvents.close();
  }
}

/// The desktop Jellyfin Cast receiver player (Windows/Linux/macOS).
///
/// Deliberately thin, like [WebJellyfinCastPlayer]: the mobile subclass carries
/// SDK-specific timing workarounds (rejoin detection, media-status-as-ack) that
/// don't apply here, because we own the connection and know the receiver is
/// listening before we send anything.
class DesktopJellyfinCastPlayer extends JellyfinReceiverPlayer {
  @visibleForTesting
  DesktopJellyfinCastPlayer(DesktopCastTransport super.transport, super.context, super.deviceName,
      {required super.onSessionEnded, required this.launchedReceiver, this.onSessionId});

  @override
  final bool launchedReceiver;

  /// Told the [sessionId] of a receiver that was started anew.
  final void Function(String sessionId)? onSessionId;

  @override
  void receiverStartedAnew() => onSessionId?.call(sessionId);

  /// The receiver session on the device, remembered so a restarted app can
  /// rejoin it.
  String get sessionId => (transport as DesktopCastTransport).sessionId;

  /// Connects to [device] with receiver app [appId], joining the app if it
  /// already runs there. With [joinSessionId] only that session is joined
  /// (after a restart of this app); a [CastSessionGoneException] says it is
  /// over.
  static Future<DesktopJellyfinCastPlayer> connect(
    CastDeviceInfo device,
    String appId,
    JellyfinCastContext context, {
    required void Function() onSessionEnded,
    void Function(String sessionId)? onSessionId,
    String? joinSessionId,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    _log.info('Starting Jellyfin cast session with "${device.name}" (${device.host})');
    final channel = await CastV2Channel.connect(
      device.host,
      device.port,
      appId,
      joinSessionId: joinSessionId,
      timeout: timeout,
    );
    return DesktopJellyfinCastPlayer(DesktopCastTransport(channel, appId), context, device.name,
        onSessionEnded: onSessionEnded, onSessionId: onSessionId, launchedReceiver: channel.launched);
  }
}
