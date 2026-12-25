import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/cast_lately_provider.dart';
import 'package:chudder/providers/library_changes_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket_provider.dart';

/// How often this app has had the server change something about its items:
/// edited or deleted one, put one in a collection or a playlist. What is
/// watched or a favourite is not in it, as that is told to every page by
/// itself (see [userDataUpdatesProvider]).
final ownChangesProvider = Provider<OwnChanges>((ref) => OwnChanges());

class OwnChanges {
  int count = 0;

  static const _kinds = {'items', 'collections', 'playlists', 'videos', 'audio', 'library'};

  /// Told of every request the server has answered.
  void sent(String method, Uri url) {
    if (const {'GET', 'HEAD', 'OPTIONS'}.contains(method.toUpperCase())) return;
    final path = [for (final segment in url.pathSegments) segment.toLowerCase()];
    if (!path.any(_kinds.contains)) return;
    // Questions, asked with a POST, and the end of a conversion.
    if (path.contains('playbackinfo') || path.contains('activeencodings')) return;
    if (path.contains('remotesearch') && !path.contains('apply')) return;
    count++;
  }
}

/// What the app hears while a page has another open over it, so that back on
/// it the page need not load itself again when nothing happened.
///
/// On the notifiers themselves: Riverpod holds back what a page out of sight
/// listens to.
class WhileAway {
  WhileAway(this._container) : _changesBefore = _container.read(ownChangesProvider).count {
    final socket = _container.read(jellyfinWebSocketControllerProvider.notifier);
    _missed = socket.currentState != WebSocketConnectionState.connected || _mayBeCast;
    final states = socket.connectionState.listen((state) {
      if (state != WebSocketConnectionState.connected) _missed = true;
    });
    _stop = [
      () => unawaited(states.cancel()),
      _container.read(userDataUpdatesProvider.notifier).addListener((update) {
        if (update != null) marked.addAll(update.byId.keys);
      }, fireImmediately: false),
      _container.read(libraryChangesProvider.notifier).addListener((change) {
        if (change != null) _libraryChanged = true;
      }, fireImmediately: false),
    ];
  }

  final ProviderContainer _container;
  final int _changesBefore;
  late final bool _castKnown = castMade(_container);
  late final List<void Function()> _stop;
  bool _missed = false;
  bool _libraryChanged = false;

  /// What was watched, marked or made a favourite, by id.
  final Set<String> marked = {};

  /// A television plays on and reports by itself, also after the app let go
  /// of it; see [CastLately]. One started and ended meanwhile, by a cast
  /// provider that was not there before, went by unseen.
  bool get _mayBeCast =>
      _container.read(castLatelyProvider).mayStillPlay || (!_castKnown && castMade(_container));

  /// Whether something may have changed that [marked] does not tell of.
  bool get otherwiseChanged =>
      _missed || _mayBeCast || _libraryChanged || _container.read(ownChangesProvider).count != _changesBefore;

  void dispose() {
    for (final stop in _stop) {
      stop();
    }
  }
}
