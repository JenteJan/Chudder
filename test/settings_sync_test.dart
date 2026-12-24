// Settings sync between devices on one account, with the account's record
// kept as the server keeps it (text by key, written whole) and each device's
// settings in a map of its own.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/util/settings_sync/sync_engine.dart';
import 'package:chudder/util/settings_sync/sync_model.dart';
import 'package:chudder/util/settings_transfer.dart';

class _Device implements SyncLocalStore {
  final Map<String, String> values = {};

  @override
  String? getString(String key) => values[key];

  @override
  Future<void> setString(String key, String value) async => values[key] = value;

  Map<String, dynamic> json(SettingsSection section) => jsonDecode(values[section.key]!) as Map<String, dynamic>;
  void set(SettingsSection section, Object value) => values[section.key] = jsonEncode(value);
}

class _Account implements SyncRemote {
  Map<String, String>? prefs;
  bool reachable = true;

  /// Drops the next write after reading it back as someone else's.
  int loseWrites = 0;

  @override
  Future<SyncRecord?> read() async => reachable ? SyncRecord.fromPrefs(prefs) : null;

  @override
  Future<bool> write(SyncRecord record) async {
    if (!reachable) return false;
    if (loseWrites > 0) {
      loseWrites--;
      return true;
    }
    prefs = record.toPrefs();
    return true;
  }
}

class _Clock {
  DateTime now = DateTime.utc(2026, 10, 15, 12);
  DateTime call() => now;
  void advance(Duration by) => now = now.add(by);
}

void main() {
  late _Account account;
  late _Clock clock;
  late _Device tv, phone;
  late SyncEngine tvSync, phoneSync;
  late SyncSetup tvSetup, phoneSetup;

  setUp(() async {
    account = _Account();
    clock = _Clock();
    tv = _Device();
    phone = _Device();
    tvSync = SyncEngine(local: tv, remote: account, clock: clock.call, kind: DeviceKind.tv);
    phoneSync = SyncEngine(local: phone, remote: account, clock: clock.call, kind: DeviceKind.phone);

    tv.set(SettingsSection.player, {'enableSpeedBoost': true, 'playerOptions': 'libMDK', 'skipForward': 30});
    tv.set(SettingsSection.subtitles, {'outlineSize': 60});
    tv.set(SettingsSection.app, {'maxConcurrentDownloads': 4, 'syncPath': '/tv/downloads'});
    tv.set(SettingsSection.languages, {
      'askToRemember': true,
      'rules': [
        {'language': 'ja', 'keepOriginalAudio': true}
      ],
      'remembered': [
        {'userId': 'u', 'scopeId': 'show-a', 'audioLanguage': 'ja', 'savedAt': '2026-10-01T00:00:00.000'}
      ],
    });

    phone.set(SettingsSection.player, {'enableSpeedBoost': false, 'playerOptions': 'libMPV', 'skipForward': 10});
    phone.set(SettingsSection.subtitles, {'outlineSize': 30});
    phone.set(SettingsSection.app, {'maxConcurrentDownloads': 1, 'syncPath': '/phone/downloads'});
    phone.set(SettingsSection.languages, {
      'askToRemember': false,
      'rules': [],
      'remembered': [
        {'userId': 'u', 'scopeId': 'show-b', 'subtitlesOff': true, 'savedAt': '2026-10-02T00:00:00.000'}
      ],
    });

    final created = await tvSync.createProfile(const SyncSetup(), name: 'TV', kind: DeviceKind.tv, deviceName: 'TV');
    tvSetup = created.setup;
    phoneSetup = phoneSync.follow(const SyncSetup(), tvSetup.profileId!, deviceName: 'Phone');
  });

  Future<SyncOutcome> syncTv() async {
    final outcome = await tvSync.sync(tvSetup, deviceKind: DeviceKind.tv);
    tvSetup = outcome.setup;
    return outcome;
  }

  Future<SyncOutcome> syncPhone() async {
    final outcome = await phoneSync.sync(phoneSetup, deviceKind: DeviceKind.phone);
    phoneSetup = outcome.setup;
    return outcome;
  }

  group('setting a device up from a profile', () {
    test('it takes every section, and keeps what is its own', () async {
      final outcome = await syncPhone();
      expect(outcome.error, isNull);
      expect(outcome.pulled, containsAll([SettingsSection.player, SettingsSection.subtitles, SettingsSection.app]));
      expect(phone.json(SettingsSection.player)['skipForward'], 30);
      expect(phone.json(SettingsSection.subtitles)['outlineSize'], 60);
      // What describes the phone stays the phone's.
      expect(phone.json(SettingsSection.player)['playerOptions'], 'libMPV');
      expect(phone.json(SettingsSection.app)['syncPath'], '/phone/downloads');
      // The rules came; what the phone remembered stayed, and the TV's joined it.
      expect(phone.json(SettingsSection.languages)['rules'], hasLength(1));
      final remembered = (phone.json(SettingsSection.languages)['remembered'] as List).map((e) => e['scopeId']);
      expect(remembered, containsAll(['show-a', 'show-b']));
    });

    test('a section kept as its own is neither taken nor given', () async {
      phoneSetup = phoneSync.follow(const SyncSetup(), tvSetup.profileId!,
          keepOwn: {SettingsSection.subtitles}, deviceName: 'Phone');
      await syncPhone();
      expect(phone.json(SettingsSection.subtitles)['outlineSize'], 30);

      phone.set(SettingsSection.subtitles, {'outlineSize': 25});
      clock.advance(const Duration(minutes: 1));
      final outcome = await syncPhone();
      expect(outcome.pushed, isNot(contains(SettingsSection.subtitles)));
      await syncTv();
      expect(tv.json(SettingsSection.subtitles)['outlineSize'], 60);
    });
  });

  group('changes', () {
    setUp(() async => await syncPhone());

    test('one made on the phone reaches the TV', () async {
      clock.advance(const Duration(minutes: 5));
      phone.set(SettingsSection.player, {...phone.json(SettingsSection.player), 'skipForward': 15});
      final pushed = await syncPhone();
      expect(pushed.pushed, {SettingsSection.player});

      clock.advance(const Duration(minutes: 1));
      final pulled = await syncTv();
      expect(pulled.pulled, {SettingsSection.player});
      expect(tv.json(SettingsSection.player)['skipForward'], 15);
      expect(tv.json(SettingsSection.player)['playerOptions'], 'libMDK');
    });

    test('changes to different sections on both devices both survive', () async {
      clock.advance(const Duration(minutes: 5));
      phone.set(SettingsSection.player, {...phone.json(SettingsSection.player), 'skipForward': 15});
      tv.set(SettingsSection.subtitles, {'outlineSize': 70});
      tvSetup = tvSync.track(tvSetup).setup;
      phoneSetup = phoneSync.track(phoneSetup).setup;
      await syncPhone();
      await syncTv();
      await syncPhone();
      expect(tv.json(SettingsSection.player)['skipForward'], 15);
      expect(phone.json(SettingsSection.subtitles)['outlineSize'], 70);
    });

    test('the same section changed on both: the later change wins on both', () async {
      clock.advance(const Duration(minutes: 5));
      tv.set(SettingsSection.subtitles, {'outlineSize': 70});
      tvSetup = tvSync.track(tvSetup).setup;
      clock.advance(const Duration(minutes: 1));
      phone.set(SettingsSection.subtitles, {'outlineSize': 40});
      phoneSetup = phoneSync.track(phoneSetup).setup;
      // The TV gets there first, with the older change.
      await syncTv();
      await syncPhone();
      await syncTv();
      expect(phone.json(SettingsSection.subtitles)['outlineSize'], 40);
      expect(tv.json(SettingsSection.subtitles)['outlineSize'], 40);
    });

    test('nothing changed: nothing written', () async {
      final before = account.prefs;
      final outcome = await syncTv();
      expect(outcome.pushed, isEmpty);
      expect(outcome.pulled, isEmpty);
      expect(identical(account.prefs, before), isTrue);
    });
  });

  group('memories', () {
    test('remembered languages from both devices end up on both', () async {
      await syncPhone();
      await syncTv();
      final tvRemembered = (tv.json(SettingsSection.languages)['remembered'] as List).map((e) => e['scopeId']);
      expect(tvRemembered, containsAll(['show-a', 'show-b']));
    });

    test('the same show remembered on both: the later choice', () async {
      await syncPhone();
      clock.advance(const Duration(minutes: 5));
      phone.set(SettingsSection.languages, {
        ...phone.json(SettingsSection.languages),
        'remembered': [
          {'userId': 'u', 'scopeId': 'show-a', 'audioLanguage': 'en', 'savedAt': '2026-10-10T00:00:00.000'}
        ],
      });
      await syncPhone();
      await syncTv();
      final showA =
          (tv.json(SettingsSection.languages)['remembered'] as List).firstWhere((e) => e['scopeId'] == 'show-a');
      expect(showA['audioLanguage'], 'en');
    });

    test('collection queues and watched languages merge without counting twice', () async {
      tv.values[SettingsSection.collectionQueues.key] = jsonEncode([
        {
          'userId': 'u',
          'id': 'pokemon',
          'itemIds': ['a', 'b'],
          'savedAt': '2026-10-01T00:00:00.000'
        },
      ]);
      phone.values[SettingsSection.collectionQueues.key] = jsonEncode([
        {
          'userId': 'u',
          'id': 'pokemon',
          'itemIds': ['b', 'a'],
          'savedAt': '2026-10-05T00:00:00.000'
        },
        {
          'userId': 'u',
          'id': 'ghibli',
          'itemIds': ['x', 'y'],
          'savedAt': '2026-10-03T00:00:00.000'
        },
      ]);
      final day = DateTime.now().millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
      tv.values[SettingsSection.watchedLanguages.key] = jsonEncode({
        'ja': [5, day]
      });
      phone.values[SettingsSection.watchedLanguages.key] = jsonEncode({
        'ja': [3, day],
        'en': [2, day]
      });
      await syncPhone();
      await syncTv();
      await syncPhone();
      for (final device in [tv, phone]) {
        final queues = jsonDecode(device.values[SettingsSection.collectionQueues.key]!) as List;
        expect(queues.map((q) => q['id']), unorderedEquals(['pokemon', 'ghibli']));
        expect(queues.firstWhere((q) => q['id'] == 'pokemon')['itemIds'], ['b', 'a']);
        final watched = jsonDecode(device.values[SettingsSection.watchedLanguages.key]!) as Map;
        expect(watched['ja'][0], 5);
        expect(watched['en'][0], 2);
      }
      // Meeting again changes nothing.
      final again = await syncTv();
      expect(again.memoriesChanged, isFalse);
    });

    test('a show hidden from Next up on one device is hidden on the other, and put back on both', () async {
      List<Map> hiddenOn(_Device device) =>
          (jsonDecode(device.values[SettingsSection.hiddenSeries.key] ?? '[]') as List).cast<Map>();
      tv.values[SettingsSection.hiddenSeries.key] = jsonEncode([
        {'userId': 'u', 'id': 'show-x', 'name': 'X', 'savedAt': '2026-10-10T00:00:00.000Z', 'hidden': true},
      ]);
      await syncTv();
      await syncPhone();
      expect(hiddenOn(phone).single['id'], 'show-x');
      expect(hiddenOn(phone).single['hidden'], isTrue);

      // Put back on the phone later: the choice, not the absence, travels.
      phone.values[SettingsSection.hiddenSeries.key] = jsonEncode([
        {'userId': 'u', 'id': 'show-x', 'name': 'X', 'savedAt': '2026-10-12T00:00:00.000Z', 'hidden': false},
      ]);
      await syncPhone();
      await syncTv();
      expect(hiddenOn(tv).single['hidden'], isFalse);
      final again = await syncTv();
      expect(again.memoriesChanged, isFalse);
    });

    test('another account signed in on the same device keeps its hidden shows and memories out of this account',
        () async {
      List<Map> hiddenOn(_Device device) =>
          (jsonDecode(device.values[SettingsSection.hiddenSeries.key] ?? '[]') as List).cast<Map>();
      final ownSync = SyncEngine(local: tv, remote: account, clock: clock.call, kind: DeviceKind.tv, userId: 'u');
      tv.values[SettingsSection.hiddenSeries.key] = jsonEncode([
        {'userId': 'u', 'id': 'show-x', 'name': 'X', 'savedAt': '2026-10-10T00:00:00.000Z', 'hidden': true},
        {'userId': 'v', 'id': 'show-y', 'name': 'Y', 'savedAt': '2026-10-10T00:00:00.000Z', 'hidden': true},
      ]);
      tv.set(SettingsSection.languages, {
        ...tv.json(SettingsSection.languages),
        'remembered': [
          {'userId': 'u', 'scopeId': 'show-a', 'audioLanguage': 'ja', 'savedAt': '2026-10-01T00:00:00.000'},
          {'userId': 'v', 'scopeId': 'show-b', 'audioLanguage': 'de', 'savedAt': '2026-10-01T00:00:00.000'},
        ],
      });
      // What an older version put in the account's record for a third account.
      final leaked = await account.read();
      account.prefs = leaked!
          .withMemories(SyncMemories.fromJson({
            'hidden': [
              {'userId': 'w', 'id': 'show-z', 'name': 'Z', 'savedAt': '2026-10-09T00:00:00.000Z', 'hidden': true},
            ],
          }))
          .toPrefs();

      tvSetup = (await ownSync.sync(tvSetup, deviceKind: DeviceKind.tv)).setup;
      final record = (await account.read())!;
      expect(record.memories.list(MemoryList.hidden).map((e) => e['id']), ['show-x']);
      expect(record.memories.remembered.values.map((e) => e['scopeId']), ['show-a']);
      // The other account's stay on this device, as they were.
      expect(hiddenOn(tv).map((e) => '${e['userId']}:${e['id']}'), unorderedEquals(['u:show-x', 'v:show-y']));
      expect(
        (tv.json(SettingsSection.languages)['remembered'] as List).map((e) => e['scopeId']),
        unorderedEquals(['show-a', 'show-b']),
      );
      final again = await ownSync.sync(tvSetup, deviceKind: DeviceKind.tv);
      expect(again.memoriesChanged, isFalse);
    });

    test('a subtitle file checked and corrected on one device plays corrected on the other; undone on both', () async {
      List<Map> timingsOn(_Device device) =>
          (jsonDecode(device.values[SettingsSection.subtitleTimings.key] ?? '[]') as List).cast<Map>();
      Map<String, Object?> entry(String savedAt, {required bool corrected}) => {
        'userId': 'u',
        'file': 'film|/media/The Film.en.srt',
        'fingerprint': '1200:abcd0123',
        'savedAt': savedAt,
        'verdict': {'kind': 'off', 'from': 25, 'to': 23.976, 'offset': -72050},
        if (corrected) 'corrected': true,
        'noticed': true,
      };
      tv.values[SettingsSection.subtitleTimings.key] = jsonEncode([entry('2026-10-10T00:00:00.000Z', corrected: true)]);
      await syncTv();
      await syncPhone();
      final onPhone = timingsOn(phone).single;
      expect(onPhone['corrected'], isTrue);
      expect(onPhone['fingerprint'], '1200:abcd0123');
      expect((onPhone['verdict'] as Map)['offset'], -72050);

      // Undone on the phone later: the undo travels, not the absence.
      phone.values[SettingsSection.subtitleTimings.key] =
          jsonEncode([entry('2026-10-12T00:00:00.000Z', corrected: false)]);
      await syncPhone();
      await syncTv();
      expect(timingsOn(tv).single['corrected'], isNull);
      final again = await syncTv();
      expect(again.memoriesChanged, isFalse);
    });

    test('a device on no profile still shares memories, and its settings stay its own', () async {
      phoneSetup = phoneSetup.copyWith(enabled: false, profileId: () => null, sections: const {});
      phone.set(SettingsSection.subtitles, {'outlineSize': 20});
      await syncTv();
      final outcome = await syncPhone();
      expect(outcome.error, isNull);
      final remembered = (phone.json(SettingsSection.languages)['remembered'] as List).map((e) => e['scopeId']);
      expect(remembered, unorderedEquals(['show-a', 'show-b']));
      expect(phone.json(SettingsSection.subtitles)['outlineSize'], 20);
      final record = SyncRecord.fromPrefs(account.prefs);
      expect(record.profiles.single.sections[SettingsSection.subtitles]!.value, {'outlineSize': 60});
      expect(record.devices.values.where((device) => device.profileId == null), hasLength(1));
    });

    test('a device that does not share memories keeps them to itself', () async {
      phoneSetup = phoneSetup.copyWith(shareMemories: false);
      await syncPhone();
      final remembered = (phone.json(SettingsSection.languages)['remembered'] as List).map((e) => e['scopeId']);
      expect(remembered, ['show-b']);
    });
  });

  group('history', () {
    test('earlier versions are kept, one per sitting, and can be put back', () async {
      await syncPhone();
      clock.advance(const Duration(hours: 1));
      tv.set(SettingsSection.subtitles, {'outlineSize': 70});
      await syncTv();
      clock.advance(const Duration(minutes: 2));
      tv.set(SettingsSection.subtitles, {'outlineSize': 80});
      await syncTv();

      final record = SyncRecord.fromPrefs(account.prefs);
      final versions = record.history[tvSetup.profileId]!;
      expect(versions, hasLength(1), reason: 'two changes minutes apart are one sitting');
      expect(versions.single.profile.sections[SettingsSection.subtitles]!.value, {'outlineSize': 60});

      clock.advance(const Duration(minutes: 1));
      final restored = await phoneSync.restore(versions.single, deviceName: 'Phone');
      expect(restored.error, isNull);
      await syncTv();
      await syncPhone();
      expect(tv.json(SettingsSection.subtitles)['outlineSize'], 60);
      expect(phone.json(SettingsSection.subtitles)['outlineSize'], 60);
    });

    test('at most twelve versions', () async {
      for (var i = 0; i < 20; i++) {
        clock.advance(const Duration(hours: 1));
        tv.set(SettingsSection.subtitles, {'outlineSize': 40 + i});
        await syncTv();
      }
      expect(SyncRecord.fromPrefs(account.prefs).history[tvSetup.profileId], hasLength(SyncRecord.maxHistory));
    });
  });

  group('when things go wrong', () {
    test('the account out of reach: nothing changes here', () async {
      account.reachable = false;
      final outcome = await syncPhone();
      expect(outcome.error, SyncError.unreachable);
      expect(phone.json(SettingsSection.subtitles)['outlineSize'], 30);
    });

    test('a profile deleted elsewhere: this device stops following it', () async {
      await syncPhone();
      await tvSync.delete(tvSetup.profileId!);
      final outcome = await syncPhone();
      expect(outcome.error, SyncError.profileGone);
      expect(phoneSetup.enabled, isFalse);
      expect(phone.json(SettingsSection.subtitles)['outlineSize'], 60, reason: 'what it had stays');
    });

    test('a write lost to another device is tried again', () async {
      await syncPhone();
      clock.advance(const Duration(minutes: 5));
      phone.set(SettingsSection.subtitles, {'outlineSize': 45});
      account.loseWrites = 1;
      final outcome = await syncPhone();
      expect(outcome.error, isNull);
      await syncTv();
      expect(tv.json(SettingsSection.subtitles)['outlineSize'], 45);
    });
  });

  group('profiles', () {
    test('a second profile made from the first starts as a copy', () async {
      final made = await phoneSync.createProfile(phoneSetup,
          name: 'Phone', kind: DeviceKind.phone, deviceName: 'Phone', copyFromId: tvSetup.profileId);
      phoneSetup = made.setup;
      await syncPhone();
      expect(phone.json(SettingsSection.subtitles)['outlineSize'], 60);
      expect(SyncRecord.fromPrefs(account.prefs).profiles.map((p) => p.name), ['TV', 'Phone']);
    });

    test('used once: taken here without following, device-only fields kept', () async {
      final taken = await phoneSync.takeOnce(tvSetup.profileId!);
      expect(taken.error, isNull);
      expect(taken.taken, contains(SettingsSection.subtitles));
      expect(phone.json(SettingsSection.subtitles)['outlineSize'], 60);
      expect(phone.json(SettingsSection.app)['syncPath'], '/phone/downloads');
      // Not following: a later change on the TV does not come.
      tv.set(SettingsSection.subtitles, {'outlineSize': 99});
      clock.advance(const Duration(hours: 1));
      await syncTv();
      expect(phone.json(SettingsSection.subtitles)['outlineSize'], 60);
    });

    test('renamed', () async {
      await tvSync.rename(tvSetup.profileId!, 'Living room');
      expect(SyncRecord.fromPrefs(account.prefs).profile(tvSetup.profileId)!.name, 'Living room');
    });
  });

  group('devices and changes', () {
    test('every device on the account, with its profile and kind', () async {
      await syncPhone();
      final record = SyncRecord.fromPrefs(account.prefs);
      final devices = record.devicesOn(tvSetup.profileId!);
      expect(devices.map((device) => device.name), unorderedEquals(['TV', 'Phone']));
      expect(devices.firstWhere((device) => device.name == 'Phone').kind, DeviceKind.phone);
      expect(phoneSetup.deviceId, isNotEmpty);
      expect(phoneSetup.deviceId, isNot(tvSetup.deviceId));
    });

    test('a device that is gone is taken off the list', () async {
      await syncPhone();
      await tvSync.forgetDevice(phoneSetup.deviceId);
      expect(SyncRecord.fromPrefs(account.prefs).devices.keys, [tvSetup.deviceId]);
    });

    test('a device unseen for long goes off the list, the settings stay, and it comes back', () async {
      await syncPhone();
      clock.advance(const Duration(hours: 1));
      phone.set(SettingsSection.subtitles, {'outlineSize': 45});
      await syncPhone();
      final profileBefore = SyncRecord.fromPrefs(account.prefs).profile(tvSetup.profileId)!;

      // The phone is put away; the TV goes on syncing.
      clock.advance(SyncEngine.forgetAfter - const Duration(days: 1));
      await syncTv();
      expect(SyncRecord.fromPrefs(account.prefs).devices.keys, contains(phoneSetup.deviceId));
      clock.advance(const Duration(days: 2));
      await syncTv();
      var record = SyncRecord.fromPrefs(account.prefs);
      expect(record.devices.keys, [tvSetup.deviceId]);
      final profileAfter = record.profile(tvSetup.profileId)!;
      expect(profileAfter.name, profileBefore.name);
      expect(profileAfter.sections[SettingsSection.subtitles]!.value, {'outlineSize': 45});
      expect(tv.json(SettingsSection.subtitles)['outlineSize'], 45);

      // Back after months: on the list again, on its profile, its settings as they were.
      final outcome = await syncPhone();
      expect(outcome.error, isNull);
      expect(phoneSetup.enabled, isTrue);
      record = SyncRecord.fromPrefs(account.prefs);
      expect(record.devicesOn(tvSetup.profileId!).map((device) => device.id), contains(phoneSetup.deviceId));
      expect(phone.json(SettingsSection.subtitles)['outlineSize'], 45);
    });

    test('recent changes say who changed what, and one part of a change can be undone', () async {
      await syncPhone();
      clock.advance(const Duration(hours: 1));
      phone.set(SettingsSection.subtitles, {'outlineSize': 45});
      phone.set(SettingsSection.player, {...phone.json(SettingsSection.player), 'skipForward': 5});
      phoneSetup = phoneSync.track(phoneSetup).setup;
      await syncPhone();

      var record = SyncRecord.fromPrefs(account.prefs);
      final changes = record.changesOf(tvSetup.profileId!);
      expect(changes.first.by, 'Phone');
      expect(changes.first.before.keys, unorderedEquals([SettingsSection.subtitles, SettingsSection.player]));
      expect(changes.first.before[SettingsSection.subtitles], {'outlineSize': 60});

      clock.advance(const Duration(minutes: 1));
      final undone =
          await tvSync.undo(tvSetup.profileId!, changes.first, parts: {SettingsSection.subtitles}, deviceName: 'TV');
      expect(undone.error, isNull);
      await syncTv();
      await syncPhone();
      expect(phone.json(SettingsSection.subtitles)['outlineSize'], 60, reason: 'undone');
      expect(phone.json(SettingsSection.player)['skipForward'], 5, reason: 'left as changed');
      record = SyncRecord.fromPrefs(account.prefs);
      expect(record.changesOf(tvSetup.profileId!).first.by, 'TV', reason: 'the undo is a change too');
    });
  });

  group('what is whose', () {
    tearDown(() => leanBackMode = false);

    test('how the picture fits is shared by devices of one kind, and each kind keeps its own', () async {
      final secondPhone = _Device();
      final secondPhoneSync = SyncEngine(local: secondPhone, remote: account, clock: clock.call, kind: DeviceKind.phone);
      var secondSetup = secondPhoneSync.follow(const SyncSetup(), tvSetup.profileId!, deviceName: 'Phone 2');
      secondPhone.set(SettingsSection.player, {'pictureSize': 'whole'});

      tv.set(SettingsSection.player, {...tv.json(SettingsSection.player), 'pictureSize': 'whole'});
      tvSetup = tvSync.track(tvSetup).setup;
      clock.advance(const Duration(minutes: 1));
      await syncTv();
      await syncPhone();
      // The phone picks "fill"; the other phone follows, the TV does not.
      phone.set(SettingsSection.player, {...phone.json(SettingsSection.player), 'pictureSize': 'fill'});
      phoneSetup = phoneSync.track(phoneSetup).setup;
      clock.advance(const Duration(minutes: 1));
      await syncPhone();
      secondSetup = (await secondPhoneSync.sync(secondSetup, deviceKind: DeviceKind.phone)).setup;
      await syncTv();
      expect(secondPhone.json(SettingsSection.player)['pictureSize'], 'fill', reason: 'phones share it');
      expect(tv.json(SettingsSection.player)['pictureSize'], 'whole', reason: 'the TV keeps its own');

      // The TV changes its own: the phones keep theirs, and the TV's survives
      // the phones' next pushes. (A minute on: a change made in the same
      // instant as the profile's last one is no later than it.)
      clock.advance(const Duration(minutes: 1));
      tv.set(SettingsSection.player, {...tv.json(SettingsSection.player), 'pictureSize': 'stretch'});
      tvSetup = tvSync.track(tvSetup).setup;
      clock.advance(const Duration(minutes: 1));
      await syncTv();
      await syncPhone();
      clock.advance(const Duration(minutes: 1));
      phone.set(SettingsSection.player, {...phone.json(SettingsSection.player), 'skipForward': 15});
      phoneSetup = phoneSync.track(phoneSetup).setup;
      clock.advance(const Duration(minutes: 1));
      await syncPhone();
      await syncTv();
      expect(phone.json(SettingsSection.player)['pictureSize'], 'fill');
      expect(tv.json(SettingsSection.player)['pictureSize'], 'stretch', reason: "a phone's push undid the TV's own");
      expect(tv.json(SettingsSection.player)['skipForward'], 15, reason: 'taste still travels');
    });

    test('a phone still on 0.17 keeps its fits in the profile, and the two do not undo each other', () async {
      // What 0.17 put there: the switch for everyone, the fit for phones.
      tv.set(SettingsSection.player, {
        ...tv.json(SettingsSection.player),
        'fillScreen': true,
        'videoFit@phone': 'cover',
        'videoFit@tv': 'contain',
      });
      tvSetup = tvSync.track(tvSetup).setup;
      clock.advance(const Duration(minutes: 1));
      await syncTv();

      phone.set(SettingsSection.player, {
        ...phone.json(SettingsSection.player),
        'pictureSize': 'whole',
        'cameraArea': false,
      });
      phoneSetup = phoneSync.track(phoneSetup).setup;
      clock.advance(const Duration(minutes: 1));
      await syncPhone();
      await syncPhone();
      expect(phone.json(SettingsSection.player)['pictureSize'], 'whole');
      expect(phone.json(SettingsSection.player)['cameraArea'], isFalse);

      final section = (account.prefs == null ? null : SyncRecord.fromPrefs(account.prefs))!
          .profile(tvSetup.profileId)!
          .sections[SettingsSection.player]!
          .toJson(SettingsSection.player);
      final plain = section['v'] as Map;
      expect(plain['fillScreen'], isTrue, reason: '0.17 looks for it there');
      expect(plain['videoFit@phone'], 'cover');
      expect(plain.keys, isNot(contains('pictureSize@phone')), reason: 'an older version drops what it does not know');
      expect((section['x'] as Map)['pictureSize@phone'], 'whole');

      clock.advance(const Duration(minutes: 10));
      final again = await syncPhone();
      expect([again.pulled, again.pushed], everyElement(isEmpty));
    });

    test('a phone following the TV\'s profile keeps its decoding, its quality and its subtitle size', () async {
      tv.set(SettingsSection.player, {...tv.json(SettingsSection.player), 'hardwareAccel': false, 'maxHomeBitrate': 'mbps4'});
      tv.set(SettingsSection.subtitles, {'outlineSize': 60, 'fontSize': 30});
      tv.set(SettingsSection.app, {...tv.json(SettingsSection.app), 'enableBlurEffects': false, 'backgroundImage': 'disabled'});
      phone.set(SettingsSection.player, {...phone.json(SettingsSection.player), 'hardwareAccel': true, 'maxHomeBitrate': 'original'});
      phone.set(SettingsSection.subtitles, {'outlineSize': 30, 'fontSize': 60});
      phone.set(SettingsSection.app, {...phone.json(SettingsSection.app), 'enableBlurEffects': true, 'backgroundImage': 'blurred'});
      tvSetup = tvSync.track(tvSetup).setup;
      clock.advance(const Duration(minutes: 1));
      await syncTv();
      await syncPhone();

      expect(phone.json(SettingsSection.player)['skipForward'], 30, reason: 'taste travels');
      expect(phone.json(SettingsSection.player)['hardwareAccel'], isTrue);
      expect(phone.json(SettingsSection.player)['maxHomeBitrate'], 'original');
      expect(phone.json(SettingsSection.subtitles), {'outlineSize': 60, 'fontSize': 60});
      expect(phone.json(SettingsSection.app)['enableBlurEffects'], isTrue);
      expect(phone.json(SettingsSection.app)['backgroundImage'], 'blurred');
    });

    test('a television neither sends nor takes the speed boost it has no use for', () async {
      await syncPhone();
      leanBackMode = true;
      // The TV's stored "on" never reaches the profile...
      tv.set(SettingsSection.player, {...tv.json(SettingsSection.player), 'enableSpeedBoost': false});
      tvSetup = tvSync.track(tvSetup).setup;
      clock.advance(const Duration(minutes: 1));
      final sent = await syncTv();
      expect(sent.pushed, isEmpty);

      // ...and the phone's change does not reach the TV.
      leanBackMode = false;
      phone.set(SettingsSection.player, {...phone.json(SettingsSection.player), 'enableSpeedBoost': true, 'skipForward': 20});
      phoneSetup = phoneSync.track(phoneSetup).setup;
      clock.advance(const Duration(minutes: 1));
      await syncPhone();
      leanBackMode = true;
      await syncTv();
      expect(tv.json(SettingsSection.player)['skipForward'], 20);
      expect(tv.json(SettingsSection.player)['enableSpeedBoost'], isFalse);
    });

    test('a television takes a phone\'s profile once, not again on every sync', () async {
      // The phone sends its speed boost, which means nothing on a TV.
      await syncPhone();
      clock.advance(const Duration(minutes: 1));
      phone.set(SettingsSection.player, {...phone.json(SettingsSection.player), 'enableSpeedBoost': true});
      phoneSetup = phoneSync.track(phoneSetup).setup;
      clock.advance(const Duration(minutes: 1));
      await syncPhone();
      leanBackMode = true;
      await syncTv();
      for (var i = 0; i < 3; i++) {
        clock.advance(const Duration(minutes: 10));
        final again = await syncTv();
        expect(again.pulled, isEmpty, reason: 'nothing that bears on the TV changed');
        expect(again.pushed, isEmpty);
      }
    });

    test('a television\'s change hands the phone\'s speed boost on unchanged', () async {
      await syncPhone();
      clock.advance(const Duration(minutes: 1));
      phone.set(SettingsSection.player, {...phone.json(SettingsSection.player), 'enableSpeedBoost': true});
      phoneSetup = phoneSync.track(phoneSetup).setup;
      clock.advance(const Duration(minutes: 1));
      await syncPhone();
      leanBackMode = true;
      await syncTv();
      clock.advance(const Duration(minutes: 1));
      tv.set(SettingsSection.player, {...tv.json(SettingsSection.player), 'enableSpeedBoost': false, 'skipForward': 45});
      tvSetup = tvSync.track(tvSetup).setup;
      clock.advance(const Duration(minutes: 1));
      final sent = await syncTv();
      expect(sent.pushed, contains(SettingsSection.player));
      leanBackMode = false;
      final taken = await syncPhone();
      expect(taken.pulled, contains(SettingsSection.player));
      expect(phone.json(SettingsSection.player)['skipForward'], 45);
      expect(phone.json(SettingsSection.player)['enableSpeedBoost'], isTrue, reason: "the TV's push dropped it");
    });

    test('a device setting an older version left in the profile is no change, and goes on the next push', () async {
      await syncPhone();
      final record = SyncRecord.fromPrefs(account.prefs);
      final profile = record.profile(tvSetup.profileId)!;
      final player = profile.sections[SettingsSection.player]!;
      account.prefs = record
          .withProfile(
            profile.copyWith(sections: {
              ...profile.sections,
              SettingsSection.player: SyncedSection(
                value: {...player.value as Map, 'playerOptions': 'libMDK', 'internalVolume': 12},
                at: player.at,
                by: player.by,
              ),
            }),
            now: clock.now,
            device: 'old',
          )
          .toPrefs();
      clock.advance(const Duration(minutes: 1));
      expect((await syncPhone()).pulled, isEmpty);
      clock.advance(const Duration(minutes: 1));
      phone.set(SettingsSection.player, {...phone.json(SettingsSection.player), 'skipForward': 5});
      phoneSetup = phoneSync.track(phoneSetup).setup;
      clock.advance(const Duration(minutes: 1));
      await syncPhone();
      final sent = SyncRecord.fromPrefs(account.prefs).profile(tvSetup.profileId)!.sections[SettingsSection.player]!;
      expect((sent.value as Map).keys, isNot(contains('playerOptions')));
      expect((sent.value as Map).keys, isNot(contains('internalVolume')));
      expect(phone.json(SettingsSection.player)['playerOptions'], 'libMPV');
    });

    test('what 0.16.0 does not know travels where it does not see it', () async {
      Map<String, dynamic> inRecord() =>
          ((jsonDecode(account.prefs!['profiles']!) as List).single as Map)['sections']['app'] as Map<String, dynamic>;
      tv.set(SettingsSection.app, {
        ...tv.json(SettingsSection.app),
        'posterSize': 0.7,
        'libraryViewType': 'list',
        'episodeViewType': 'row',
        'newerThanThisTest': 1,
      });
      tvSetup = tvSync.track(tvSetup).setup;
      clock.advance(const Duration(minutes: 1));
      await syncTv();
      final beside = {
        'posterSize@tv': 0.7,
        'libraryViewType@tv': 'list',
        'episodeViewType@tv': 'row',
        'newerThanThisTest': 1,
      };
      expect(inRecord()['v'], {'maxConcurrentDownloads': 4});
      expect(inRecord()['x'], beside);

      // An older version writes the profile back without what it cannot see:
      // the TV hands it back, and what the older one sees stays as it was.
      final profiles = jsonDecode(account.prefs!['profiles']!) as List;
      ((profiles.single as Map)['sections']['app'] as Map).remove('x');
      account.prefs!['profiles'] = jsonEncode(profiles);
      clock.advance(const Duration(minutes: 10));
      expect((await syncTv()).pulled, isEmpty);
      expect(tv.json(SettingsSection.app)['posterSize'], 0.7);
      expect(inRecord()['v'], {'maxConcurrentDownloads': 4});
      expect(inRecord()['x'], beside);

      // A device that does not know one of them neither takes it again with
      // every sync nor drops it with a change of its own.
      await syncPhone();
      clock.advance(const Duration(minutes: 1));
      phone.set(SettingsSection.app, {
        ...phone.json(SettingsSection.app)..remove('newerThanThisTest'),
        'maxConcurrentDownloads': 2,
      });
      phoneSetup = phoneSync.track(phoneSetup).setup;
      clock.advance(const Duration(minutes: 1));
      await syncPhone();
      expect(inRecord()['v'], {'maxConcurrentDownloads': 2});
      expect(inRecord()['x'], beside);
      clock.advance(const Duration(minutes: 10));
      final again = await syncPhone();
      expect([again.pulled, again.pushed], everyElement(isEmpty));
    });

    test('a field a version in between put in the value itself stays there', () {
      final section = SyncedSection.fromJson({
        'v': {'themeMode': 'dark', 'episodeViewType@tv': 'row'},
        'at': '2026-12-20T00:00:00.000Z',
        'by': 'TV',
      })!;
      final written = SyncedSection(
        value: {...section.value as Map, 'posterSize@tv': 1.0},
        at: section.at,
        by: 'PC',
        inPlainView: section.inPlainView,
      ).toJson(SettingsSection.app);
      expect(written['v'], {'themeMode': 'dark', 'episodeViewType@tv': 'row'});
      expect(written['x'], {'posterSize@tv': 1.0});
    });

    test('a change says which device made it, by id', () async {
      await syncPhone();
      clock.advance(const Duration(minutes: 1));
      phone.set(SettingsSection.player, {...phone.json(SettingsSection.player), 'skipForward': 5});
      phoneSetup = phoneSync.track(phoneSetup).setup;
      clock.advance(const Duration(minutes: 1));
      await syncPhone();
      final sent = SyncRecord.fromPrefs(account.prefs).profile(tvSetup.profileId)!.sections[SettingsSection.player]!;
      expect(sent.byId, phoneSetup.deviceId);
      expect(sent.byId, isNot(tvSetup.deviceId));
    });

    test('SyncPlay\'s clock correction is not in a profile, even one copied from an old one', () async {
      tv.set(SettingsSection.syncPlay, {'timeOffsetMs': 300, 'pauseOnDisconnect': true});
      final old = SyncRecord.fromPrefs(account.prefs);
      final profile = old.profile(tvSetup.profileId)!;
      account.prefs = old
          .withProfile(
            profile.copyWith(sections: {
              ...profile.sections,
              SettingsSection.syncPlay: SyncedSection(
                value: const {'timeOffsetMs': 300, 'pauseOnDisconnect': true},
                at: clock.now,
                by: 'old',
              ),
            }),
            now: clock.now,
            device: 'old',
          )
          .toPrefs();
      final created = await tvSync.createProfile(tvSetup, name: 'Copy', kind: DeviceKind.tv, deviceName: 'TV',
          copyFromId: tvSetup.profileId);
      final record = created.record!;
      expect(record.profile(created.setup.profileId)!.sections[SettingsSection.syncPlay]!.value, {
        'pauseOnDisconnect': true,
      });
    });

    test('pausing the group when someone leaves travels, the clock correction stays', () async {
      phone.set(SettingsSection.syncPlay, {'timeOffsetMs': -200, 'pauseOnDisconnect': false});
      tv.set(SettingsSection.syncPlay, {'timeOffsetMs': 300, 'pauseOnDisconnect': true});
      await syncTv();
      clock.advance(const Duration(minutes: 1));
      await syncPhone();
      expect(phone.json(SettingsSection.syncPlay), {'timeOffsetMs': -200, 'pauseOnDisconnect': true});
    });

    test('a second phone takes the first one\'s poster and subtitle size, the TV keeps its own', () async {
      tv.set(SettingsSection.app, {...tv.json(SettingsSection.app), 'posterSize': 0.7, 'gridPosterSize': null});
      tv.set(SettingsSection.subtitles, {'outlineSize': 60, 'fontSize': 80});
      phone.set(SettingsSection.app, {...phone.json(SettingsSection.app), 'posterSize': 1.0, 'gridPosterSize': 1.3});
      phone.set(SettingsSection.subtitles, {'outlineSize': 60, 'fontSize': 50});
      await syncTv();
      clock.advance(const Duration(minutes: 1));
      await syncPhone();

      final secondPhone = _Device()
        ..set(SettingsSection.app, {'posterSize': 0.7, 'gridPosterSize': null})
        ..set(SettingsSection.subtitles, {'fontSize': 60});
      final secondPhoneSync =
          SyncEngine(local: secondPhone, remote: account, clock: clock.call, kind: DeviceKind.phone);
      clock.advance(const Duration(minutes: 1));
      await secondPhoneSync.sync(
        secondPhoneSync.follow(const SyncSetup(), tvSetup.profileId!, deviceName: 'Phone 2'),
        deviceKind: DeviceKind.phone,
      );
      expect(secondPhone.json(SettingsSection.app)['posterSize'], 1.0);
      expect(secondPhone.json(SettingsSection.app)['gridPosterSize'], 1.3);
      expect(secondPhone.json(SettingsSection.subtitles)['fontSize'], 50);
      await syncTv();
      expect(tv.json(SettingsSection.app)['posterSize'], 0.7);
      expect(tv.json(SettingsSection.app)['gridPosterSize'], isNull);
      expect(tv.json(SettingsSection.subtitles)['fontSize'], 80);
    });

    test('an update that shares a setting for the first time sends it, and undoes nothing changed elsewhere', () async {
      await syncPhone();
      clock.advance(const Duration(minutes: 1));
      // Changed on the TV while the phone was off.
      tv.set(SettingsSection.app, {...tv.json(SettingsSection.app), 'maxConcurrentDownloads': 7});
      tvSetup = tvSync.track(tvSetup).setup;
      await syncTv();
      clock.advance(const Duration(hours: 1));
      // The phone comes back with a newer version, which stores two more.
      phone.set(SettingsSection.app, {
        ...phone.json(SettingsSection.app),
        'posterSize': 1.2,
        'showMissingSpecials': true,
      });
      final tracked = phoneSync.track(phoneSetup);
      expect(tracked.changed, isFalse, reason: 'nobody changed anything on the phone');
      await syncPhone();
      expect(phone.json(SettingsSection.app)['maxConcurrentDownloads'], 7);
      expect(phone.json(SettingsSection.app)['posterSize'], 1.2);
      expect(phone.json(SettingsSection.app)['showMissingSpecials'], isTrue, reason: 'it fell back to its default');
      final sent = SyncRecord.fromPrefs(account.prefs).profile(tvSetup.profileId)!.sections[SettingsSection.app]!;
      expect(sent.value, containsPair('posterSize@phone', 1.2));
      expect(sent.value, containsPair('showMissingSpecials', true));
      // And that was that.
      clock.advance(const Duration(minutes: 10));
      final again = await syncPhone();
      expect(again.pulled, isEmpty);
      expect(again.pushed, isEmpty);
    });
  });

  test('a device\'s own setup is kept and read back', () {
    final setup = SyncSetup(
      enabled: true,
      profileId: 'p',
      keepOwn: const {SettingsSection.app},
      deviceName: 'Living room TV',
      sections: {
        SettingsSection.player: LocalSection(hash: 'h', changedAt: DateTime.utc(2026), syncedAt: DateTime.utc(2026)),
      },
      answeredSetup: true,
    );
    final back = SyncSetup.fromJson(jsonEncode(setup.toJson()));
    expect(back.keepOwn, {SettingsSection.app});
    expect(back.deviceName, 'Living room TV');
    expect(back.sections[SettingsSection.player]!.syncedAt, DateTime.utc(2026));
    expect(back.answeredSetup, isTrue);
  });
}
