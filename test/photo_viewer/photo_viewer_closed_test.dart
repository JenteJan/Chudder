// A closed photo viewer leaves the system bars alone when the app comes back.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/photo_viewer/photo_viewer_screen.dart';
import 'package:chudder/util/themes_data.dart';

import '../dpad/dpad_fakes.dart';
import '../dpad/dpad_walk.dart';

void main() {
  testWidgets('a closed viewer no longer hears of the app coming back', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final open = ValueNotifier(true);
    addTearDown(open.dispose);
    await pumpDpad(
      tester,
      overrides: [...playerFakes, sharedPreferencesProvider.overrideWithValue(preferences)],
      child: ValueListenableBuilder(
        valueListenable: open,
        builder: (context, value, _) => ThemesData(
          light: ThemeData.light(),
          dark: ThemeData.dark(),
          child: value ? const PhotoViewerScreen(items: []) : const SizedBox(),
        ),
      ),
    );

    var barsSet = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method.startsWith('SystemChrome.setEnabledSystemUI')) barsSet++;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    void comeBack() {
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }

    comeBack();
    expect(barsSet, 1, reason: 'the open viewer sets them');

    open.value = false;
    await tester.pump();
    barsSet = 0;
    comeBack();
    expect(barsSet, 0);
  });
}
