import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/cast_provider.dart';

/// How long after a cast a television may still be playing by itself: a long
/// film. The app can disconnect and leave it playing, and nothing tells it
/// when that ends.
const Duration kCastMayPlayOn = Duration(hours: 4);

/// Whether something is being cast, or about to be. Asked without making the
/// cast provider: a page is no reason to start casting up, and without it
/// nothing has been cast.
bool castUnderWay(ProviderContainer container) =>
    castMade(container) && container.read(castProvider).status != CastConnectionStatus.idle;

/// Whether anything has set the cast provider up yet.
// What riverpod names in its place, `provider.exist`, is not in it yet.
// ignore: deprecated_member_use
bool castMade(ProviderContainer container) => container.exists(castProvider);

/// Whether a television is playing or may still be; see [CastLately].
final castLatelyProvider = Provider<CastLately>(CastLately.new);

/// Follows the casts of this run of the app, for the pages that ask the server
/// for less while the app hears of everything itself: what a television gets
/// through is only the server's to say.
class CastLately {
  CastLately(this._ref) {
    _follow();
  }

  final Ref _ref;
  bool _follows = false;
  bool _casting = false;
  DateTime? _ended;

  void _follow() {
    if (_follows || !castMade(_ref.container)) return;
    _follows = true;
    _ref.onDispose(
      _ref.read(castProvider.notifier).addListener((cast) {
        final casting = cast.status != CastConnectionStatus.idle;
        if (_casting && !casting) _ended = clock.now();
        _casting = casting;
      }),
    );
  }

  bool get mayStillPlay {
    _follow();
    final ended = _ended;
    return _casting || ended != null && clock.now().difference(ended) <= kCastMayPlayOn;
  }
}
