import 'dart:collection';

/// Merges several lists into one order as they arrive page by page, each
/// already in that order - the libraries of one page, each sorted by the
/// server.
///
/// An item comes out once nothing still to arrive can go ahead of it: while
/// every source that has pages left has at least one item waiting, the
/// smallest waiting item is the next in the whole order. A source that runs
/// dry with pages left holds the rest back until its next page is [add]ed;
/// [hungry] names those.
///
/// A k-way merge over a heap of the sources' first items: each item out costs
/// a comparison or two per level of a heap as deep as the log of the number
/// of sources, and nothing already merged is looked at again.
class SortedPagesMerge<S, T> {
  /// [distinct]: an item that comes from more than one source - a
  /// collection holding films from two libraries, folded in by both - comes
  /// out once, the first time.
  SortedPagesMerge(Iterable<S> sources, this.compare, {bool distinct = false}) : _seen = distinct ? <T>{} : null {
    for (final source in sources) {
      _queues[source] = ListQueue<T>();
    }
  }

  final int Function(T a, T b) compare;

  /// What each source has sent and not yet given up, in its order. The
  /// insertion order of the sources breaks ties between them.
  final LinkedHashMap<S, ListQueue<T>> _queues = LinkedHashMap();
  final Set<S> _finished = {};
  final Set<T>? _seen;

  Iterable<S> get sources => _queues.keys;

  /// Sources with pages left and nothing waiting: nothing more can come out
  /// until each of them has sent its next page.
  Iterable<S> get hungry => _queues.keys.where((source) => !_finished.contains(source) && _queues[source]!.isEmpty);

  bool isFinished(S source) => _finished.contains(source);

  /// Every source has sent its last page.
  bool get allFinished => _finished.length == _queues.length;

  /// Nothing left waiting, and nothing left to come.
  bool get isDone => allFinished && _queues.values.every((queue) => queue.isEmpty);

  /// [source]'s next [page], in order after the ones before it; [last] when
  /// it has nothing more to send.
  void add(S source, Iterable<T> page, {required bool last}) {
    _queues[source]!.addAll(page);
    if (last) _finished.add(source);
  }

  /// The next items of the whole order, as many as can be known, up to [max]
  /// (no limit when null).
  List<T> take([int? max]) {
    final out = <T>[];
    if (max != null && max <= 0) return out;
    if (hungry.isNotEmpty) return out;

    // The heap holds the sources with something waiting, smallest first item
    // on top; a tie goes to the source listed first.
    final order = {for (final (index, source) in _queues.keys.indexed) source: index};
    final heap = <S>[
      for (final entry in _queues.entries)
        if (entry.value.isNotEmpty) entry.key,
    ];
    bool less(S a, S b) {
      final result = compare(_queues[a]!.first, _queues[b]!.first);
      return result < 0 || (result == 0 && order[a]! < order[b]!);
    }

    void siftDown(int index) {
      final length = heap.length;
      while (true) {
        final left = index * 2 + 1;
        if (left >= length) return;
        final right = left + 1;
        var smallest = right < length && less(heap[right], heap[left]) ? right : left;
        if (!less(heap[smallest], heap[index])) return;
        final swap = heap[index];
        heap[index] = heap[smallest];
        heap[smallest] = swap;
        index = smallest;
      }
    }

    for (var i = heap.length ~/ 2 - 1; i >= 0; i--) {
      siftDown(i);
    }

    while (heap.isNotEmpty && (max == null || out.length < max)) {
      final source = heap.first;
      final queue = _queues[source]!;
      final item = queue.removeFirst();
      if (_seen == null || _seen.add(item)) out.add(item);
      if (queue.isNotEmpty) {
        siftDown(0);
        continue;
      }
      // Run dry: out of the heap, and if it has pages left, nothing more can
      // be known until the next one is here.
      final last = heap.removeLast();
      if (heap.isNotEmpty) {
        heap[0] = last;
        siftDown(0);
      }
      if (!_finished.contains(source)) break;
    }
    return out;
  }
}
