// The settings-profile dialogs, by remote.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/providers/settings_sync_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_sync.dart';
import 'package:chudder/util/settings_sync/sync_engine.dart';
import 'package:chudder/util/settings_sync/sync_model.dart';
import 'package:chudder/util/settings_transfer.dart';
import 'package:chudder/widgets/shared/look_menu_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

final _at = DateTime.now().subtract(const Duration(hours: 3));

SyncProfile _profile(String id, String name, DeviceKind kind, {int fontSize = 60, int skip = 30}) => SyncProfile(
      id: id,
      name: name,
      kind: kind,
      updatedAt: _at,
      updatedBy: 'Living room TV',
      sections: {
        SettingsSection.subtitles: SyncedSection(value: {'outlineSize': fontSize}, at: _at, by: 'Living room TV'),
        SettingsSection.player: SyncedSection(value: {'skipForward': skip}, at: _at, by: 'Living room TV'),
      },
    );

final _record = SyncRecord(
  profiles: [_profile('tv', 'TV', DeviceKind.tv), _profile('phone', 'Phone', DeviceKind.phone)],
  history: {
    'tv': [
      // Before the phone changed both parts.
      ProfileVersion(
        profile: _profile('tv', 'TV', DeviceKind.tv, fontSize: 50, skip: 10),
        replacedAt: _at,
        replacedBy: 'Phone',
      ),
    ],
  },
  devices: {
    'this': SyncDevice(id: 'this', name: 'Laptop', kind: DeviceKind.desktop, profileId: 'tv', lastSeen: _at),
    'tv1': SyncDevice(id: 'tv1', name: 'Living room TV', kind: DeviceKind.tv, profileId: 'tv', lastSeen: _at),
  },
);

/// The sync state with a record already read and this device on TV.
class _OnTv extends SettingsSyncNotifier {
  _OnTv(super.ref, super.userId) {
    state = SettingsSyncState(
      setup: const SyncSetup(
        enabled: true,
        profileId: 'tv',
        deviceName: 'Laptop',
        deviceId: 'this',
        answeredSetup: true,
      ),
      record: _record,
    );
  }
}

Future<List<Override>> _overrides() async {
  SharedPreferences.setMockInitialValues({});
  return [
    ...playerFakes,
    sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
    settingsSyncProvider.overrideWith((ref) => _OnTv(ref, 'user')),
  ];
}

void main() {
  testWidgets('the settings page groups: shared memories, then the profile', (tester) async {
    await pumpDpad(
      tester,
      overrides: await _overrides(),
      child: Material(
        child: Consumer(builder: (context, ref, _) => ListView(children: buildClientSettingsSync(context, ref))),
      ),
    );
    expect(find.text('Shared across all your devices'), findsOneWidget);
    expect(find.text('Syncing with the profile TV'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(ListView));
  });

  testWidgets('profiles: join, the menu beside each, start one, leave', (tester) async {
    await openDpad(
      tester,
      (context) => showTvDialog(context: context, builder: (_) => const SyncProfilesDialog()),
      overrides: await _overrides(),
    );
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(SyncProfilesDialog));
    walk.expectAllReachable(within: find.byType(SyncProfilesDialog));
    expect(find.textContaining("this device's profile"), findsOneWidget);
    expect(find.text('Leave this profile'), findsOneWidget);
  });

  testWidgets('what this device takes: every part and the memories', (tester) async {
    await openDpad(
      tester,
      (context) => showTvDialog(context: context, builder: (_) => const SyncSectionsDialog()),
      overrides: await _overrides(),
    );
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(SyncSectionsDialog));
    walk.expectAllReachable(within: find.byType(SyncSectionsDialog));
  });

  testWidgets('recent changes: who changed what, and each part to undo', (tester) async {
    await openDpad(
      tester,
      (context) => showTvDialog(context: context, builder: (_) => const SyncChangesDialog()),
      overrides: await _overrides(),
    );
    expect(find.textContaining('Phone changed'), findsOneWidget);
    var walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(SyncChangesDialog));
    walk.expectAllReachable(within: find.byType(SyncChangesDialog));

    await tester.tap(find.textContaining('Phone changed'));
    await tester.pumpAndSettle();
    expect(find.text('Undo all of it'), findsOneWidget);
    expect(find.textContaining('Undo the change to'), findsNWidgets(2));
    walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(LookAlertDialog).last);
  });

  testWidgets('devices: this one to rename, the others to forget', (tester) async {
    await openDpad(
      tester,
      (context) => showTvDialog(context: context, builder: (_) => const SyncDevicesDialog()),
      overrides: await _overrides(),
    );
    expect(find.text('Laptop'), findsOneWidget);
    expect(find.text('Living room TV'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(SyncDevicesDialog));
    walk.expectAllReachable(within: find.byType(SyncDevicesDialog));
  });

  testWidgets('a new device: its own kind\'s profile suggested, or a new one', (tester) async {
    await openDpad(
      tester,
      (context) => showTvDialog(context: context, builder: (_) => SyncSetupDialog(record: _record)),
      overrides: await _overrides(),
    );
    // A test runs as a phone: the phone profile is suggested and takes all.
    expect(find.textContaining('suggested for this device'), findsOneWidget);
    expect(find.text('New profile: Phone'), findsOneWidget);
    expect(find.textContaining('This device keeps its own'), findsNothing);
    // The TV's, from another kind of device: this one keeps its own look.
    await tester.tap(find.text('TV'));
    await tester.pumpAndSettle();
    expect(find.textContaining('This device keeps its own'), findsOneWidget);
    await tester.tap(find.text('Choose what to take'));
    await tester.pumpAndSettle();
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(SyncSetupDialog));
    walk.expectAllReachable(within: find.byType(SyncSetupDialog));
  });

  testWidgets('a new device: "Choose what to take" pressed on a remote leaves the selection on its first switch',
      (tester) async {
    await openDpad(
      tester,
      (context) => showTvDialog(context: context, builder: (_) => SyncSetupDialog(record: _record)),
      overrides: await _overrides(),
    );
    Focus.of(tester.element(find.text('Choose what to take'))).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Choose what to take'), findsNothing);
    final focused = FocusManager.instance.primaryFocus?.context;
    expect(focused, isNotNull);
    expect(focused!.findAncestorWidgetOfExactType<SyncSetupDialog>(), isNotNull);
    expect(FocusManager.instance.primaryFocus is FocusScopeNode, isFalse);
    // And the arrows go on from there.
    final before = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, isNot(before));
  });

  testWidgets("profiles: the menu beside a row is the look's sheet by remote, its entries reachable", (tester) async {
    await openDpad(
      tester,
      (context) => showTvDialog(context: context, builder: (_) => const SyncProfilesDialog()),
      overrides: await _overrides(),
    );
    final menus = find.descendant(of: find.byType(SyncProfilesDialog), matching: find.byType(LookMenuButton));
    expect(menus, findsWidgets, reason: 'a look button beside each profile, not a Material popup button');
    expect(find.byType(PopupMenuButton), findsNothing);
    focusNodeIn(menus.first).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final sheet = find.byType(LookSheet);
    expect(sheet, findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text('Rename')), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text('Delete')), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectStartsInside(sheet);
    walk.expectAllReachable(within: sheet);
    // Back closes the sheet and leaves the dialog where it was.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(LookSheet), findsNothing);
    expect(find.byType(SyncProfilesDialog), findsOneWidget);
  });
}
