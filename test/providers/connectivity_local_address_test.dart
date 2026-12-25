import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/user_provider.dart';

const _internet = 'https://jellyfin.example';
const _local = 'http://192.168.1.10:8096';

class _Me extends User {
  @override
  AccountModel? build() => AccountModel(
        name: 'me',
        id: 'me',
        avatar: '',
        lastUsed: DateTime(2026),
        credentials: CredentialsModel(url: _internet, localUrl: _local, serverId: 'home'),
      );
}

/// An account with an address of its own for at home: which of the two the
/// app talks to when the first answer of the local one is lost.
void main() {
  late StreamController<List<ConnectivityResult>> osEvents;
  late bool localAnswers;
  late int asked;

  setUp(() {
    osEvents = StreamController<List<ConnectivityResult>>.broadcast();
    localAnswers = true;
    asked = 0;
    ConnectivityStatus.readOsConnectivity = () async => [ConnectivityResult.wifi];
    ConnectivityStatus.osConnectivityEvents = () => osEvents.stream;
    ConnectivityStatus.probeServer = (_) async => true;
    ConnectivityStatus.recycleConnections = () {};
    ConnectivityStatus.retireConnections = () {};
    ConnectivityStatus.askLocalServer = (url) async {
      expectSync(url, _local);
      asked++;
      return localAnswers ? const PublicSystemInfo(id: 'home') : null;
    };
  });

  tearDown(() {
    ConnectivityStatus.askLocalServer = fetchSystemInfoDynamic;
    return osEvents.close();
  });

  Future<ProviderContainer> start(WidgetTester tester) async {
    final container = ProviderContainer(overrides: [userProvider.overrideWith(_Me.new)]);
    container.listen(connectivityStatusProvider, (_, _) {});
    container.listen(serverUrlProvider, (_, _) {});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    return container;
  }

  Future<void> finish(WidgetTester tester, ProviderContainer container) async {
    container.dispose();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('one lost answer after a change of network does not leave the app on the internet address', (
    tester,
  ) async {
    final container = await start(tester);
    expect(container.read(serverUrlProvider), _local);

    localAnswers = false;
    osEvents.add([ConnectivityResult.none]);
    await tester.pump();
    osEvents.add([ConnectivityResult.wifi]);
    await tester.pump();
    expect(container.read(serverUrlProvider), _internet);

    localAnswers = true;
    await tester.pump(const Duration(seconds: 2));
    expect(container.read(serverUrlProvider), _local);

    // Found: nothing more is asked.
    final before = asked;
    await tester.pump(const Duration(seconds: 20));
    expect(asked, before);
    await finish(tester, container);
  });

  testWidgets('away from home it is asked twice more, not for ever', (tester) async {
    localAnswers = false;
    final container = await start(tester);
    expect(asked, 1);
    await tester.pump(const Duration(seconds: 60));
    expect(asked, 3);
    expect(container.read(serverUrlProvider), _internet);
    await finish(tester, container);
  });

  testWidgets('coming back to the app asks again on the internet address, and leaves the local one be', (
    tester,
  ) async {
    localAnswers = false;
    final container = await start(tester);
    await tester.pump(const Duration(seconds: 10));
    final notifier = container.read(connectivityStatusProvider.notifier);

    localAnswers = true;
    notifier.onBackgrounded();
    notifier.onResumed();
    await tester.pump();
    expect(container.read(serverUrlProvider), _local);

    final before = asked;
    localAnswers = false;
    notifier.onBackgrounded();
    notifier.onResumed();
    await tester.pump(const Duration(seconds: 10));
    expect(asked, before);
    expect(container.read(serverUrlProvider), _local);
    await finish(tester, container);
  });
}
