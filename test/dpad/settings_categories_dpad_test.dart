// The subjects of a settings page by remote: into one, everything in it
// within reach, and back on the entry it was opened from. And a phone's bar
// arranged with the arrows alone.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/screens/arrange/bar_editor.dart';
import 'package:chudder/screens/dashboard/dashboard_screen.dart';
import 'package:chudder/screens/settings/client_settings_page.dart';
import 'package:chudder/screens/settings/player_settings_page.dart';
import 'package:chudder/screens/settings/settings_category.dart';

import '../screens_render/harness/screen_app.dart';
import 'dpad_walk.dart';

String? _tile() =>
    FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<SettingsCategoryTile>()?.category.id;

bool _within(Type page) {
  var found = false;
  FocusManager.instance.primaryFocus?.context?.visitAncestorElements((element) {
    found = element.widget.runtimeType == page;
    return !found;
  });
  return found;
}

void main() {
  for (final (path, page, id) in const [
    ('/settings/client', ClientSettingsPage, 'theme'),
    ('/settings/player', PlayerSettingsPage, 'audio'),
  ]) {
    renderScreen('settings by remote: $path', sizes: const [ScreenSize.tv, ScreenSize.tvSmall], (r) async {
      await r.open(path);
      for (var i = 0; i < 3 && _tile() == null; i++) {
        await press(r, LogicalKeyboardKey.arrowRight);
      }
      expect(_tile(), isNotNull, reason: 'the list of subjects is within reach');
      // It lands beside where the selection was: from the top, then.
      await press(r, LogicalKeyboardKey.arrowUp, 12);
      for (var i = 0; i < 12 && _tile() != id; i++) {
        await press(r, LogicalKeyboardKey.arrowDown);
      }
      expect(_tile(), id);
      await press(r, LogicalKeyboardKey.select);
      await r.settle();
      expect(find.byType(SettingsCategoryTile), findsNothing);
      expect(_within(page), isTrue, reason: 'the selection goes along');
      (await walkDpad(r.tester)).expectAllReachable(within: find.byType(page));
      await r.tester.binding.handlePopRoute();
      await r.settle();
      expect(_tile(), id, reason: 'back where it came from');
    });
  }

  renderScreen('bar editor by arrows', sizes: const [ScreenSize.phone], (r) async {
    await r.open('/dashboard');
    showBarEditor(r.tester.element(find.byType(DashboardScreen)));
    await r.settle();
    (await walkDpad(r.tester)).expectAllReachable(within: find.byType(BarEditor));
    expect(r.container.read(barArrangementProvider(BarKind.phone)).where((place) => place.shown), hasLength(5));
  });
}
