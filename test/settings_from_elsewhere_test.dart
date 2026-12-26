// Settings that come in from another device or another build: written by a
// browser, whose whole numbers have no point, taken by a sync while something
// is changed here, or followed by what they set without a restart.

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' hide ConnectionState;

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/models/settings/subtitle_settings_model.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync/background_download_provider.dart';
import 'package:chudder/providers/update_notifications_provider.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/settings_sync/sync_engine.dart';
import 'package:chudder/util/settings_sync/sync_model.dart';
import 'package:chudder/util/settings_transfer.dart';

/// What the browser stores for [json]: 1.0 as 1.
Object? _asBrowser(Object? json) => switch (json) {
  final Map map => {for (final entry in map.entries) '${entry.key}': _asBrowser(entry.value)},
  final List list => list.map(_asBrowser).toList(),
  final double number when number == number.truncateToDouble() => number.toInt(),
  _ => json,
};

class _Notifications extends UpdateNotifications {
  _Notifications(super.ref);
  int planned = 0;

  @override
  Future<void> registerBackgroundTask() async => planned++;
}

class _Downloader extends BackgroundDownloader {
  final limits = <int>[];

  @override
  Future<void> setMaxConcurrent(int value) async => limits.add(value);
}

class _Store implements SyncLocalStore {
  final values = <String, String>{};

  @override
  String? getString(String key) => values[key];

  @override
  Future<void> setString(String key, String value) async => values[key] = value;
}

/// An account whose writes let something happen here meanwhile.
class _SlowAccount implements SyncRemote {
  Map<String, String>? prefs;
  void Function()? duringWrite;

  @override
  Future<SyncRecord?> read() async => SyncRecord.fromPrefs(prefs);

  @override
  Future<bool> write(SyncRecord record) async {
    duringWrite?.call();
    prefs = record.toPrefs();
    return true;
  }
}

void main() {
  test('the subtitle look the browser stored is read as it is', () {
    const look = SubtitleSettingsModel(
      fontSize: 72,
      verticalOffset: 0,
      color: Color(0xFFFFFFFF),
      outlineColor: Color(0xFF000000),
      outlineSize: 5,
      shadow: 1,
    );
    expect(SubtitleSettingsModel.fromJson(jsonEncode(_asBrowser(look.toMap()))), look);
    expect(Vector2.fromMap({'x': 10, 'y': 20.5}).x, 10.0);
  });

  test('a language the app has only for another region, or not at all, is still answered', () {
    expect(supportedLocaleFor(const Locale('nl')), const Locale('nl'));
    expect(supportedLocaleFor(const Locale('nl', 'BE')).languageCode, 'nl');
    expect(supportedLocaleFor(const Locale('und')), const Locale('en'));
    expect(supportedLocaleFor(null), const Locale('en'));
  });

  group('taken from another device', () {
    late ProviderContainer container;
    late _Notifications notifications;
    late _Downloader downloader;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          updateNotificationsProvider.overrideWith((ref) => notifications = _Notifications(ref)),
          backgroundDownloaderProvider.overrideWith(() => downloader = _Downloader()),
        ],
      );
      addTearDown(container.dispose);
    });

    /// As a sync or an import hands them over.
    Future<void> take(ClientSettingsModel Function(ClientSettingsModel) change) async {
      final settings = container.read(clientSettingsProvider.notifier);
      await settings.initialize(change(container.read(clientSettingsProvider)));
      settings.saveNow();
      await container.pump();
    }

    test('the interval of the check for new items plans it again', () async {
      container.read(updateNotificationsProvider);
      await take((settings) => settings.copyWith(maxConcurrentDownloads: 7));
      expect(notifications.planned, 0, reason: 'only for the interval itself');
      await take((settings) => settings.copyWith(updateNotificationsInterval: const Duration(minutes: 15)));
      expect(notifications.planned, 1);
    });

    test('the number of downloads at a time reaches the downloader', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.bbflight.background_downloader'),
        (_) async => null,
      );
      expect(container.read(backgroundDownloaderProvider), isA<FileDownloader>());
      await take((settings) => settings.copyWith(maxConcurrentDownloads: 5));
      expect(downloader.limits, [5]);
    });
  });

  test('a setting changed while the sync still writes does not undo what it took', () async {
    final account = _SlowAccount();
    final first = _Store()..values[SettingsSection.player.key] = '{"skip":10,"other":1}';
    final second = _Store()..values[SettingsSection.player.key] = '{"skip":10,"other":1}';
    var now = DateTime.utc(2026, 12, 1);
    DateTime clock() => now = now.add(const Duration(minutes: 1));

    // The running app on the second device: it stores all it knows.
    Map<String, dynamic> app() => jsonDecode(second.values[SettingsSection.player.key]!) as Map<String, dynamic>;
    var running = app();
    final firstSync = SyncEngine(local: first, remote: account, clock: clock);
    final secondSync = SyncEngine(
      local: second,
      remote: account,
      clock: clock,
      onPulled: (sections) async {
        expect(sections, {SettingsSection.player});
        running = app();
      },
    );

    final made = await firstSync.createProfile(
      const SyncSetup(),
      name: 'Home',
      kind: DeviceKind.desktop,
      deviceName: 'one',
    );
    var firstSetup = made.setup;
    var secondSetup = secondSync.follow(const SyncSetup(), firstSetup.profileId!, deviceName: 'two');
    secondSetup = (await secondSync.sync(secondSetup, deviceName: 'two')).setup;

    first.values[SettingsSection.player.key] = '{"skip":30,"other":1}';
    firstSetup = (await firstSync.sync(firstSetup, deviceName: 'one')).setup;

    // Long unseen, so this sync writes; the volume moves meanwhile.
    now = now.add(const Duration(days: 1));
    account.duringWrite = () {
      account.duringWrite = null;
      running = {...running, 'other': 2};
      second.values[SettingsSection.player.key] = jsonEncode(running);
    };
    secondSetup = (await secondSync.sync(secondSetup, deviceName: 'two')).setup;
    expect(app(), {'skip': 30, 'other': 2});

    await secondSync.sync(secondSetup, deviceName: 'two');
    await firstSync.sync(firstSetup, deviceName: 'one');
    expect(jsonDecode(first.values[SettingsSection.player.key]!), {'skip': 30, 'other': 2});
  });
}
