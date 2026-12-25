// The settings file while a slider is dragged: written now and then instead
// of on every step, and whole again before the app is gone.
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_windows/path_provider_windows.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_windows/shared_preferences_windows.dart';

import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/util/held_settings_store.dart';

class _Counting extends InMemorySharedPreferencesStore {
  _Counting() : super.withData({'flutter.subtitleSettings': 'as it was'});
  final writes = <(String, Object)>[];

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    writes.add((key, value));
    return super.setValue(valueType, key, value);
  }
}

class _Folder extends PathProviderWindows {
  _Folder(this.path);
  final String path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
}

void main() {
  const player = 'flutter.videoPlayerSettings';
  late _Counting disk;
  late HeldSettingsStore store;

  setUp(() {
    disk = _Counting();
    store = HeldSettingsStore(disk);
  });

  test('two seconds of dragging is a handful of writes, ending on the last value', () {
    fakeAsync((async) {
      for (var i = 0; i < 120; i++) {
        store.setValue('String', player, 'volume $i');
        async.elapse(const Duration(milliseconds: 16));
      }
      expect(disk.writes.first, (player, 'volume 0'), reason: 'the first change is written at once');
      expect(disk.writes.length, lessThanOrEqualTo(5));
      async.elapse(const Duration(seconds: 2));
      expect(disk.writes.last, (player, 'volume 119'));
      expect(disk.writes.length, lessThanOrEqualTo(6));

      // At rest, the next change is written at once again.
      final before = disk.writes.length;
      store.setValue('String', player, 'later');
      async.flushMicrotasks();
      expect(disk.writes, hasLength(before + 1));
    });
  });

  test('a value the file already has is not written, and other keys never wait', () {
    fakeAsync((async) {
      store.getAll();
      async.flushMicrotasks();
      store.setValue('String', 'flutter.subtitleSettings', 'as it was');
      expect(disk.writes, isEmpty);

      store.setValue('String', player, 'a');
      store.setValue('StringList', 'flutter.loginCredentialsKey', const ['one']);
      store.setValue('StringList', 'flutter.loginCredentialsKey', const ['one', 'two']);
      async.flushMicrotasks();
      expect(disk.writes, hasLength(3));
    });
  });

  test('reading it all has what was still held', () async {
    await store.setValue('String', player, 'a');
    await store.setValue('String', player, 'b');
    expect((await store.getAll())[player], 'b');
    await store.setValue('String', player, 'c');
    await store.remove(player);
    await store.flush();
    expect((await disk.getAll())[player], isNull);
  });

  test('leaving the screen writes what is held', () {
    fakeAsync((async) {
      store.setValue('String', player, 'a');
      store.setValue('String', player, 'b');
      async.flushMicrotasks();
      expect(disk.writes.last, (player, 'a'));
      store.didChangeAppLifecycleState(AppLifecycleState.hidden);
      async.flushMicrotasks();
      expect(disk.writes.last, (player, 'b'));
    });
  });

  test('a volume and a subtitle size changed just before closing are in the file at the next start', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final folder = Directory.systemTemp.createTempSync('held-settings');
    final before = SharedPreferencesStorePlatform.instance;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      SharedPreferencesStorePlatform.instance = before;
      SharedPreferences.resetStatic();
      folder.deleteSync(recursive: true);
    });
    SharedPreferencesWindows onDisk() => SharedPreferencesWindows()..pathProvider = _Folder(folder.path);
    SharedPreferencesStorePlatform.instance = onDisk();
    HeldSettingsStore.install();

    final settings = SharedHelper(sharedPreferences: await SharedPreferences.getInstance());
    for (var i = 0; i <= 40; i++) {
      settings.videoPlayerSettings = settings.videoPlayerSettings.copyWith(internalVolume: i.toDouble());
      settings.subtitleSettings = settings.subtitleSettings.copyWith(fontSize: 20.0 + i);
    }
    expect(settings.videoPlayerSettings.internalVolume, 40, reason: 'the app itself has it at once');
    // What the window's close button waits for.
    await HeldSettingsStore.flushInstalled();

    final file = jsonDecode(File('${folder.path}/shared_preferences.json').readAsStringSync()) as Map;
    expect((jsonDecode(file[player] as String) as Map)['internalVolume'], 40);

    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = onDisk();
    final next = SharedHelper(sharedPreferences: await SharedPreferences.getInstance());
    expect(next.videoPlayerSettings.internalVolume, 40);
    expect(next.subtitleSettings.fontSize, 60);
  });
}
