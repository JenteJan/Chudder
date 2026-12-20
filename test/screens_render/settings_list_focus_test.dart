// Settings opened on a page other than the first: the remote starts on that
// page's entry in the list beside it. It started on Chudder whatever page was
// open, and the list showed two entries marked, Chudder's focus and the open
// page's highlight.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/settings/settings_list_tile.dart';

import 'harness/screen_app.dart';

void main() {
  renderScreen('settings_list_focus', (r) async {
    await r.open('/settings/player');
    final focused = FocusManager.instance.primaryFocus?.context;
    expect(focused, isNotNull);
    final entry = focused!.findAncestorWidgetOfExactType<SettingsListTile>();
    expect(entry, isNotNull, reason: 'the remote starts in the list');
    expect(entry!.selected, isTrue, reason: 'on the open page\'s entry');
    expect(find.descendant(of: find.byWidget(entry), matching: find.text('Player')), findsOneWidget);
    final marked = r.tester.widgetList<SettingsListTile>(find.byType(SettingsListTile)).where((tile) => tile.selected);
    expect(marked, hasLength(1));
    await r.capture('settings_list_focus');
  }, sizes: const [ScreenSize.tv]);
}
