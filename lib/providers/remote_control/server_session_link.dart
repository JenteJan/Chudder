import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket_provider.dart';
import 'package:chudder/wrappers/players/jellyfin_session_player.dart';
import 'package:chudder/wrappers/players/jellyfin_session_target.dart';

final _log = Logger('Cast.session');

/// How often the server is asked to push the account's sessions while one is
/// being controlled, as the `SessionsStart` "initial delay,interval" pair.
const _sessionsPushSpec = '0,1500';

/// How often the session is asked for instead while the socket is down.
const _pollInterval = Duration(seconds: 3);

/// [JellyfinSessionLink] through this app's server: commands over REST, the
/// target's state from the server's `Sessions` pushes on the shared socket -
/// subscribed only while a session is being controlled - or asked for every
/// few seconds while the socket is down.
class ServerSessionLink implements JellyfinSessionLink {
  ServerSessionLink(this.ref, this.target) : _sessionId = target.sessionId {
    final socket = ref.read(jellyfinWebSocketControllerProvider.notifier);
    _messages = socket.messages.listen(_onMessage);
    _socketStates = socket.connectionState.listen((state) {
      if (state == WebSocketConnectionState.connected) _subscribe();
      _syncPolling();
    });
    _subscribe();
    _syncPolling();
    // What it plays now, without waiting for the first push.
    unawaited(_poll());
  }

  final Ref ref;
  final JellyfinSessionTarget target;

  /// The server's id for the session now; it is a new one when the app there
  /// signs in again, so it is taken from each report by device id.
  String _sessionId;

  final _updates = StreamController<SessionInfoDto?>.broadcast();
  StreamSubscription<Map<String, dynamic>>? _messages;
  StreamSubscription<WebSocketConnectionState>? _socketStates;
  Timer? _pollTimer;
  bool _closed = false;

  JellyfinWebSocketController get _socket => ref.read(jellyfinWebSocketControllerProvider.notifier);
  JellyfinOpenApi get _api => ref.read(jellyApiProvider).api;

  @override
  Stream<SessionInfoDto?> get updates => _updates.stream;

  void _subscribe() {
    if (_closed || _socket.currentState != WebSocketConnectionState.connected) return;
    _socket.send({'MessageType': 'SessionsStart', 'Data': _sessionsPushSpec});
  }

  void _syncPolling() {
    final socketUp = _socket.currentState == WebSocketConnectionState.connected;
    if (_closed || socketUp) {
      _pollTimer?.cancel();
      _pollTimer = null;
      return;
    }
    _pollTimer ??= Timer.periodic(_pollInterval, (_) => unawaited(_poll()));
  }

  Future<void> _poll() async {
    try {
      final sessions = (await _api.sessionsGet(deviceId: target.deviceId)).body ?? const <SessionInfoDto>[];
      _publish(sessions);
    } catch (error) {
      _log.fine('Could not ask for "${target.deviceName}": $error');
    }
  }

  void _onMessage(Map<String, dynamic> message) {
    if (message['MessageType'] != 'Sessions') return;
    final data = message['Data'];
    if (data is! List) return;
    try {
      _publish([
        for (final entry in data)
          if (entry is Map<String, dynamic>) SessionInfoDto.fromJson(entry),
      ]);
    } catch (error) {
      _log.fine('Sessions push not readable: $error');
    }
  }

  void _publish(List<SessionInfoDto> sessions) {
    if (_closed) return;
    final session = sessions.firstWhereOrNull((session) => session.deviceId == target.deviceId);
    final id = session?.id;
    if (id != null && id.isNotEmpty) _sessionId = id;
    _updates.add(session);
  }

  @override
  Future<void> play({
    required List<String> itemIds,
    int startIndex = 0,
    Duration startPosition = Duration.zero,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) async {
    final response = await _api.sessionsSessionIdPlayingPost(
      sessionId: _sessionId,
      playCommand: SessionsSessionIdPlayingPostPlayCommand.playnow,
      itemIds: itemIds,
      startIndex: startIndex,
      startPositionTicks: startPosition.inMicroseconds * 10,
      mediaSourceId: mediaSourceId,
      audioStreamIndex: audioStreamIndex,
      subtitleStreamIndex: subtitleStreamIndex,
    );
    _check(response.isSuccessful, response.statusCode);
  }

  @override
  Future<void> playstate(PlaystateCommand command, {Duration? seekTo}) async {
    final response = await _api.sessionsSessionIdPlayingCommandPost(
      sessionId: _sessionId,
      command: SessionsSessionIdPlayingCommandPostCommand.values.firstWhere((value) => value.value == command.value),
      seekPositionTicks: seekTo == null ? null : seekTo.inMicroseconds * 10,
    );
    _check(response.isSuccessful, response.statusCode);
  }

  @override
  Future<void> command(GeneralCommandType command, [Map<String, String> arguments = const {}]) async {
    final response = await _api.sessionsSessionIdCommandPost(
      sessionId: _sessionId,
      body: GeneralCommand(name: command, arguments: arguments),
    );
    _check(response.isSuccessful, response.statusCode);
  }

  void _check(bool ok, int status) {
    if (!ok) throw StateError('the server answered $status');
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _pollTimer?.cancel();
    await _messages?.cancel();
    await _socketStates?.cancel();
    if (_socket.currentState == WebSocketConnectionState.connected) {
      _socket.send({'MessageType': 'SessionsStop', 'Data': ''});
    }
    await _updates.close();
  }
}
