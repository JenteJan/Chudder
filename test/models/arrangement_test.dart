import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/arrangement.dart';

List<Placed> _on(String keys) => [for (final key in keys.split('')) (key: key, shown: true)];

String _text(List<Placed> places) => [for (final place in places) place.shown ? place.key : '-${place.key}'].join();

void main() {
  test('nothing kept is the usual order', () {
    expect(_text(arrange(const [], _on('abc'))), 'abc');
  });

  test('what is new goes behind the one it usually follows', () {
    expect(_text(arrange(const ['c', 'a'], _on('abc'))), 'cab');
    expect(_text(arrange(const ['c', 'b'], _on('abc'))), 'acb');
  });

  test('something new that is off by itself stays off', () {
    expect(_text(arrange(const ['b'], [(key: 'a', shown: false), (key: 'b', shown: true)])), '-ab');
  });

  test('what is not there now is left out, and kept for when it is', () {
    final places = arrange(const ['x', '-b', 'a'], _on('ab'));
    expect(_text(places), '-ba');
    expect(storedArrangement(places, const ['x', '-b', 'a']), ['x', '-b', 'a']);
  });

  test('what is not there now keeps its place through a change', () {
    const was = ['v', 'c', '-w', 'x', 's'];
    final offline = arrange(was, _on('cs'));
    expect(storedArrangement(offline, was), was);
    expect(storedArrangement(offline.withShown('s', false), was), ['v', 'c', '-w', 'x', '-s']);
    expect(storedArrangement(offline.inOrder(const ['s', 'c']), was), ['v', 's', 'c', '-w', 'x']);
  });

  test('what is still to come over a row is waited for, what is put away or under it is not', () {
    const stored = ['c', 'v:1', 's', '-v:2', 'g', 'v:3'];
    expect(awaitsBefore('c', stored, {'c', 's', 'g'}, 'v:'), isFalse);
    expect(awaitsBefore('s', stored, {'c', 's', 'g'}, 'v:'), isTrue);
    expect(awaitsBefore('g', stored, {'c', 's', 'g', 'v:1'}, 'v:'), isFalse);
  });

  test('the same key twice counts once', () {
    expect(_text(arrange(const ['a', '-a', 'b'], _on('ab'))), 'ab');
  });

  test('a new order leaves what is put away where it is', () {
    final places = _on('abcd').withShown('b', false);
    expect(_text(places.inOrder(const ['d', 'a', 'c'])), 'd-bac');
  });

  test('beside another', () {
    expect(_text(_on('abcd').beside('a', 'c', after: true)), 'bcad');
    expect(_text(_on('abcd').beside('d', 'b', after: false)), 'adbc');
    expect(_text(_on('abcd').beside('a', 'x', after: true)), 'abcd');
  });

  test('a phone bar never has more than fit, what was not chosen goes first', () {
    expect(_text(fitPhoneBar(_on('abcdef'), const [])), 'abcdef');
    expect(_text(fitPhoneBar(_on('abcdefg'), const ['a', 'b', 'd', 'e', 'f', 'g'])), 'ab-cdefg');
    expect(_text(fitPhoneBar(_on('abcdefgh'), const [])), 'abcdef-g-h');
  });
}
