import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/mac_mouse_cursors.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('uk.jentejan.chudder/mouse_cursor');
  late List<String> calls;

  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return true;
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test('macOS hands the cursor channel to the app', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await MacMouseCursors.install();
    expect(calls, ['install']);
  });

  test('elsewhere the engine keeps it', () async {
    for (final platform in [TargetPlatform.windows, TargetPlatform.linux, TargetPlatform.android]) {
      debugDefaultTargetPlatformOverride = platform;
      await MacMouseCursors.install();
    }
    expect(calls, isEmpty);
  });

  test('a window without the host keeps the engine cursors, no error', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    await expectLater(MacMouseCursors.install(), completes);
  });
}
