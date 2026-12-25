import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'package:chudder/providers/websocket/websocket_connect.dart';
import 'package:chudder/providers/websocket/websocket_log.dart';
import 'package:chudder/util/redact_secrets.dart';

/// WebSocket connection state.
///
/// Moved here from `lib/models/syncplay/syncplay_models.dart` so the
/// socket layer no longer depends on SyncPlay models.
enum WebSocketConnectionState {
  disconnected,
  connecting,
  connected,
  reconnecting,
}

/// Pure platform classification for the lifecycle gate.
///
/// A "phone" (Android/iOS handheld, not Android-TV/leanback) is the only
/// platform that gets the background/resume disconnect-reconnect cycle.
/// Desktop, Web, and Android-TV/leanback stay always-alive.
///
/// Kept as a free function with no Flutter-binding dependency so it is
/// unit-testable without `TestWidgetsFlutterBinding`.
bool isPhonePlatform({
  required bool isWeb,
  required TargetPlatform platform,
  required bool leanBackMode,
}) {
  if (isWeb) {
    return false;
  }
  final isAndroidOrIos = platform == TargetPlatform.android || platform == TargetPlatform.iOS;
  return isAndroidOrIos && !leanBackMode;
}

/// Base delay of the reconnect ladder, doubled per attempt.
const Duration kBaseReconnectDelay = Duration(seconds: 2);

/// Ceiling of the reconnect ladder. Reached at attempt 4 and held forever
/// after: a socket that keeps knocking every 30s costs nothing and is the
/// difference between "SyncPlay came back on its own" and "restart the app".
const Duration kMaxReconnectDelay = Duration(seconds: 30);

/// Backoff before reconnect attempt [attempt] (0-based).
///
/// Exponential up to [kMaxReconnectDelay], then flat - the ladder never ends.
/// It used to stop after five attempts, which is only ~62s of trying: any
/// network blip longer than a minute (a laptop sleeping, a proxy dropping the
/// connection, wifi handing over) left the socket down for the entire
/// remaining life of the process. Nothing on desktop asked it to try again,
/// and `SyncPlayController.joinGroup` bails on `!isConnected` without so much
/// as contacting the server - so every later join failed instantly with
/// "Failed to join group" and no trace on either side.
///
/// Kept as a pure free function, like [isPhonePlatform], so the ladder is
/// unit-testable without a socket or a Flutter binding.
Duration reconnectDelay(
  int attempt, {
  Duration base = kBaseReconnectDelay,
  Duration max = kMaxReconnectDelay,
}) {
  if (attempt <= 0) {
    return base;
  }
  // Cap the shift before it overflows / balloons; 2^30 * base is already
  // astronomically past `max` for any sane base.
  final shift = attempt > 30 ? 30 : attempt;
  final scaled = base * (1 << shift);
  return scaled > max ? max : scaled;
}

/// How long a handshake may take. Without a limit of its own it had the
/// system's, which on Linux and Android is over two minutes.
const kSocketHandshakeTimeout = Duration(seconds: 15);

/// How long a handshake may be under way for someone who needs the socket now
/// to wait for it rather than start over.
const _handshakeIsFresh = Duration(seconds: 3);

/// How long a reconnect waits for the old socket to be closed. The order
/// matters to the server - it takes a closed socket for its session leaving -
/// but a connection that died never says goodbye.
const _closeWait = Duration(seconds: 2);

/// How long the server gets to answer when the socket has gone quiet.
const _silenceAnswer = Duration(seconds: 5);

/// How long after the server says it is going away (a nightly restart, an
/// update) a socket that drops or cannot connect is that restart, not a
/// fault: a restart took about forty seconds before the socket was back.
const kServerRestartGrace = Duration(minutes: 2);

/// Whether a socket failure at [now] belongs to a restart the server
/// announced at [announcedAt].
bool serverRestartExplains(DateTime? announcedAt, DateTime now) =>
    announcedAt != null && now.difference(announcedAt) < kServerRestartGrace;

/// The messages a server sends as it goes away.
const _serverLeaving = {'ServerShuttingDown', 'ServerRestarting'};

/// Manages a single WebSocket connection to the Jellyfin server.
///
/// App-level shared connection (formerly `WebSocketManager`, owned by
/// SyncPlay). Connection / keep-alive / reconnect logic is unchanged.
class JellyfinWebSocket {
  JellyfinWebSocket({
    required this.serverUrl,
    required this.token,
    required this.deviceId,
    this.headers = const {},
    @visibleForTesting this.open = connectWebSocket,
  });

  /// Opens the connection. A seam for tests.
  final WebSocketChannel Function(Uri uri, {Map<String, String> headers}) open;

  final String serverUrl;
  final String token;
  final String deviceId;

  /// The same Authorization header the app's requests carry. The server ties
  /// the socket to a session by the DeviceId in it; without it, the socket
  /// went to the device the token was issued to, so a second window - which
  /// calls itself `<id>-2` - had its SyncPlay group in one session and its
  /// socket in another, and never heard a word from the group.
  final Map<String, String> headers;

  WebSocketChannel? _channel;

  /// Whether [_channel]'s handshake is done.
  bool _channelReady = false;

  /// Which connection counts. It moves on with every connect, close and drop,
  /// and whatever an earlier connection still has to say - a handshake that
  /// comes through late, a done event - is ignored: two connects at once used
  /// to leave both sockets up and every message handled twice.
  int _generation = 0;

  /// When the handshake under way was started.
  DateTime? _connectingSince;

  /// When this connection last brought anything, and whether the server
  /// answers keep-alives on it (see [_keepAliveTick]).
  DateTime? _lastHeard;
  bool _keepAlivesAnswered = false;
  Timer? _keepAliveTimer;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;

  /// Set only by [disconnect]: the caller wants this socket to stay down.
  /// Previously expressed by pinning `_reconnectAttempts` to the give-up
  /// threshold, which conflated "the user closed it" with "it has failed a
  /// lot" - and, since the threshold was also reachable by plain bad luck,
  /// made a transient outage indistinguishable from a deliberate close.
  bool _closedByCaller = false;

  /// When the server last said it was going away (see [kServerRestartGrace]).
  DateTime? _serverLeftAt;

  /// Whether it was told that the socket cannot connect, since it last could.
  /// Every try after that says the same: twice a minute with the server away,
  /// they pushed everything else out of the error log.
  bool _failureTold = false;

  bool get _restartExplains => serverRestartExplains(_serverLeftAt, DateTime.now());

  final _connectionStateController = StreamController<WebSocketConnectionState>.broadcast();
  final _messageController = StreamController<Map<String, dynamic>>.broadcast();

  Stream<WebSocketConnectionState> get connectionState => _connectionStateController.stream;
  Stream<Map<String, dynamic>> get messages => _messageController.stream;

  WebSocketConnectionState _currentState = WebSocketConnectionState.disconnected;
  WebSocketConnectionState get currentState => _currentState;

  /// Build WebSocket URL for Jellyfin
  Uri get _webSocketUri {
    final baseUri = Uri.parse(serverUrl);
    final scheme = baseUri.scheme == 'https' ? 'wss' : 'ws';
    final basePath = baseUri.path.replaceAll(RegExp(r'/+$'), '');
    return Uri(
      scheme: scheme,
      host: baseUri.host,
      port: baseUri.port,
      path: '$basePath/socket',
      queryParameters: {
        // Jellyfin 12 renamed the socket's query-string auth parameter from
        // `api_key` to `ApiKey`; a 12.x server rejects the handshake outright
        // when only the old name is sent. Older servers (<= 10.11) bind only
        // `api_key`, and the names differ by more than case so neither binds
        // the other. Send both so a single build works against either — the
        // server ignores whichever parameter it does not know.
        'api_key': token,
        'ApiKey': token,
        // The server ignores this (measured on Jellyfin 12: the Authorization
        // header decides, see [headers]); kept for the web, which cannot send
        // headers and only ever runs as the first copy.
        'deviceId': deviceId,
      },
    );
  }

  /// The socket URI with every token-bearing query parameter masked, for
  /// logging; the log files mask its host as well (see logSafeText).
  String get _redactedUri => redactSecrets(_webSocketUri.toString());

  /// Connect to WebSocket
  Future<void> connect() async {
    if (_currentState == WebSocketConnectionState.connected || _currentState == WebSocketConnectionState.connecting) {
      return;
    }

    // Asking to connect revokes an earlier deliberate close.
    _closedByCaller = false;
    _reconnectTimer?.cancel();
    final generation = ++_generation;
    unawaited(_dropChannel());
    _connectingSince = clock.now();
    _updateState(WebSocketConnectionState.connecting);

    try {
      log('WebSocket: Connecting to $_redactedUri');
      final channel = _channel = open(_webSocketUri, headers: headers);
      await channel.ready.timeout(kSocketHandshakeTimeout);
      // Whoever moved on has closed this one.
      if (generation != _generation) return;

      _channelReady = true;
      _lastHeard = null;
      _keepAlivesAnswered = false;
      _updateState(WebSocketConnectionState.connected);
      _reconnectAttempts = 0;
      _failureTold = false;

      channel.stream.listen(
        (data) {
          if (generation == _generation) _handleMessage(data);
        },
        onError: (Object error) => _handleError(generation, error),
        onDone: () => _handleDone(generation),
      );
    } catch (e) {
      if (generation != _generation) return;
      final expected = _restartExplains || _failureTold;
      log('WebSocket connection failed: $e', expected: expected);
      if (!expected) _failureTold = true;
      _dropped();
    }
  }

  /// Lets go of the current channel and closes it. The answer is for the
  /// caller who wants the server to have heard of the close first; it comes
  /// within [_closeWait] whatever the connection does. A channel still in its
  /// handshake is not waited for at all: its close only comes about once the
  /// handshake is done, and never when that fails.
  Future<void> _dropChannel() async {
    final channel = _channel;
    final ready = _channelReady;
    _channel = null;
    _channelReady = false;
    if (channel == null) return;
    final closed = channel.sink.close().then<void>((_) {}, onError: (_) {});
    if (ready) await closed.timeout(_closeWait, onTimeout: () {});
  }

  /// The connection is gone and nobody asked for that: try again.
  void _dropped() {
    _generation++;
    _keepAliveTimer?.cancel();
    unawaited(_dropChannel());
    _updateState(WebSocketConnectionState.disconnected);
    _scheduleReconnect();
  }

  /// Disconnect from WebSocket
  Future<void> disconnect() async {
    _reconnectTimer?.cancel();
    _keepAliveTimer?.cancel();
    _closedByCaller = true; // Prevent auto-reconnect
    _generation++;

    final closed = _dropChannel();
    _updateState(WebSocketConnectionState.disconnected);
    await closed;
  }

  /// Force reconnect (e.g., after app resume)
  /// Resets attempt counter and immediately reconnects
  Future<void> forceReconnect() async {
    _reconnectTimer?.cancel();
    _keepAliveTimer?.cancel();
    final generation = ++_generation;
    _reconnectAttempts = 0;
    final closed = _dropChannel();
    _updateState(WebSocketConnectionState.disconnected);
    await closed;
    // Someone else connected or closed it in the meantime.
    if (generation != _generation) return;
    await connect();
  }

  /// For someone who needs the socket now: connects at once rather than when
  /// the next try is due. A handshake that has only just begun is left to
  /// finish, as starting over would only take longer.
  Future<void> revive() async {
    if (_currentState == WebSocketConnectionState.connected) return;
    final since = _connectingSince;
    if (_currentState == WebSocketConnectionState.connecting &&
        since != null &&
        clock.now().difference(since) < _handshakeIsFresh) {
      return;
    }
    await forceReconnect();
  }

  /// Whether the server still answers on this socket: a keep-alive is sent
  /// and anything at all coming back within [timeout] counts, the server
  /// echoing each keep-alive it is sent.
  Future<bool> answersWithin(Duration timeout) async {
    if (_currentState != WebSocketConnectionState.connected) return false;
    final answer = _messageController.stream.first.then((_) => true).timeout(timeout, onTimeout: () => false);
    _sendKeepAlive();
    try {
      return await answer;
    } catch (_) {
      return false;
    }
  }

  /// Send a message through WebSocket
  void send(Map<String, dynamic> message) {
    if (_currentState != WebSocketConnectionState.connected) {
      log('Cannot send message: WebSocket not connected');
      return;
    }

    try {
      _channel?.sink.add(json.encode(message));
    } catch (e) {
      log('Failed to send WebSocket message: $e');
    }
  }

  /// Send keep-alive message
  void _sendKeepAlive() {
    send({'MessageType': 'KeepAlive'});
  }

  void _handleMessage(dynamic data) {
    _lastHeard = clock.now();
    try {
      final message = json.decode(data as String) as Map<String, dynamic>;
      final messageType = message['MessageType'] as String?;

      // Log all received messages for debugging (except KeepAlive spam)
      if (messageType != 'KeepAlive' && messageType != 'RefreshProgress') {
        // The whole payload only for SyncPlay, whose messages are small and
        // whose traces are read; a Sessions payload is kilobytes, and
        // stringifying it for a log line was paid on the UI isolate for
        // every one the server pushed.
        final isSyncPlay = messageType?.startsWith('SyncPlay') ?? false;
        log(isSyncPlay || kDebugMode ? 'WebSocket: Received message: $message' : 'WebSocket: Received $messageType');
      }

      if (_serverLeaving.contains(messageType)) _serverLeftAt = DateTime.now();

      if (messageType == 'KeepAlive') _keepAlivesAnswered = true;

      // Handle ForceKeepAlive to set up keep-alive interval
      if (messageType == 'ForceKeepAlive') {
        final timeoutSeconds = message['Data'] as int? ?? 60;
        _setupKeepAlive(timeoutSeconds);
      }

      // Forward message to listeners
      _messageController.add(message);
    } catch (e) {
      log('Failed to parse WebSocket message: $e\nRaw data: $data');
    }
  }

  void _handleError(int generation, Object error) {
    if (generation != _generation) return;
    log('WebSocket error: $error', expected: _restartExplains);
    _dropped();
  }

  void _handleDone(int generation) {
    if (generation != _generation) return;
    log('WebSocket connection closed');
    _dropped();
  }

  void _setupKeepAlive(int timeoutSeconds) {
    _keepAliveTimer?.cancel();
    // Send keep-alive at half the timeout interval
    final interval = Duration(seconds: (timeoutSeconds * 0.5).round());
    _keepAliveTimer = Timer.periodic(interval, (_) => _keepAliveTick(Duration(seconds: timeoutSeconds)));
  }

  /// Sends the keep-alive, and looks whether the ones before it were
  /// answered. A connection whose other end vanished - a router started anew,
  /// a VPN gone, a night's sleep - counts as connected until the system gives
  /// up on it, on a television or Linux a quarter of an hour later, and all
  /// that time nothing the server tells arrives.
  ///
  /// Only where the server has answered one on this connection: one that
  /// never does is not gone, and would be reconnected for ever. And only once
  /// it has not answered this one either: a reconnect puts a SyncPlay member
  /// out of its group, and after a sleep the messages may still be on their
  /// way in.
  Future<void> _keepAliveTick(Duration timeout) async {
    final heard = _lastHeard;
    if (!_keepAlivesAnswered || heard == null || clock.now().difference(heard) < timeout) {
      _sendKeepAlive();
      return;
    }
    final generation = _generation;
    if (await answersWithin(_silenceAnswer) || generation != _generation) return;
    log('WebSocket: nothing heard for ${clock.now().difference(heard).inSeconds}s, reconnecting');
    await forceReconnect();
  }

  void _scheduleReconnect() {
    if (_closedByCaller) {
      log('WebSocket: closed by caller, not reconnecting');
      return;
    }

    _reconnectTimer?.cancel();
    _updateState(WebSocketConnectionState.reconnecting);

    final delay = reconnectDelay(_reconnectAttempts);
    _reconnectAttempts++;

    log('WebSocket: scheduling reconnect in ${delay.inSeconds}s (attempt $_reconnectAttempts)');
    _reconnectTimer = Timer(delay, connect);
  }

  void _updateState(WebSocketConnectionState state) {
    _currentState = state;
    _connectionStateController.add(state);
  }

  /// Dispose resources
  Future<void> dispose() async {
    await disconnect();
    await _connectionStateController.close();
    await _messageController.close();
  }
}
