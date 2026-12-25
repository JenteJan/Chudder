// An unlocked app no longer has its lock screens setting the system bars at
// every resume.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/login/lock_screen.dart';

class _NoOne extends User {
  @override
  Null build() => null;
}

void main() {
  testWidgets('once it is gone a resume is no longer its business', (tester) async {
    final modes = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method.startsWith('SystemChrome.setEnabledSystemUI')) modes.add(call.arguments);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    Future<void> resume() async {
      modes.clear();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    }

    Future<void> show(Widget page) => tester.pumpWidget(
          ProviderScope(
            overrides: [userProvider.overrideWith(_NoOne.new)],
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: page,
            ),
          ),
        );

    await show(const LockScreen());
    await tester.pump();
    await resume();
    expect(modes, hasLength(1));

    await show(const SizedBox());
    await tester.pumpAndSettle();
    await resume();
    expect(modes, isEmpty);
  });
}
