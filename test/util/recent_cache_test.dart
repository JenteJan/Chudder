import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/recent_cache.dart';

void main() {
  test('past its capacity the least recently used goes', () {
    final cache = RecentCache<String, int>(2)
      ..['a'] = 1
      ..['b'] = 2;
    expect(cache.get('a'), 1);
    cache['c'] = 3;
    expect(cache.keys, ['a', 'c']);
    expect(cache.containsKey('b'), isFalse);
  });

  test('peek and containsKey only look', () {
    final cache = RecentCache<String, int>(2)
      ..['a'] = 1
      ..['b'] = 2;
    expect(cache.peek('a'), 1);
    expect(cache.containsKey('a'), isTrue);
    cache['c'] = 3;
    expect(cache.keys, ['b', 'c']);
  });

  test('putting a key again moves it to the back with the new value', () {
    final cache = RecentCache<String, int>(2)
      ..['a'] = 1
      ..['b'] = 2
      ..['a'] = 10
      ..['c'] = 3;
    expect(cache.keys, ['a', 'c']);
    expect(cache.peek('a'), 10);
  });

  test('putIfAbsent computes once and counts a hit as a use', () {
    final cache = RecentCache<String, int>(2);
    var computed = 0;
    int compute() => ++computed;
    expect(cache.putIfAbsent('a', compute), 1);
    expect(cache.putIfAbsent('b', compute), 2);
    expect(cache.putIfAbsent('a', compute), 1);
    cache['c'] = 3;
    expect(computed, 2);
    expect(cache.keys, ['a', 'c']);
  });
}
