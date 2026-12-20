// The remote's keyboard: four rows on one grid of whole columns, in each
// layout and language, as the approved design has them.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/keyboard_layout_style.dart';
import 'package:chudder/widgets/keyboard/keyboard_layouts.dart';

String _row(KeyGrid grid, int row) => grid.rows[row].map((key) => key.character ?? '[${key.kind.name}]').join();

List<int> _spans(KeyGrid grid, int row) => [for (final key in grid.rows[row]) key.span];

void main() {
  test('alphabetical: a-i / j-r / s-z and search, on 9 columns', () {
    final grid = keyGridFor(languageCode: 'en', style: KeyboardLayoutStyle.alphabetical, layer: KeyboardLayer.letters);
    expect(grid.columns, 9);
    expect(grid.rows, hasLength(4));
    expect(_row(grid, 0), 'abcdefghi');
    expect(_row(grid, 1), 'jklmnopqr');
    expect(_row(grid, 2), 'stuvwxyz[done]');
    expect(grid.rows[2].last.span, 1, reason: 'search is one column');
    expect(
      [for (final key in grid.rows[3]) key.kind],
      [KeyKind.shift, KeyKind.layer, KeyKind.space, KeyKind.cursorLeft, KeyKind.cursorRight, KeyKind.backspace],
    );
    expect(_spans(grid, 3), [1, 1, 3, 1, 1, 2]);
    for (var row = 0; row < 4; row++) {
      expect(grid.spanOf(row), 9, reason: 'row $row fills the grid');
      expect(grid.offsetOf(row), 0);
    }
  });

  test('QWERTY: q-p / a-l / z-m and a two-column search, on 10 columns, space 4', () {
    final grid = keyGridFor(languageCode: 'en', style: KeyboardLayoutStyle.qwerty, layer: KeyboardLayer.letters);
    expect(grid.columns, 10);
    expect(_row(grid, 0), 'qwertyuiop');
    expect(_row(grid, 1), 'asdfghjkl');
    expect(_row(grid, 2), 'zxcvbnm[done]');
    expect(grid.rows[2].last.span, 2);
    expect(_spans(grid, 3), [1, 1, 4, 1, 1, 2]);
    // The middle rows sit centred, half a column in, as on a typewriter.
    expect(grid.offsetOf(1), 0.5);
    expect(grid.offsetOf(2), 0.5);
    expect(grid.spanOf(3), 10);
  });

  test('the 123 layer: digits and symbols on 10 columns, with search', () {
    for (final style in KeyboardLayoutStyle.values) {
      final grid = keyGridFor(languageCode: 'en', style: style, layer: KeyboardLayer.symbols);
      expect(grid.columns, 10);
      expect(_row(grid, 0), '1234567890');
      expect(_row(grid, 1), "-'&.,:!?()");
      expect(_row(grid, 2), '/@#+"*_=%[done]');
      expect(grid.spanOf(3), 10);
    }
  });

  test('every language folds into the grid: whole columns, every letter once', () {
    for (final language in const ['en', 'es', 'de', 'fr', 'nl', 'ja', 'zh']) {
      for (final style in KeyboardLayoutStyle.values) {
        final grid = keyGridFor(languageCode: language, style: style, layer: KeyboardLayer.letters);
        expect(grid.rows, hasLength(4), reason: '$language $style');
        for (var row = 0; row < 4; row++) {
          expect(grid.spanOf(row), lessThanOrEqualTo(grid.columns), reason: '$language $style row $row');
        }
        expect(grid.spanOf(3), grid.columns, reason: 'the action row is the grid\'s width');
        final letters = [for (final row in grid.rows) for (final key in row) ?key.character];
        expect(letters.toSet(), hasLength(letters.length), reason: '$language $style has no letter twice');
        expect(grid.rows.expand((row) => row).where((key) => key.kind == KeyKind.done), hasLength(1));
      }
    }
    final spanish = keyGridFor(languageCode: 'es', style: KeyboardLayoutStyle.alphabetical, layer: KeyboardLayer.letters);
    expect(_row(spanish, 0) + _row(spanish, 1), contains('nñ'), reason: 'ñ after n');
  });

  test('a key below or above is the one under the same column', () {
    final grid = keyGridFor(languageCode: 'en', style: KeyboardLayoutStyle.qwerty, layer: KeyboardLayer.letters);
    // "s" is under between w and e; down from "w" (column 1.5) lands on s.
    final w = grid.startOf(0, 1) + 0.5;
    expect(grid.rows[1][grid.keyAt(1, w)].character, anyOf('a', 's'));
    // Down from search (row 2, spanning two columns) lands on the action
    // row under it.
    final search = grid.rows[2].length - 1;
    final column = grid.startOf(2, search) + 1;
    expect(grid.rows[3][grid.keyAt(3, column)].kind, KeyKind.backspace);
  });
}
