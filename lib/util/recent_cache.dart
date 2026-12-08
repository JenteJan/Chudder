import 'dart:collection';

/// The last [capacity] values by key: putting one in past the capacity lets
/// the least recently used go.
///
/// [get] and [putIfAbsent] count as a use and move the key to the back;
/// [peek] and [containsKey] only look. A put always counts as a use.
class RecentCache<K, V> {
  RecentCache(this.capacity) : assert(capacity > 0);

  final int capacity;
  final LinkedHashMap<K, V> _entries = LinkedHashMap();

  int get length => _entries.length;
  bool get isEmpty => _entries.isEmpty;
  Iterable<K> get keys => _entries.keys;

  bool containsKey(K key) => _entries.containsKey(key);

  /// The value for [key], or null, without counting it as a use.
  V? peek(K key) => _entries[key];

  /// The value for [key], or null; a hit becomes the most recently used.
  V? get(K key) {
    if (!_entries.containsKey(key)) return null;
    final value = _entries.remove(key) as V;
    _entries[key] = value;
    return value;
  }

  void operator []=(K key, V value) {
    _entries.remove(key);
    _entries[key] = value;
    while (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
  }

  /// The value for [key], computed and kept if there is none yet; either
  /// way it becomes the most recently used.
  V putIfAbsent(K key, V Function() compute) {
    if (_entries.containsKey(key)) return get(key) as V;
    final value = compute();
    this[key] = value;
    return value;
  }

  V? remove(K key) => _entries.remove(key);

  void clear() => _entries.clear();
}
