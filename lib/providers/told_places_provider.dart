import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final toldPlacesProvider = Provider<ToldPlaces>((ref) => ToldPlaces());

/// Where each item was last said to be, and since when it stands there.
///
/// The server takes every report for the newest there is. A film paused here
/// and watched to its end on the television went back to the middle when the
/// player here was closed: the stop told the server the old place again. What
/// has not moved since it was told has nothing to add, however late it says
/// so, and what others did meanwhile stays.
class ToldPlaces {
  final _places = <String, _Place>{};

  /// How long a place may be told again without a second thought: a pause and
  /// the stop right after it are one leave-taking, and other apps hear of the
  /// stop's only.
  static const fresh = Duration(minutes: 1);

  /// A player reads the same frame a little differently each time.
  static const _slack = 20000000;

  static const _maxKept = 20;

  /// [itemId] is being told to stand at [ticks]. Since when it does.
  DateTime moved(String itemId, int ticks) {
    final known = _places[itemId];
    if (known != null && (known.ticks - ticks).abs() <= _slack) return known.since;
    _places.remove(itemId);
    if (_places.length >= _maxKept) _places.remove(_places.keys.first);
    return (_places[itemId] = _Place(ticks, clock.now().toUtc())).since;
  }

  /// The server has it.
  void told(String itemId, int ticks) {
    moved(itemId, ticks);
    _places[itemId]!.told = true;
  }

  /// Whether the server was told this very place some time ago.
  bool isOld(String? itemId, int? ticks) {
    final known = _places[itemId];
    return known != null &&
        ticks != null &&
        known.told &&
        (known.ticks - ticks).abs() <= _slack &&
        clock.now().difference(known.since) > fresh;
  }

  /// The item was closed on the server from here; until it moves there is
  /// nothing more to say about it.
  bool isClosed(String? itemId) => _places[itemId]?.closed ?? false;
  void close(String itemId) => _places[itemId]?.closed = true;
}

class _Place {
  _Place(this.ticks, this.since);
  final int ticks;
  final DateTime since;
  bool told = false;
  bool closed = false;
}
