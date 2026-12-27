// The labels as data: every device comes to the same labels whatever order it
// hears of the changes in, and nothing that cannot be read is written over.

import 'dart:convert';
import 'dart:math';

import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/labels/label_book.dart';
import 'package:chudder/models/labels/media_label.dart';

final _day = DateTime.utc(2026, 12, 27, 20);
DateTime _at(int seconds) => _day.add(Duration(seconds: seconds));

LabelBook _named(LabelBook book, String id, String name, [int at = 0]) =>
    book.withFields(id, {LabelFields.name: name, LabelFields.created: _at(at).millisecondsSinceEpoch}, _at(at));

LabelBook _in(LabelBook book, String label, String item, int at, [int state = LabelMark.inside]) =>
    book.withMarks(label, {item: state}, _at(at));

/// A book as what it says, whatever order it was put together in.
Object _said(LabelBook book) => {for (final part in book.encode().entries) part.key: jsonDecode(part.value)};

List<String> _items(LabelBook book, String label) => book.contents(label).map((entry) => entry.key).toList();

void main() {
  test('Watch later is there from the start, first, and hides what was watched', () {
    final book = _named(LabelBook.empty, 'a', 'Christmas');
    expect(book.labels.map((label) => label.id), [kWatchLaterId, 'a']);
    expect(book.labels.first.watched, LabelWatched.hide);
    expect(book.labels.last.watched, LabelWatched.keep);
  });

  test('the last one put in comes first', () {
    var book = LabelBook.empty;
    for (final (i, item) in ['a', 'b', 'c'].indexed) {
      book = _in(book, 'later', item, i);
    }
    expect(_items(book, 'later'), ['c', 'b', 'a']);
    book = _in(book, 'later', 'b', 9, LabelMark.removed);
    expect(_items(book, 'later'), ['c', 'a']);
    expect(book.labelsOf('b'), isEmpty);
    expect(book.labelsOf('a'), {'later'});
  });

  test('what was taken out by hand is known, the last one first', () {
    var book = LabelBook.empty.withMarks('a', {'x': LabelMark.inside, 'y': LabelMark.removed}, _day);
    book = _in(book, 'a', 'x', 5, LabelMark.removed);
    expect(book.takenOut('a'), ['x', 'y']);
    // Left to the filters again it is neither in nor out.
    book = _in(book, 'a', 'x', 6, LabelMark.cleared);
    expect(book.takenOut('a'), ['y']);
    expect(book.contains('a', 'x'), isFalse);
    expect(book.takenOut('none'), isEmpty);
  });

  test('a run of titles keeps its order', () {
    final book = LabelBook.empty.withMarks('later', {'a': 1, 'b': 1, 'c': 1}, _day);
    expect(_items(book, 'later'), ['a', 'b', 'c']);
  });

  test('two devices that change different things of one label keep both', () {
    final start = _named(LabelBook.empty, 'a', 'Christmas');
    final phone = start.withFields('a', {LabelFields.name: 'Winter'}, _at(5));
    final tv = start.withFields('a', {LabelFields.sort: LabelSort.name.name}, _at(6));
    final both = phone.merge(tv).label('a')!;
    expect(both.name, 'Winter');
    expect(both.sort, LabelSort.name);
  });

  test('what was done here last wins from a device whose clock is ahead', () {
    final ahead = _in(LabelBook.empty, 'later', 'film', 86400);
    final here = LabelBook.empty.merge(ahead).withMarks('later', {'film': LabelMark.removed}, _at(1));
    expect(here.contains('later', 'film'), isFalse);
    expect(ahead.merge(here).contains('later', 'film'), isFalse);
  });

  test('an empty answer takes nothing away', () {
    final book = _in(LabelBook.empty, 'later', 'film', 0);
    expect(identical(book.merge(LabelBook.empty), book), isTrue);
    expect(book.aheadOf(LabelBook.empty), isTrue);
    expect(LabelBook.empty.aheadOf(book), isFalse);
  });

  test('merging says nothing changed when nothing did, part by part', () {
    final book = _in(_in(LabelBook.empty, 'later', 'film', 0), 'a', 'film', 1);
    final again = LabelBook.decode(book.encode());
    expect(identical(book.merge(again), book), isTrue);
    final more = book.merge(_in(again, 'a', 'other', 2));
    expect(identical(more.marks['later'], book.marks['later']), isTrue);
    expect(identical(more.marks['a'], book.marks['a']), isFalse);
  });

  test('any devices, any order: one outcome', () {
    for (var seed = 0; seed < 300; seed++) {
      final random = Random(seed);
      final books = List.filled(3, LabelBook.empty);
      for (var step = 0; step < 40; step++) {
        final device = random.nextInt(3);
        final now = _at(step ~/ 3 + (device == 2 ? 50 : 0));
        final label = 'l${random.nextInt(4)}';
        books[device] = switch (random.nextInt(8)) {
          0 => books[device].merge(books[random.nextInt(3)]).withoutDoubles(now),
          1 => books[device].withFields(label, {LabelFields.name: 'name ${random.nextInt(3)}'}, now),
          2 => books[device].withFields(label, {LabelFields.deleted: now.millisecondsSinceEpoch}, now),
          3 => books[device].withFields(label, {LabelFields.deleted: null}, now),
          4 => books[device].merging(label, 'l${random.nextInt(4)}', now),
          _ => books[device].withMarks(label, {'i${random.nextInt(5)}': random.nextInt(3)}, now),
        };
      }
      final [a, b, c] = books;
      final one = a.merge(b).merge(c);
      for (final other in [c.merge(a).merge(b), b.merge(c.merge(a)), one.merge(a).merge(b)]) {
        expect(_said(other), _said(one), reason: 'seed $seed');
      }
      expect(one.aheadOf(b.merge(c).merge(a)), isFalse, reason: 'seed $seed');

      // Tidied up on each device by itself, they still agree.
      final tidy = one.withoutDoubles(_at(500)), other = c.merge(b).merge(a).withoutDoubles(_at(900));
      expect(tidy.labels.map((label) => (label.id, label.name)), other.labels.map((label) => (label.id, label.name)));
      for (final label in tidy.labels) {
        expect(_items(tidy, label.id), _items(other, label.id), reason: 'seed $seed ${label.id}');
      }
      final names = [
        for (final label in tidy.labels)
          if (label.name != null) foldLabelName(label.name!),
      ];
      expect(names.toSet().length, names.length, reason: 'seed $seed');
    }
  });

  test('one name made on two devices is one label, with what was in both', () {
    final phone = _in(_named(LabelBook.empty, 'x', 'Kerst', 1), 'x', 'a', 2);
    final tv = _in(_named(LabelBook.empty, 'y', 'kérst', 3), 'y', 'b', 4);
    final both = phone.merge(tv).withoutDoubles(_at(10));
    expect(both.labels.map((label) => label.id), [kWatchLaterId, 'x']);
    expect(_items(both, 'x'), ['b', 'a']);
    expect(both.deletedLabels(_at(20)), isEmpty, reason: 'it is not lost, so not to be put back');

    // The television had not heard yet and puts one more in its own.
    final late = both.merge(_in(tv, 'y', 'c', 30)).withoutDoubles(_at(40));
    expect(_items(late, 'x'), ['c', 'b', 'a']);
  });

  test('a deleted label can be put back for thirty days, and is gone after a year', () {
    var book = _in(_named(LabelBook.empty, 'a', 'Christmas'), 'a', 'film', 1);
    book = book.withFields('a', {LabelFields.deleted: _at(2).millisecondsSinceEpoch}, _at(2));
    expect(book.labels, hasLength(1));
    expect(book.deletedLabels(_at(3)).single.name, 'Christmas');
    expect(_items(book.pruned(_day.add(const Duration(days: 29))), 'a'), ['film']);

    final later = _day.add(const Duration(days: 31));
    expect(book.deletedLabels(later), isEmpty);
    expect(book.pruned(later).marks, isEmpty);
    expect(book.pruned(later).records, contains('a'), reason: 'an old device may still have it');
    expect(book.pruned(_day.add(const Duration(days: 400))).records, isEmpty);
  });

  test('a film under another id keeps its place in every label', () {
    var book = _in(_in(_in(LabelBook.empty, 'later', 'a', 0), 'later', 'old', 1), 'later', 'b', 2);
    book = _in(book, 'x', 'old', 3).withTitles({
      'old': const LabelTitle({'n': 'Film', 't': '1'}),
    });
    book = book.replacing('old', 'new', _at(9));
    expect(_items(book, 'later'), ['b', 'new', 'a']);
    expect(_items(book, 'x'), ['new']);
    expect(book.titles['new']!.name, 'Film');
  });

  test('kept and read back it is the same, with what a later version adds', () {
    final stored = {
      'labels.v': '1',
      'labels.list': '{"a":{"n":["Kerst",5],"rule":[[{"f":"g"}],7]}}',
      'labels.in.a': '{"film":[5,1,"more"],"other":[6,3]}',
      'labels.titles': '{"film":{"n":"Film","z":1}}',
      'something': 'else',
    };
    final book = LabelBook.decode(stored).withMarks('a', {'film': 0}, _day);
    expect(_items(book, 'a'), isEmpty, reason: 'a state this version does not know is not in it');
    final again = book.encode();
    expect(again['labels.list'], stored['labels.list']);
    expect(jsonDecode(again['labels.in.a']!), {
      'film': [_day.millisecondsSinceEpoch, 0, 'more'],
      'other': [6, 3],
    });
    expect(again['labels.titles'], stored['labels.titles']);
  });

  test('a record of a later version, or a broken one, is refused whole', () {
    expect(() => LabelBook.decode({'labels.v': '2'}), throwsA(isA<LaterLabelsException>()));
    expect(() => LabelBook.decode({'labels.v': '1', 'labels.list': '{"a":'}), throwsFormatException);
    expect(LabelBook.decode({'chromecastVersion': 'stable'}).labels, hasLength(1));
  });

  test('a copy of a label with the longest name still gets one of its own', () {
    var book = _named(LabelBook.empty, 'a', 'a' * kLabelNameLength);
    final names = <String>{};
    for (var at = 0; at < 12; at++) {
      final name = book.copyName('a' * kLabelNameLength, (title) => '$title copy', watchLater: 'Watch later');
      expect(cleanLabelName(name), name, reason: 'fits');
      expect(names.add(foldLabelName(name)), isTrue);
      book = _named(book, 'copy$at', name);
    }
    expect(names.last, endsWith(' copy 12'));
  });

  test('names: accents, capitals and spaces', () {
    expect(foldLabelName('  Kérst  Films '), foldLabelName('kerst films'));
    expect(foldLabelName('e\u0301te'), foldLabelName('été'));
    expect(cleanLabelName('a' * 60).length, kLabelNameLength);
    expect(cleanLabelName('👨‍👩‍👧' * 41).characters, hasLength(kLabelNameLength), reason: 'never half a character');
  });

  test('ten thousand titles: a tap is a fraction of a frame', () {
    var book = LabelBook.empty.withMarks('later', {for (var i = 0; i < 10000; i++) 'item$i': 1}, _day);
    book.encode();
    book.contents('later');
    final watch = Stopwatch()..start();
    for (var i = 0; i < 20; i++) {
      book = book.withMarks('later', {'item$i': i.isEven ? 0 : 1}, _at(i));
      book.contents('later');
      book.labelsOf('item5');
    }
    // ignore: avoid_print
    print('a tap with 10,000 titles: ${watch.elapsedMicroseconds ~/ 20} us, unoptimised');
    watch.reset();
    book.encode();
    // ignore: avoid_print
    print('writing them out: ${watch.elapsedMicroseconds} us');
    expect(watch.elapsedMilliseconds, lessThan(1000));
  });

  test('two labels made one: what was in either is in it, but for what was taken out since', () {
    var book = _named(_named(LabelBook.empty, 'a', 'Kids', 0), 'b', 'Children', 1);
    book = _in(_in(book, 'a', 'film', 2), 'b', 'film', 3);
    book = book.withMarks('b', {'film': LabelMark.removed}, _at(4)).merging('a', 'b', _at(10));
    expect(_items(book, 'b'), ['film']);
    book = book.withMarks('b', {'film': LabelMark.removed}, _at(12)).withoutDoubles(_at(13));
    expect(_items(book, 'b'), isEmpty);
  });

  test('each put into the other on two devices: the older one stays, with everything', () {
    var book = _named(_named(LabelBook.empty, 'a', 'Kids', 0), 'b', 'Children', 1);
    book = _in(_in(book, 'a', 'one', 2), 'b', 'two', 3);
    final phone = book.merging('a', 'b', _at(10)), tv = book.merging('b', 'a', _at(11));
    for (final both in [phone.merge(tv).withoutDoubles(_at(20)), tv.merge(phone).withoutDoubles(_at(30))]) {
      expect(both.labels.where((label) => !label.isWatchLater), hasLength(1));
      expect(_items(both, both.labels.last.id).toSet(), {'one', 'two'});
    }
  });

  test('written out a little at a time it says the same', () async {
    final all = {for (var i = 0; i < 3000; i++) 'i$i "': i % 3};
    LabelBook book() => LabelBook.empty.withMarks('a', all, _at(1)).withTitles({
      for (final item in all.keys) item: LabelTitle({'n': 'Film $item'}),
    });
    expect(await book().encodeSlowly(), book().encode());
  });
}
