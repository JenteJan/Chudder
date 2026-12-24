import 'dart:io';

import 'package:audio_service_platform_interface/audio_service_platform_interface.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/cast/cast_phone_hold.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('uk.jentejan.chudder/cast_hold');
  final said = <String>[];
  final keeps = <bool>[];

  // Made inside the fake clock, which its timers and futures have to be on.
  CastPhoneHold made() => CastPhoneHold(
        supported: true,
        configure: (ConfigureRequest request) async => keeps.add(!request.config.androidStopForegroundOnPause),
        endPause: () => said.add('endPause'),
      );

  setUp(() {
    said.clear();
    keeps.clear();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      said.add(call.method);
      return null;
    });
    addTearDown(() => binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
  });

  test('a cast keeps the phone awake through a pause, and lets go at its end', () {
    fakeAsync((async) {
      final hold = made();
      hold.update(casting: false, playing: true);
      async.flushMicrotasks();
      expect(said, isEmpty, reason: 'nothing cast');
      hold.update(casting: true, playing: true);
      hold.update(casting: true, playing: false);
      async.elapse(const Duration(minutes: 59));
      hold.update(casting: true, playing: true);
      hold.update(casting: true, playing: false);
      async.elapse(const Duration(minutes: 59));
      expect(said, ['hold']);
      expect(keeps, [true]);
      hold.update(casting: false, playing: false);
      async.elapse(const Duration(hours: 2));
      expect(said, ['hold', 'release']);
      expect(keeps, [true, false]);
    });
  });

  test('a television that has the film from the server lets the phone sleep in a pause', () {
    fakeAsync((async) {
      final hold = made();
      hold.update(casting: true, playing: true, needsPhone: false);
      async.elapse(const Duration(hours: 2));
      expect(said, ['hold']);
      hold.update(casting: true, playing: false, needsPhone: false);
      async.flushMicrotasks();
      expect(said, ['hold', 'release', 'endPause']);
      hold.update(casting: true, playing: true, needsPhone: false);
      async.flushMicrotasks();
      expect(said.last, 'hold');
    });
  });

  test('one forgotten in a pause lets the phone sleep, and playing on takes it back', () {
    fakeAsync((async) {
      final hold = made();
      hold.update(casting: true, playing: true);
      hold.update(casting: true, playing: false);
      async.elapse(const Duration(minutes: 61));
      expect(said, ['hold', 'release', 'endPause']);
      hold.update(casting: true, playing: false);
      async.elapse(const Duration(hours: 2));
      expect(said, hasLength(3));
      hold.update(casting: true, playing: true);
      async.flushMicrotasks();
      expect(said.last, 'hold');
      expect(keeps, [true, false, true]);
    });
  });

  test('the notification is not for media alone, which Android 16 lets go ten minutes into a pause', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    final service = RegExp(r'<service\s[^>]*audioservice\.AudioService"[^>]*>').firstMatch(manifest)!.group(0)!;
    final types = RegExp('foregroundServiceType="([^"]*)"').firstMatch(service)!.group(1)!.split('|');
    expect(types, unorderedEquals(['mediaPlayback', 'connectedDevice']));
    for (final permission in ['FOREGROUND_SERVICE_MEDIA_PLAYBACK', 'FOREGROUND_SERVICE_CONNECTED_DEVICE', 'CHANGE_WIFI_MULTICAST_STATE']) {
      expect(manifest, contains('android.permission.$permission"'), reason: 'or Android refuses the types');
    }
  });
}
