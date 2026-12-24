import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/widgets/shared/progress_floating_button.dart';

void main() {
  /// How often the screen lock was turned on or off.
  var toggles = 0;

  TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMessageHandler(
    'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
    (_) async {
      toggles++;
      return const StandardMessageCodec().encodeMessage(<Object?>[null]);
    },
  );

  setUp(() {
    toggles = 0;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  void countAndClose(RestartableTimerController timer) => fakeAsync((async) {
        timer.play();
        async.elapse(const Duration(seconds: 1));
        timer.cancel();
        async.flushMicrotasks();
      });

  test("a countdown over a film leaves the player's screen lock alone", () {
    countAndClose(RestartableTimerController(
      const Duration(seconds: 30),
      const Duration(milliseconds: 33),
      keepsScreenOn: false,
    ));
    expect(toggles, 0);
  });

  test('a slideshow keeps the screen on while it runs', () {
    countAndClose(RestartableTimerController(const Duration(seconds: 5), const Duration(milliseconds: 32)));
    expect(toggles, 2);
  });
}
