/// The order a library's grid pages through once its first page came from the
/// library kept on the device: the device's further pages at once, and the
/// server's answer to each taken in behind them.
///
/// Only ids. What has been on screen keeps its place whatever the server says;
/// what has not follows the server's order, and what the device has beyond
/// that. So nothing moves under the reader, and once the server has sent its
/// last page the grid holds just what it sent.
class LocalPages {
  LocalPages({required this.matches, required this.firstPage}) : wanted = firstPage {
    for (final (index, id) in matches.indexed) {
      _place[id] = index;
    }
  }

  /// The device's whole answer, in order.
  final List<String> matches;
  final Map<String, int> _place = {};

  final int firstPage;

  /// How many titles are to be on the page.
  int wanted;

  /// What the server has sent, in its order.
  final Set<String> _served = {};
  bool _finished = false;

  /// The first of [matches] the server has not got to yet.
  int _next = 0;

  final Set<String> _seen = {};
  final Set<String> _gone = {};

  /// How far the place of a title in the two answers may differ before it says
  /// nothing of how far the server has got: one of the two sorts it elsewhere.
  static const _nearby = 200;

  /// [id] has been laid out on the page, on screen or just off it.
  void see(String id) => _seen.add(id);

  /// [id] was taken off the server or out of the grid. Whether the server's
  /// pages so far held it: its next one then starts one earlier.
  bool remove(String id) {
    _gone.add(id);
    return _served.contains(id);
  }

  /// Whether [id] is on the page or still to come on it.
  bool knows(String id) => !_gone.contains(id) && (_place.containsKey(id) || _served.contains(id));

  int _nextAfter(List<String> page) {
    final sent = _served.length + page.length;
    for (final id in page.reversed) {
      final place = _place[id];
      if (place != null && (place + 1 - sent).abs() <= _nearby) return place < _next ? _next : place + 1;
    }
    return _next;
  }

  /// What the device has where the server's next [page] has nothing: gone
  /// there, or passed over because something above it went and all that
  /// followed moved up a place between two pages. Only the server can say
  /// which. Its first page passes nothing over.
  List<String> doubted(List<String> page, {required bool last}) {
    if (_served.isEmpty) return const [];
    final sent = {..._served, ...page};
    return [
      for (final id in matches.getRange(_next, last ? matches.length : _nextAfter(page)))
        if (!sent.contains(id) && !_gone.contains(id)) id,
    ];
  }

  /// Takes in the server's next [page], and those of [doubted] that are
  /// [there] after all, each ahead of what follows it on the device.
  void serve(List<String> page, {required bool last, List<String> there = const []}) {
    _next = _nextAfter(page);
    _finished = last;
    final passed = there.where((id) => !_served.contains(id)).toList();
    for (final id in page) {
      final place = _place[id];
      while (place != null && passed.isNotEmpty && _place[passed.first]! < place) {
        _served.add(passed.removeAt(0));
      }
      _served.add(id);
    }
    _served.addAll(passed);
  }

  /// The titles for the page, given the ones [shown] on it now.
  List<String> order(List<String> shown) {
    // Up to the last one seen. The first page alone is replaced whole, as it
    // is by the server's answer to anything: what is new belongs at its top.
    final kept = wanted > firstPage ? shown.lastIndexWhere(_seen.contains) + 1 : 0;
    final ids = <String>{
      ...shown.take(kept),
      ..._served,
      if (!_finished) ...matches.skip(_next),
    }..removeAll(_gone);
    return _finished ? ids.toList() : ids.take(wanted > kept ? wanted : kept).toList();
  }
}
