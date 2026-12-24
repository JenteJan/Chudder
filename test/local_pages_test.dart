// The order a grid paged from the device keeps while the server's pages come
// in behind it: nothing seen moves, and nothing is doubled or passed over.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/library_cache/local_pages.dart';

List<String> _titles(int from, int until) => [for (var i = from; i < until; i++) 't$i'];

void main() {
  /// A page of the grid as the notifier keeps it.
  late List<String> shown;
  late LocalPages pages;

  void open(List<String> device) {
    pages = LocalPages(matches: device, firstPage: 10);
    shown = pages.order(const []);
  }

  void scroll({required int seenTo}) {
    shown.take(seenTo).forEach(pages.see);
    pages.wanted = shown.length + 10;
    shown = pages.order(shown);
  }

  void serve(List<String> page, {bool last = false, bool Function(String id)? there}) {
    final doubted = pages.doubted(page, last: last);
    pages.serve(page, last: last, there: doubted.where(there ?? (_) => true).toList());
    shown = pages.order(shown);
  }

  test('a server that agrees changes nothing', () {
    open(_titles(0, 25));
    expect(shown, _titles(0, 10));
    scroll(seenTo: 10);
    scroll(seenTo: 20);
    expect(shown, _titles(0, 25));
    serve(_titles(0, 10));
    serve(_titles(10, 20));
    expect(shown, _titles(0, 25));
    serve(_titles(20, 25), last: true);
    expect(shown, _titles(0, 25));
  });

  test("the first page alone is the server's, whole", () {
    open(_titles(0, 25));
    shown.forEach(pages.see);
    serve(['new', ..._titles(0, 9)]);
    expect(shown, ['new', ..._titles(0, 9)]);
    scroll(seenTo: 10);
    expect(shown, ['new', ..._titles(0, 19)], reason: 'and the device goes on where it ends');
  });

  test('a title the device did not have goes in its place where nobody has been', () {
    open(_titles(0, 40));
    scroll(seenTo: 10);
    scroll(seenTo: 12);
    serve(_titles(0, 10));
    serve([..._titles(10, 15), 'new', ..._titles(15, 19)]);
    expect(shown, [..._titles(0, 15), 'new', ..._titles(15, 29)]);
  });

  test('a title above the reader waits for the first row not seen yet', () {
    open(_titles(0, 40));
    scroll(seenTo: 10);
    scroll(seenTo: 18);
    serve(_titles(0, 10));
    serve([..._titles(10, 15), 'new', ..._titles(15, 19)]);
    expect(shown.take(18), _titles(0, 18), reason: 'nothing seen moved');
    expect(shown.skip(18), ['new', ..._titles(18, 29)]);
  });

  test('titles sorted another way are each there once, and what was seen stays', () {
    open(_titles(0, 30));
    scroll(seenTo: 10);
    scroll(seenTo: 15);
    final server = [..._titles(0, 8), 't12', 't20', 't8', 't9', 't11', 't10', ..._titles(13, 20), ..._titles(21, 30)];
    serve(server.sublist(0, 10));
    expect(shown.take(15), _titles(0, 15));
    serve(server.sublist(10, 20));
    serve(server.sublist(20), last: true);
    expect(shown.take(15), _titles(0, 15));
    expect(shown.toSet(), server.toSet());
    expect(shown, hasLength(30));
  });

  test('a title taken off the server between two pages passes none over', () {
    open(_titles(0, 30));
    scroll(seenTo: 10);
    serve(_titles(0, 10));
    // t3 went: the second page starts at what is now the eleventh.
    serve(_titles(11, 21), there: (id) => id == 't10');
    serve(_titles(21, 30), last: true);
    expect(shown, _titles(0, 30), reason: 't10 was passed over and is there');
  });

  test('a title that is gone leaves where it was not seen', () {
    open(_titles(0, 30));
    scroll(seenTo: 10);
    serve(_titles(0, 10));
    serve([..._titles(10, 14), ..._titles(15, 21)], there: (_) => false);
    serve(_titles(21, 30), last: true);
    expect(shown, [..._titles(0, 14), ..._titles(15, 30)]);
  });

  test('what a count from before an addition leaves out at the end is still shown', () {
    open(_titles(0, 20));
    scroll(seenTo: 10);
    serve(_titles(0, 10));
    // Something was added above: this page starts one back and ends one short,
    // at the count of the first.
    serve(_titles(9, 19), last: true);
    expect(shown, _titles(0, 20));
  });

  test('a title removed is in no page to come, and the next one starts a place back', () {
    open(_titles(0, 30));
    scroll(seenTo: 10);
    serve(_titles(0, 10));
    expect(pages.knows('t3'), isTrue);
    expect(pages.remove('t3'), isTrue);
    expect(pages.knows('t3'), isFalse, reason: 'told twice, counted once');
    expect(pages.remove('t15'), isFalse);
    shown.remove('t3');
    serve(_titles(10, 20).where((id) => id != 't15').toList());
    serve(_titles(20, 30), last: true);
    expect(shown, _titles(0, 30).where((id) => id != 't3' && id != 't15'));
  });
}
