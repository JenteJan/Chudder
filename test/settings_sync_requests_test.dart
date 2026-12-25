// What signing in for the first time asks of the account's sync record: it is
// one document, and it was fetched four times within seconds.

import 'package:flutter/material.dart' hide ConnectionState;

import 'package:chopper/chopper.dart' as chopper;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_sync.dart';
import 'package:chudder/util/settings_sync/sync_model.dart';

import 'dpad/dpad_walk.dart';

/// The server's side of the document: what is posted is what is read next.
class _Server implements JellyfinOpenApi {
  final reads = <String?>[];
  final posted = <DisplayPreferencesDto>[];
  Map<String, dynamic> prefs = {};

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString();
    final args = invocation.namedArguments;
    if (name.contains('displayPreferencesDisplayPreferencesIdGet')) {
      reads.add(args[#userId] as String?);
      return Future.value(
        chopper.Response(http.Response('', 200), DisplayPreferencesDto(id: 'doc-${args[#userId]}', customPrefs: prefs)),
      );
    }
    if (name.contains('displayPreferencesDisplayPreferencesIdPost')) {
      final body = args[#body] as DisplayPreferencesDto;
      posted.add(body);
      prefs = body.customPrefs!;
      return Future.value(chopper.Response<dynamic>(http.Response('', 204), null));
    }
    return super.noSuchMethod(invocation);
  }
}

class _Api extends JellyApi {
  _Api(this.server);
  final _Server server;
  @override
  JellyService build() => JellyService(ref, server);
}

class _Me extends User {
  @override
  AccountModel? build() => _account('me');

  void become(String id) => state = _account(id);
}

AccountModel _account(String id) =>
    AccountModel(name: id, id: id, avatar: '', lastUsed: DateTime(2026), credentials: CredentialsModel());

class _Online extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.wifi;
}

void main() {
  late _Server server;

  setUp(() => server = _Server());

  test('a record written goes back in the document it was read from, without another look', () async {
    final container = ProviderContainer(
      overrides: [jellyApiProvider.overrideWith(() => _Api(server)), userProvider.overrideWith(_Me.new)],
    );
    addTearDown(container.dispose);
    final service = container.read(jellyApiProvider);

    await service.getSyncRecord();
    expect(await service.setSyncRecord({'a': '1'}), isTrue);
    expect(server.reads, ['me']);
    expect(server.posted.single.id, 'doc-me');
    expect(server.posted.single.customPrefs, {'a': '1'});

    // Another account's record is not put in this one's document.
    (container.read(userProvider.notifier) as _Me).become('other');
    await service.setSyncRecord({'b': '2'});
    expect(server.reads, ['me', 'other']);
    expect(server.posted.last.id, 'doc-other');
  });

  testWidgets('the first sign-in reads the record, and reads back what it wrote', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    server.prefs = SyncRecord(
      profiles: [
        SyncProfile(
          id: 'tv',
          name: 'TV',
          kind: DeviceKind.tv,
          updatedAt: DateTime(2026),
          updatedBy: 'TV',
          sections: const {},
        ),
      ],
    ).toPrefs();

    await pumpDpad(
      tester,
      overrides: [
        jellyApiProvider.overrideWith(() => _Api(server)),
        userProvider.overrideWith(_Me.new),
        connectivityStatusProvider.overrideWith(_Online.new),
        sharedPreferencesProvider.overrideWithValue(preferences),
      ],
      child: const SettingsSyncHost(child: SizedBox()),
    );
    await tester.pumpAndSettle();

    // Asked which profile to join, from what the sync read.
    expect(find.byType(SyncSetupDialog), findsOneWidget);
    expect(server.posted, hasLength(1), reason: 'this device is on the list of devices now');
    expect(server.reads, hasLength(2));
  });
}
