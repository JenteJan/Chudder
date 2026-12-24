import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket_provider.dart';

/// How old what a page holds may be before something played or marked on it
/// has the page fetched whole again.
const Duration kPageKeepsFor = Duration(minutes: 30);

/// Whether a page has heard of everything that changed since it was fetched,
/// so that after playing or marking something it only has to ask for what that
/// changed.
///
/// It has when the socket has been up all that time - the server's word of new
/// and changed items comes over it - the fetch is not old, and nothing was
/// cast: a television plays on by itself and reports by itself, so only the
/// server knows what it got through.
class PageFreshness {
  PageFreshness(this._ref) {
    final states = _ref.read(jellyfinWebSocketControllerProvider.notifier).connectionState.listen((state) {
      if (state != WebSocketConnectionState.connected) _forget();
    });
    _ref.onDispose(states.cancel);
    _followCast();
  }

  final Ref _ref;
  DateTime? _askedAt;
  DateTime? _fetchedAt;
  bool _followsCast = false;

  void _forget() {
    _askedAt = null;
    _fetchedAt = null;
  }

  /// Told of every cast from here on. Only once something else has made the
  /// cast provider: a page is no reason to start it, and without it nothing
  /// has been cast.
  void _followCast() {
    if (_followsCast || !_castMade(_ref.container)) return;
    _followsCast = true;
    _ref.onDispose(
      _ref.read(castProvider.notifier).addListener((cast) {
        if (cast.status != CastConnectionStatus.idle) _forget();
      }, fireImmediately: false),
    );
  }

  bool get _hearsAll =>
      _ref.read(jellyfinWebSocketControllerProvider.notifier).currentState == WebSocketConnectionState.connected &&
      !castUnderWay(_ref.container);

  /// The page's whole fetch goes out.
  void asking() {
    _followCast();
    _askedAt = _hearsAll ? clock.now() : null;
  }

  /// And has landed.
  void landed() => _fetchedAt = _askedAt;

  bool get current {
    final fetchedAt = _fetchedAt;
    if (fetchedAt == null || !_hearsAll) return false;
    // Made since the fetch, so a cast may have come and gone unseen.
    if (!_followsCast && _castMade(_ref.container)) return false;
    return clock.now().difference(fetchedAt) <= kPageKeepsFor;
  }
}

/// Whether something is being cast, or about to be. Asked without making the
/// cast provider.
bool castUnderWay(ProviderContainer container) =>
    _castMade(container) && container.read(castProvider).status != CastConnectionStatus.idle;

// What riverpod names in its place, `provider.exist`, is not in it yet.
// ignore: deprecated_member_use
bool _castMade(ProviderContainer container) => container.exists(castProvider);
