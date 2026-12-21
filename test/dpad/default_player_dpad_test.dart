// "Default video player" in the player settings: where the device lets Chudder
// open video files, by remote. The row opens a dialog that starts on its
// main button; every button is reached with the arrows and does what it
// says. Nothing on a television or where the system offers no way.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/widgets/default_player_setting.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/services/default_player.dart';

import 'dpad_walk.dart';

final _english = lookupAppLocalizations(const Locale('en'));

class _Host extends DefaultPlayer {
  _Host(this.current);

  DefaultPlayerStatus current;
  final calls = <String>[];
  bool succeeds = true;

  @override
  Future<DefaultPlayerStatus> status() async => current;

  @override
  Future<bool> list() async {
    calls.add('list');
    current = const DefaultPlayerStatus(canUnlist: true);
    return succeeds;
  }

  @override
  Future<bool> unlist() async {
    calls.add('unlist');
    current = const DefaultPlayerStatus(listed: false, canList: true);
    return succeeds;
  }

  @override
  Future<bool> openSystemSettings() async {
    calls.add('settings');
    return succeeds;
  }

  @override
  Future<bool> makeDefault() async {
    calls.add('default');
    if (succeeds) current = const DefaultPlayerStatus(isDefault: true);
    return succeeds;
  }
}

/// The row in a list with another one above it, reached by remote and pressed.
Future<void> _openFromRow(WidgetTester tester, _Host host) async {
  await pumpDpad(
    tester,
    overrides: [defaultPlayerProvider.overrideWithValue(host)],
    child: ListView(
      children: [
        SettingsListTile(label: const Text('Above'), onTap: () {}),
        const DefaultPlayerSetting(),
      ],
    ),
  );
  await expectPress(
    tester,
    from: find.widgetWithText(SettingsListTile, 'Above'),
    key: LogicalKeyboardKey.arrowDown,
    to: find.byType(DefaultPlayerSetting),
  );
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
  expect(find.byType(DefaultPlayerDialog), findsOneWidget);
}

/// Every button of the open dialog within reach, the start inside it.
Future<void> _walkDialog(WidgetTester tester) async {
  final walk = await walkDpad(tester);
  walk.expectStartsInside(find.byType(DefaultPlayerDialog));
  walk.expectAllReachable(within: find.byType(DefaultPlayerDialog));
}

Future<void> _press(WidgetTester tester, String label) async {
  focusNodeIn(find.widgetWithText(LookDialogAction, label).last).requestFocus();
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() => leanBackMode = false);

  testWidgets('Windows, listed: opens Default apps', (tester) async {
    final host = _Host(const DefaultPlayerStatus());
    await _openFromRow(tester, host);
    expect(find.text(_english.defaultPlayerWindowsSteps), findsOneWidget);
    await _walkDialog(tester);
    await _press(tester, _english.defaultPlayerOpenSettings);
    expect(host.calls, ['settings']);
    await _press(tester, _english.close);
    expect(find.byType(DefaultPlayerDialog), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows, a copy from the zip: adds itself, then can take it away', (tester) async {
    final host = _Host(const DefaultPlayerStatus(listed: false, canList: true));
    await _openFromRow(tester, host);
    expect(find.text(_english.defaultPlayerWindowsNotListed), findsOneWidget);
    await _walkDialog(tester);
    await _press(tester, _english.defaultPlayerWindowsList);
    expect(host.calls, ['list', 'settings']);
    expect(find.text(_english.defaultPlayerWindowsSteps), findsOneWidget);
    await _walkDialog(tester);
    await _press(tester, _english.defaultPlayerWindowsUnlist);
    expect(host.calls, ['list', 'settings', 'unlist']);
    expect(find.text(_english.defaultPlayerWindowsNotListed), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('macOS: makes Chudder the default, and says so', (tester) async {
    final host = _Host(const DefaultPlayerStatus(isDefault: false));
    await _openFromRow(tester, host);
    expect(find.text(_english.defaultPlayerMacSteps), findsOneWidget);
    await _walkDialog(tester);
    await _press(tester, _english.defaultPlayerMake);
    expect(host.calls, ['default']);
    expect(find.text(_english.defaultPlayerMacIsDefault), findsOneWidget);
    expect(find.text(_english.defaultPlayerMake), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('macOS: when the system refuses, the steps stay and it says so', (tester) async {
    final host = _Host(const DefaultPlayerStatus(isDefault: false))..succeeds = false;
    await _openFromRow(tester, host);
    await _press(tester, _english.defaultPlayerMake);
    expect(find.text(_english.defaultPlayerFailed), findsOneWidget);
    expect(find.text(_english.defaultPlayerMacSteps), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('Android phone: the steps and the default apps page', (tester) async {
    final host = _Host(const DefaultPlayerStatus());
    await _openFromRow(tester, host);
    expect(find.text(_english.defaultPlayerAndroidSteps), findsOneWidget);
    await _walkDialog(tester);
    await _press(tester, _english.defaultPlayerOpenSettings);
    expect(host.calls, ['settings']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('nothing on a television, on Linux or on iOS', (tester) async {
    for (final (platform, television) in [
      (TargetPlatform.android, true),
      (TargetPlatform.linux, false),
      (TargetPlatform.iOS, false),
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      leanBackMode = television;
      expect(DefaultPlayer.way, isNull, reason: '$platform');
      await pumpDpad(tester, child: const DefaultPlayerSetting());
      expect(find.text(_english.defaultPlayerTitle), findsNothing, reason: '$platform');
    }
    debugDefaultTargetPlatformOverride = null;
  });
}
