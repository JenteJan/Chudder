// Settings: the list (beside its first page on wide windows), the client
// settings' theme section with the button look picker, the player settings
// and a control panel page.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/settings/client_settings_page.dart';
import 'package:chudder/screens/settings/settings_category.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/screens/settings/widgets/subtitle_editor.dart';
import 'package:chudder/screens/video_player/components/video_subtitle_controls.dart';
import 'package:chudder/models/settings/subtitle_settings_model.dart';

import 'harness/screen_app.dart';

void main() {
  renderScreen('settings_root', (r) async {
    await r.open('/settings');
    await r.capture('settings_root');
  });

  renderScreen('settings_theme', (r) async {
    await r.open('/settings/client?category=theme');
    expect(await r.scrollTo(find.text('Button style')), isTrue, reason: 'the look picker is on the page');
    await r.capture('settings_theme');
  });

  renderScreen('settings_player', (r) async {
    await r.open('/settings/player');
    await r.capture('settings_player');
  });

  for (final (page, category) in const [
    ('client', null),
    ('client', 'home'),
    ('client', 'visual'),
    ('player', 'video'),
    ('player', 'audio'),
    ('player', 'advanced'),
  ]) {
    final name = 'settings_${page}_${category ?? 'list'}';
    renderScreen(name, (r) async {
      await r.open('/settings/$page${category == null ? '' : '?category=$category'}');
      await r.capture(name);
    });
  }

  renderScreen('settings_open_and_back', (r) async {
    await r.open('/settings/client');
    final downloads = find.descendant(of: find.byType(SettingsCategoryTile), matching: find.text('Theme'));
    expect(await r.scrollTo(downloads), isTrue);
    await r.tester.tap(downloads);
    await r.settle();
    expect(find.byType(SettingsCategoryTile), findsNothing);
    expect(await r.scrollTo(find.text('Button style')), isTrue);
    await r.tester.binding.handlePopRoute();
    await r.settle();
    expect(find.byType(SettingsCategoryTile), findsWidgets, reason: 'back is the list of subjects');
  });

  renderScreen('settings_unknown_subject', (r) async {
    await r.open('/settings/client?category=labels');
    expect(find.byType(SettingsCategoryTile), findsWidgets);
    final page = r.tester.widget<ClientSettingsPage>(find.byType(ClientSettingsPage).first);
    expect(page.category, isNull, reason: 'the address follows what is shown');
  });

  test('a subject with only a heading here is left out', () {
    const empty = SettingsCategory(id: 'a', icon: Icons.abc, title: 'A', items: [SettingsListGroupTitle(label: null)]);
    expect(SettingsCategory.offered(const [empty]), isEmpty);
  });

  renderScreen('subtitle_configurator', (r) async {
    await r.open('/settings/player');
    showDialog<void>(
      context: r.tester.element(find.byType(SettingsCategoryTile).first),
      useSafeArea: false,
      builder: (context) => const SubtitleEditor(),
    );
    await r.settle();
    await r.capture('subtitle_configurator');
    final buttons = r.tester.getRect(find.byType(VideoSubtitleControls));
    expect(buttons.width, greaterThan(300));
    final screen = Offset.zero & r.tester.view.physicalSize / r.tester.view.devicePixelRatio;
    expect(screen.contains(r.tester.getRect(find.byType(SubtitleText).last).topLeft), isTrue);
  });

  renderScreen('control_panel_dashboard', (r) async {
    await r.open('/settings/control-panel/dashboard');
    await r.capture('control_panel_dashboard');
  });

  renderScreen('control_panel_users', (r) async {
    await r.open('/settings/control-panel/user-management');
    await r.capture('control_panel_users');
  });
}
