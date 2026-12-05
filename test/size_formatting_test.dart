// Sizes as the app writes them: nothing synced reads as a size, not a gap.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/size_formatting.dart';

void main() {
  test('sizes read as sizes, nothing included', () {
    expect((null as int?).byteFormat, isNull);
    expect(0.byteFormat, '0 B');
    expect(512.byteFormat, '512 B');
    expect(2048.byteFormat, '2.00 KB');
    expect((3 * 1024 * 1024 * 1024).byteFormat, '3.00 GB');
  });
}
