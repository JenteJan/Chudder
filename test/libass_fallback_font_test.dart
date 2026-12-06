import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/base_player.dart';

/// The family names in a TrueType file's name table (name id 1).
Set<String> fontFamilies(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final tables = data.getUint16(4);
  for (var i = 0; i < tables; i++) {
    final record = 12 + i * 16;
    if (ascii.decode(bytes.sublist(record, record + 4)) != 'name') continue;
    final table = data.getUint32(record + 8);
    final count = data.getUint16(table + 2);
    final strings = table + data.getUint16(table + 4);
    final families = <String>{};
    for (var n = 0; n < count; n++) {
      final entry = table + 6 + n * 12;
      if (data.getUint16(entry + 6) != 1) continue;
      final platform = data.getUint16(entry);
      final length = data.getUint16(entry + 8);
      final start = strings + data.getUint16(entry + 10);
      final raw = bytes.sublist(start, start + length);
      families.add(
        platform == 1
            ? latin1.decode(raw)
            : String.fromCharCodes([for (var c = 0; c + 1 < raw.length; c += 2) raw[c] << 8 | raw[c + 1]]),
      );
    }
    return families;
  }
  return {};
}

/// libass on Android is told to use a family by name, from the bundled file's
/// folder; a name that is not the file's own finds nothing.
void main() {
  test('the libass fallback font name is the bundled file\'s family', () {
    final file = File(libassFallbackFont);
    expect(file.existsSync(), isTrue);
    expect(fontFamilies(file.readAsBytesSync()), contains(libassFallbackFontName));
  });
}
