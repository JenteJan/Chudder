import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/windows_hdr.dart';

/// HDR video only switches the window to HDR while its display is in HDR: an
/// HDR swap chain anywhere else is clipped at SDR white.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('chudder/hdr');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  bool? displayHdr;
  final calls = <String>[];

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'supported' => true,
        'displayHdr' => displayHdr,
        _ => null,
      };
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('passes on what the runner says about the display', () async {
    displayHdr = true;
    expect(await WindowsHdr.displayHdr(), isTrue);
    displayHdr = false;
    expect(await WindowsHdr.displayHdr(), isFalse);
    expect(calls, contains('displayHdr'));
  });

  test('a runner without the method counts as a display that is not in HDR', () async {
    displayHdr = null;
    expect(await WindowsHdr.displayHdr(), isFalse);
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'supported') return true;
      throw MissingPluginException();
    });
    expect(await WindowsHdr.displayHdr(), isFalse);
  });

  test('the runner tells when the display goes in or out of HDR', () async {
    displayHdr = false;
    expect(await WindowsHdr.displayHdr(), isFalse);
    expect(WindowsHdr.display.value, isFalse);

    Future<void> push(bool hdr) => messenger.handlePlatformMessage(
          'chudder/hdr',
          const StandardMethodCodec().encodeMethodCall(MethodCall('displayHdrChanged', hdr)),
          (_) {},
        );

    var heard = 0;
    void listener() => heard++;
    WindowsHdr.display.addListener(listener);
    await push(true);
    expect(WindowsHdr.display.value, isTrue);
    await push(false);
    expect(WindowsHdr.display.value, isFalse);
    expect(heard, 2);
    WindowsHdr.display.removeListener(listener);
  });

  test('asks for HDR frames while browsing only when the wish changes, and gives up on an old runner', () async {
    final asked = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'supported') return true;
      if (call.method == 'setHdrBrowse') {
        asked.add((call.arguments as Map)['enabled']);
        return true;
      }
      return null;
    });
    await WindowsHdr.setBrowse(true);
    await WindowsHdr.setBrowse(true);
    await WindowsHdr.setBrowse(false);
    expect(asked, [true, false]);

    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'supported') return true;
      throw MissingPluginException();
    });
    await WindowsHdr.setBrowse(true);
  });

  test('asks for HDR frames while browsing again after the runner failed to take them', () async {
    final asked = <Object?>[];
    var fail = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'supported') return true;
      if (call.method == 'setHdrBrowse') {
        asked.add((call.arguments as Map)['enabled']);
        if (fail) throw PlatformException(code: 'busy');
        return true;
      }
      return null;
    });
    // Starts from a known wish, whatever an earlier test left.
    await WindowsHdr.setBrowse(false);
    await WindowsHdr.setBrowse(true);
    asked.clear();

    fail = true;
    await WindowsHdr.setBrowse(false);
    fail = false;
    await WindowsHdr.setBrowse(false);
    await WindowsHdr.setBrowse(false);
    expect(asked, [false, false]);
  });
}
