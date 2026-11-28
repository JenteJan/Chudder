// The dialogs of the app's screens by remote: what opens is in reach, every
// button of it a press away. Run with LOOK_CAPTURE_DIR to see them, and with
// --dart-define=CHUDDER_TEST_LOOK=glass|spotlight for the other looks.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/providers/control_panel/control_active_tasks_provider.dart';
import 'package:chudder/screens/control_panel/control_active_tasks_page.dart';
import 'package:chudder/screens/control_panel/widgets/auth_link_dialog.dart';
import 'package:chudder/screens/login/widgets/advanced_login_options_dialog.dart';
import 'package:chudder/screens/login/widgets/connect_link_dialog.dart';
import 'package:chudder/screens/seerr/widgets/seerr_filter_dialogs.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/passcode_input.dart';
import 'package:chudder/widgets/keyboard/alpha_numeric_keyboard.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import '../helpers/look_capture.dart';
import 'dpad_fakes.dart';
import 'dpad_walk.dart';

class _Tasks extends ControlActiveTasks {
  @override
  List<TaskInfo> build() => [
    const TaskInfo(
      id: 'scan',
      name: 'Scan media library',
      category: 'Library',
      description: 'Scans your media library for new files and refreshes metadata.',
      state: TaskState.idle,
      triggers: [TaskTriggerInfo(type: TaskTriggerInfoType.intervaltrigger, intervalTicks: 432000000000)],
    ),
    const TaskInfo(id: 'clean', name: 'Clean cache directory', category: 'Maintenance', state: TaskState.idle),
  ];
}

void main() {
  testWidgets('a login link: the fields, the copy, both shares and close by remote', (tester) async {
    await loadLookCaptureFonts(tester);
    await openDpad(
      tester,
      (context) => openAuthLinkDialog(
        context,
        serverUrl: 'https://media.example.com',
        user: AccountModel(
          name: 'admin',
          id: 'user',
          avatar: '',
          lastUsed: DateTime(2026),
          credentials: CredentialsModel.internal(),
        ),
      ),
    );
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(AuthLinkDialog));
    walk.expectAllReachable(within: find.byType(AuthLinkDialog));
  });

  testWidgets('connecting with a link: the field and both buttons by remote', (tester) async {
    await loadLookCaptureFonts(tester);
    await openDpad(tester, (context) => showConnectLinkDialog(context, (_) {}));
    expect(find.byType(LookDialogAction), findsNWidgets(2));
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(Dialog));
  });

  testWidgets('the advanced login options: the address and both buttons by remote', (tester) async {
    await loadLookCaptureFonts(tester);
    await openDpad(
      tester,
      (context) => showAdvancedLoginOptionsDialog(context, initialSeerrUrl: 'requests.example.com'),
    );
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(Dialog));
    walk.expectAllReachable(within: find.byType(Dialog));
  });

  testWidgets('a range filter: clear is not a second cancel, and every button is in reach', (tester) async {
    await loadLookCaptureFonts(tester);
    await openDpad(tester, (context) => openYearDialog(context, (_, _) {}, (1990, 2005)));
    final clear = find.ancestor(of: find.text('Clear'), matching: find.byType(LookDialogAction));
    expect(
      tester.widget<LookDialogAction>(clear).kind,
      LookDialogActionKind.secondary,
      reason: 'clearing a filter is the secondary button, not a second cancel',
    );
    expect(find.text('Clear'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(Dialog));
  });

  testWidgets('a planned task: its triggers, a new one, start and close by remote', (tester) async {
    await loadLookCaptureFonts(tester);
    await pumpDpad(
      tester,
      overrides: [...playerFakes, controlActiveTasksProvider.overrideWith(_Tasks.new)],
      child: const ControlActiveTasksPage(),
    );
    final page = await walkDpad(tester);
    page.expectAllReachable(within: find.byType(ControlActiveTasksPage));

    await tester.tap(find.text('Scan media library'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(LookDialogAction, 'Start'), findsOneWidget);
    final dialog = await walkDpad(tester);
    dialog.expectStartsInside(find.byType(Dialog));
    dialog.expectAllReachable(within: find.byType(Dialog));
  });

  testWidgets('the on-screen keyboard: every key by remote, the keys are the look buttons', (tester) async {
    await loadLookCaptureFonts(tester);
    final typed = <String>[];
    await pumpDpad(
      tester,
      overrides: playerFakes,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: SizedBox(
          width: 900,
          height: 420,
          child: AlphaNumericKeyboard(
            keyboardType: TextInputType.url,
            onCharacter: typed.add,
            onBackspace: () {},
            onCursor: (_) {},
            onClear: () {},
            onDone: () {},
          ),
        ),
      ),
    );
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(AlphaNumericKeyboard));
    await tester.tap(find.widgetWithText(LookButton, 'q'));
    await tester.tap(find.widgetWithText(LookButton, '.com'));
    expect(typed, ['q', '.com']);
  });

  testWidgets('the PIN pad: the code cells as wide as the keys, every key by remote', (tester) async {
    await loadLookCaptureFonts(tester);
    await openDpad(tester, (context) => showPassCodeDialog(context, (_) {}));
    final keys = find.byWidgetPredicate((w) => w is LookButton);
    final left = tester.getRect(keys.first).left;
    final right = keys
        .evaluate()
        .map((e) => tester.getRect(find.byWidget(e.widget)).right)
        .reduce((a, b) => a > b ? a : b);
    final cells = find.byType(AnimatedContainer);
    expect(tester.getRect(cells.first).left, moreOrLessEquals(left, epsilon: 1));
    expect(tester.getRect(cells.last).right, moreOrLessEquals(right, epsilon: 1));
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(Dialog));
  });
}
