// The error log by remote: the new export of the diagnostic log is a press
// away beside the cast log's share, and pressing it says what happened.

import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/crash_log_provider.dart';
import 'package:chudder/screens/crash_screen/crash_screen.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

import 'dpad_walk.dart';

/// No files and no hold on FlutterError.onError, which the test owns.
class _QuietCrashLog extends CrashLogNotifier {
  int exports = 0;

  @override
  void init() {}

  @override
  Future<File?> exportDiagnostics({String? header}) async {
    exports++;
    return null;
  }
}

void main() {
  testWidgets('the error log: export diagnostics is in reach and answers a press', (tester) async {
    final crashLog = _QuietCrashLog();
    await openDpad(
      tester,
      (context) => showTvDialog<void>(context: context, builder: (_) => const CrashScreen()),
      overrides: [crashLogProvider.overrideWith((ref) => crashLog)],
    );
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(CrashScreen));

    final export = find.byWidgetPredicate((w) => w is LookIconButton && w.tooltip == 'Export diagnostics');
    expect(export, findsOneWidget);
    await expectPress(tester, from: export, key: LogicalKeyboardKey.arrowLeft, to: find.byType(CrashScreen));
    focusNodeIn(export).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(crashLog.exports, 1);
    expect(find.text('No diagnostics on this platform'), findsOneWidget);
  });
}
