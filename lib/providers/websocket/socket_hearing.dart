import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/websocket/jellyfin_websocket.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket_provider.dart';

/// How long the socket may say nothing before it is in doubt. The server
/// answers every keep-alive and one goes out every half minute, so this is
/// two of them gone unanswered.
const kSocketSilence = Duration(seconds: 90);

/// Listens in on the app's socket, and does nothing to it.
final socketHearingProvider = Provider<SocketHearing>((ref) {
  final socket = ref.read(jellyfinWebSocketControllerProvider.notifier);
  final hearing = SocketHearing();
  final messages = socket.messages.listen((_) => hearing.heard());
  final states = socket.connectionState.listen(hearing.onState);
  ref.onDispose(() {
    messages.cancel();
    states.cancel();
  });
  return hearing;
});

/// Since when the server has been heard on the socket without a gap.
///
/// Being connected is not enough: a server can take the socket and then never
/// send a word over it, and a connection that died on the way still counts as
/// up for minutes. What the app was not told in such a time it has to ask for,
/// so only a socket messages keep coming in on stands in for asking.
class SocketHearing {
  DateTime? _since;
  DateTime? _last;

  /// Null while the socket is down, silent, or has not said anything yet.
  DateTime? get since {
    final last = _last;
    return last == null || clock.now().difference(last) > kSocketSilence ? null : _since;
  }

  void heard() {
    final now = clock.now();
    final last = _last;
    // After a silence it starts anew: something may have been missed in it.
    if (last == null || now.difference(last) > kSocketSilence) _since = now;
    _last = now;
  }

  void onState(WebSocketConnectionState state) {
    if (state == WebSocketConnectionState.connected) return;
    _since = null;
    _last = null;
  }
}
