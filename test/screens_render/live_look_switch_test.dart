// Everything follows a look changed while the app is open: each screen is
// opened in one look, switched live to the next, and captured; the same
// screen opened fresh in the new look is captured beside it. With captures on,
// an image diff shows what stayed behind.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/theme/button_look.dart';

import 'harness/screen_app.dart';

void main() {
  const screens = {
    'home': '/dashboard',
    'details_movie': '/details?id=movie-0',
    'libraries': '/libraries',
    'settings': '/settings',
  };
  const switches = [
    (ButtonLook.classic, ButtonLook.glass),
    (ButtonLook.glass, ButtonLook.spotlight),
    (ButtonLook.spotlight, ButtonLook.classic),
  ];
  for (final size in renderSizes.where((s) => s == ScreenSize.phone || s == ScreenSize.desktop)) {
    for (final MapEntry(key: screen, value: path) in screens.entries) {
      for (final (from, to) in switches) {
        testWidgets('$screen ${from.name} -> ${to.name} ${size.name}', (tester) async {
          final live = ScreenRender(tester, look: from, size: size);
          try {
            await live.open(path);
            live.container.read(clientSettingsProvider.notifier).setButtonLook(to);
            await live.settle();
            await live.capture('switch_${screen}_${to.name}_live');
          } finally {
            await live.close();
          }
          expect(live.problems, isEmpty);

          final fresh = ScreenRender(tester, look: to, size: size);
          try {
            await fresh.open(path);
            await fresh.capture('switch_${screen}_${to.name}_fresh');
          } finally {
            await fresh.close();
          }
          expect(fresh.problems, isEmpty);
        });
      }
    }
  }
}
