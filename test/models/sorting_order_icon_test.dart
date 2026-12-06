// The sort direction shows as a pair of plain arrows. Iconsax's names don't
// pair up - arrow_up_3 is a rounded triangle and arrow_down a chevron - and the
// library's sort popover showed a triangle next to "Ascending".

import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/library_search/library_search_options.dart';

void main() {
  test('ascending and descending are plain up and down arrows', () {
    expect(SortingOrder.ascending.icon, IconsaxPlusLinear.arrow_up);
    expect(SortingOrder.descending.icon, IconsaxPlusLinear.arrow_down_1);
  });
}
