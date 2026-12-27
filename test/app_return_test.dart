// Home asks for what to carry on with when the app comes back: a cast left
// with the television's Home button is told of by nobody.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/app_return.dart';

void main() {
  testWidgets('back from out of sight asks once, a lost focus does not', (tester) async {
    var asked = 0;
    final back = AppReturn(() => asked++);
    void go(List<AppLifecycleState> states) => states.forEach(tester.binding.handleAppLifecycleStateChanged);
    const leave = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
    const enter = [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed];

    go([AppLifecycleState.resumed, AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await tester.pump(const Duration(seconds: 1));
    expect(asked, 0);

    go([...leave, ...enter]);
    expect(asked, 0, reason: 'the connections are renewed first');
    await tester.pump(const Duration(seconds: 1));
    expect(asked, 1);

    go([...leave, ...enter]);
    await tester.pump(const Duration(seconds: 1));
    expect(asked, 1, reason: 'back and forth');

    go(leave);
    await tester.pump(const Duration(minutes: 1));
    go(enter);
    await tester.pump(const Duration(seconds: 1));
    expect(asked, 2);
    back.dispose();
  });
}
