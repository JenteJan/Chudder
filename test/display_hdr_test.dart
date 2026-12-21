import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/display_hdr.dart';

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
    expect(await DisplayHdr.displayHdr(), isTrue);
    displayHdr = false;
    expect(await DisplayHdr.displayHdr(), isFalse);
    expect(calls, contains('displayHdr'));
  });

  test('a runner without the method counts as a display that is not in HDR', () async {
    displayHdr = null;
    expect(await DisplayHdr.displayHdr(), isFalse);
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'supported') return true;
      throw MissingPluginException();
    });
    expect(await DisplayHdr.displayHdr(), isFalse);
  });

  test('the runner tells when the display goes in or out of HDR', () async {
    displayHdr = false;
    expect(await DisplayHdr.displayHdr(), isFalse);
    expect(DisplayHdr.display.value, isFalse);

    Future<void> push(bool hdr) => messenger.handlePlatformMessage(
          'chudder/hdr',
          const StandardMethodCodec().encodeMethodCall(MethodCall('displayHdrChanged', hdr)),
          (_) {},
        );

    var heard = 0;
    void listener() => heard++;
    DisplayHdr.display.addListener(listener);
    await push(true);
    expect(DisplayHdr.display.value, isTrue);
    await push(false);
    expect(DisplayHdr.display.value, isFalse);
    expect(heard, 2);
    DisplayHdr.display.removeListener(listener);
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
    await DisplayHdr.setBrowse(true);
    await DisplayHdr.setBrowse(true);
    await DisplayHdr.setBrowse(false);
    expect(asked, [true, false]);

    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'supported') return true;
      throw MissingPluginException();
    });
    await DisplayHdr.setBrowse(true);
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
    await DisplayHdr.setBrowse(false);
    await DisplayHdr.setBrowse(true);
    asked.clear();

    fail = true;
    await DisplayHdr.setBrowse(false);
    fail = false;
    await DisplayHdr.setBrowse(false);
    await DisplayHdr.setBrowse(false);
    expect(asked, [false, false]);
  });
}
