// Settings: the list (beside its first page on wide windows), the client
// settings' theme section with the button look picker, the player settings
// and a control panel page.

import 'package:flutter_test/flutter_test.dart';

import 'harness/screen_app.dart';

void main() {
  renderScreen('settings_root', (r) async {
    await r.open('/settings');
    await r.capture('settings_root');
  });

  renderScreen('settings_theme', (r) async {
    await r.open('/settings/client');
    expect(await r.scrollTo(find.text('Button style')), isTrue, reason: 'the look picker is on the page');
    await r.capture('settings_theme');
  });

  renderScreen('settings_player', (r) async {
    await r.open('/settings/player');
    await r.capture('settings_player');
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
