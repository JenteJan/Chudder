// The accounts kept on this device: one that cannot be read is left out on
// its own and never written away, and signing in again to an account this
// device has keeps what it had for it.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/providers/shared_provider.dart';

const _key = 'loginCredentialsKey';

AccountModel _account(
  String id, {
  String server = 'server',
  String name = 'Name',
  String token = 'token',
  String? localUrl,
  String deviceId = 'device',
}) => AccountModel(
  name: name,
  id: id,
  avatar: 'avatar-$name',
  lastUsed: DateTime.utc(2026, 1, 1),
  credentials: CredentialsModel.internal(
    token: token,
    url: 'https://media.example',
    localUrl: localUrl,
    serverId: server,
    deviceId: deviceId,
  ),
);

void main() {
  late SharedHelper helper;
  late SharedPreferences preferences;

  Future<void> start(List<String> saved) async {
    SharedPreferences.setMockInitialValues({_key: saved});
    preferences = await SharedPreferences.getInstance();
    helper = SharedHelper(sharedPreferences: preferences);
  }

  group('an unreadable account', () {
    const broken = '{"name": 12, "this is": "not an account"';

    test('is left out on its own, and the rest are still there', () async {
      await start([jsonEncode(_account('a')), broken, jsonEncode(_account('b'))]);
      expect(helper.getAccounts().map((account) => account.id), ['a', 'b']);
      expect(helper.hasUnreadableAccounts, isTrue);
    });

    test('is never written away by a save of the others', () async {
      await start([jsonEncode(_account('a')), broken]);
      await helper.saveAccounts([_account('a', name: 'Renamed')]);
      final saved = preferences.getStringList(_key)!;
      expect(saved, contains(broken));
      expect(helper.getAccounts().single.name, 'Renamed');

      await helper.removeAccount(_account('a').copyWith(credentials: CredentialsModel.internal(serverId: 'server')));
      expect(preferences.getStringList(_key), [broken]);
      expect(helper.getAccounts(), isEmpty);
    });

    test('nothing unreadable is nothing kept', () async {
      await start([jsonEncode(_account('a'))]);
      expect(helper.hasUnreadableAccounts, isFalse);
      await helper.saveAccounts([_account('a')]);
      expect(preferences.getStringList(_key), hasLength(1));
    });
  });

  group('signing in again', () {
    test('keeps what this device had, and takes the new token, name and avatar', () async {
      final had = _account('a', localUrl: 'http://192.168.1.5:8096', token: 'old').copyWith(
        localPin: '1234',
        authMethod: Authentication.passcode,
        latestItemsExcludes: const ['library'],
        searchQueryHistory: const ['film'],
      );
      await start([jsonEncode(had), jsonEncode(_account('b'))]);

      final kept = await helper.addAccount(_account('a', name: 'New name', token: 'new', deviceId: 'device2'));

      expect(kept.credentials.token, 'new');
      expect(kept.credentials.deviceId, 'device2');
      expect(kept.name, 'New name');
      expect(kept.avatar, 'avatar-New name');
      expect(kept.credentials.localUrl, 'http://192.168.1.5:8096');
      expect(kept.localPin, '1234');
      expect(kept.authMethod, Authentication.passcode);
      expect(kept.latestItemsExcludes, ['library']);
      expect(kept.searchQueryHistory, ['film']);

      final accounts = helper.getAccounts();
      expect(accounts.map((account) => account.id), ['a', 'b']);
      expect(accounts.first.credentials.token, 'new');
      expect(accounts.first.credentials.localUrl, 'http://192.168.1.5:8096');
    });

    test('a local address given at the login wins over the one kept', () async {
      await start([jsonEncode(_account('a', localUrl: 'http://old.local'))]);
      final kept = await helper.addAccount(_account('a', localUrl: 'http://new.local'));
      expect(kept.credentials.localUrl, 'http://new.local');
    });

    test('the same user on another server is another account', () async {
      await start([jsonEncode(_account('a'))]);
      await helper.addAccount(_account('a', server: 'other'));
      expect(helper.getAccounts(), hasLength(2));
    });
  });
}
