import 'package:chudder/models/settings/keyboard_layout_style.dart';

/// Which set of keys the on-screen keyboard shows.
enum KeyboardLayer { letters, symbols }

/// What a key does.
enum KeyKind { character, done, shift, layer, space, cursorLeft, cursorRight, backspace }

/// One key: what it does, the character it types, and how many columns of
/// the keyboard's grid it takes.
class KeySpec {
  const KeySpec(this.kind, {this.character, this.span = 1});

  const KeySpec.char(String this.character) : kind = KeyKind.character, span = 1;

  final KeyKind kind;
  final String? character;
  final int span;

  @override
  String toString() => character ?? kind.name;
}

/// The keyboard's keys on one grid: every key is a whole number of its
/// [columns], so the rows line up under each other.
///
/// A row narrower than the grid is centred on it, on whole columns. With
/// [stagger] it is centred exactly, half a column over where it is short by
/// an odd number: the step between a typewriter's rows.
class KeyGrid {
  const KeyGrid(this.columns, this.rows, {this.stagger = false});

  final int columns;
  final List<List<KeySpec>> rows;
  final bool stagger;

  int spanOf(int row) => rows[row].fold(0, (sum, key) => sum + key.span);

  /// Where [row] starts, in columns from the grid's left edge.
  double offsetOf(int row) => stagger ? (columns - spanOf(row)) / 2 : ((columns - spanOf(row)) ~/ 2).toDouble();

  /// The first column [row]'s key [index] covers, from the grid's left edge.
  double startOf(int row, int index) => offsetOf(row) + rows[row].take(index).fold(0, (sum, key) => sum + key.span);

  /// The key in [row] under [column] (a column's middle is column + 0.5), or
  /// the nearest one to it.
  int keyAt(int row, double column) {
    var best = 0;
    var bestDistance = double.infinity;
    for (var i = 0; i < rows[row].length; i++) {
      final start = startOf(row, i);
      final end = start + rows[row][i].span;
      if (column >= start && column < end) return i;
      final distance = column < start ? start - column : column - end;
      if (distance < bestDistance) {
        best = i;
        bestDistance = distance;
      }
    }
    return best;
  }
}

/// The letters of each language the app speaks, in alphabetical order. Its
/// extra letters go where its alphabet puts them: Spanish ñ after n, the
/// German and French ones at the end, as their dictionaries file them.
const Map<String, String> _alphabets = {
  'en': 'abcdefghijklmnopqrstuvwxyz',
  'es': 'abcdefghijklmnñopqrstuvwxyz',
  'de': 'abcdefghijklmnopqrstuvwxyzäöüß',
  'fr': 'abcdefghijklmnopqrstuvwxyzéèàçâêîôû',
  'ja': 'あいうえおかきさしすせそたちなにぬねのはひふへほまみむもやゆよ',
  'zh': '啊波从的饿发个喝衣机卡拉马呢哦啪期然色他乌为西行呀月子',
};

/// Each language's own typewriter rows. Spanish keeps ñ beside l, German is
/// QWERTZ with its umlauts at the row ends, French is AZERTY with its accents
/// at the end of each row. Japanese and Chinese have none here: their
/// characters keep their own order.
const Map<String, List<String>> _typewriters = {
  'en': ['qwertyuiop', 'asdfghjkl', 'zxcvbnm'],
  'es': ['qwertyuiop', 'asdfghjklñ', 'zxcvbnm'],
  'de': ['qwertzuiopü', 'asdfghjklöä', 'yxcvbnmß'],
  'fr': ['azertyuiopéè', 'qsdfghjklmàç', 'wxcvbnâêîôû'],
};

const List<String> _symbols = ['1234567890', "-'&.,:!?()", '/@#+"*_=%'];

/// The narrowest the letters' grid gets: nine, a to z in three even rows.
const int _minColumns = 9;

List<KeySpec> _chars(String letters) => [for (final rune in letters.runes) KeySpec.char(String.fromCharCode(rune))];

/// The keyboard for [languageCode] in [style], on [layer].
///
/// Three rows of characters, the third ending in the main action (Search),
/// then one row of actions: shift, the symbols, space, the caret's left and
/// right, and delete - space taking what the grid leaves.
///
/// Alphabetical lays its letters out in reading order, nine to a row; a
/// language with more letters widens the grid until they fit in three rows
/// with the main action. QWERTY is ten wide (wider for a language whose rows
/// are longer), its main action two columns. The symbols are ten wide.
KeyGrid keyGridFor({required String languageCode, required KeyboardLayoutStyle style, required KeyboardLayer layer}) {
  late final int columns;
  late final List<List<KeySpec>> letters;
  var stagger = false;
  final typewriter = _typewriters[languageCode];
  if (layer == KeyboardLayer.symbols) {
    columns = 10;
    letters = [
      _chars(_symbols[0]),
      _chars(_symbols[1]),
      [..._chars(_symbols[2]), const KeySpec(KeyKind.done)],
    ];
  } else if (style == KeyboardLayoutStyle.qwerty && typewriter != null) {
    final rows = typewriter.map(_chars).toList();
    columns = [rows[0].length, rows[1].length, rows[2].length + 1, 10].reduce((a, b) => a > b ? a : b);
    final doneSpan = (columns - rows[2].length).clamp(1, 2);
    stagger = true;
    letters = [
      rows[0],
      rows[1],
      [...rows[2], KeySpec(KeyKind.done, span: doneSpan)],
    ];
  } else {
    final alphabet = _chars(_alphabets[languageCode] ?? _alphabets['en']!);
    // Three rows, the main action after the last letter.
    final needed = ((alphabet.length + 1) / 3).ceil();
    columns = needed < _minColumns ? _minColumns : needed;
    letters = [
      alphabet.take(columns).toList(),
      alphabet.skip(columns).take(columns).toList(),
      [...alphabet.skip(columns * 2), const KeySpec(KeyKind.done)],
    ];
  }
  final actions = [
    const KeySpec(KeyKind.shift),
    const KeySpec(KeyKind.layer),
    KeySpec(KeyKind.space, span: columns - 6),
    const KeySpec(KeyKind.cursorLeft),
    const KeySpec(KeyKind.cursorRight),
    const KeySpec(KeyKind.backspace, span: 2),
  ];
  return KeyGrid(columns, [...letters, actions], stagger: stagger);
}
