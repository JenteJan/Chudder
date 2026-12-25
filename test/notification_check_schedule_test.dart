// On a phone the check for new items is registered at every start of the app.
// The one already planned has to keep its time: replaced, it ran again five
// seconds later, in an engine of its own.

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart' show Workmanager;
// ignore: depend_on_referenced_packages
import 'package:workmanager_platform_interface/workmanager_platform_interface.dart';

import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/update_notifications_provider.dart';

class _FakeWorkmanager extends WorkmanagerPlatform {
  final registered = <({Duration? frequency, ExistingPeriodicWorkPolicy? policy})>[];

  @override
  Future<void> registerPeriodicTask(
    String uniqueName,
    String taskName, {
    Duration? frequency,
    Duration? flexInterval,
    Map<String, dynamic>? inputData,
    Duration? initialDelay,
    Constraints? constraints,
    ExistingPeriodicWorkPolicy? existingWorkPolicy,
    BackoffPolicy? backoffPolicy,
    Duration? backoffPolicyDelay,
    String? tag,
    ForegroundServiceConfig? foregroundServiceConfig,
  }) async =>
      registered.add((frequency: frequency, policy: existingWorkPolicy));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('a start updates the planned check instead of starting it over', () async {
    // Made first: on a Mac it puts the platform's own in place.
    Workmanager();
    final fake = _FakeWorkmanager();
    WorkmanagerPlatform.instance = fake;
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await container.read(updateNotificationsProvider).scheduleCheck(const Duration(hours: 3));

    expect(fake.registered.single.policy, ExistingPeriodicWorkPolicy.update);
    expect(fake.registered.single.frequency, const Duration(hours: 3));
  });

  test('on a desktop the first check waits once however often it is planned, and not at all once off', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWithValue(prefs)]);
    addTearDown(container.dispose);
    final account = AccountModel(
      name: 'one',
      id: 'one',
      avatar: '',
      lastUsed: DateTime(2026),
      credentials: CredentialsModel(url: 'http://localhost'),
      updateNotificationsEnabled: true,
    );
    final shared = container.read(sharedUtilityProvider);
    await shared.saveAccounts([account]);

    fakeAsync((async) {
      final notifications = container.read(updateNotificationsProvider);
      for (var i = 0; i < 3; i++) {
        notifications.registerBackgroundTask();
        async.elapse(const Duration(seconds: 1));
      }
      expect((async.nonPeriodicTimerCount, async.periodicTimerCount), (1, 1));
    });

    await shared.saveAccounts([account.copyWith(updateNotificationsEnabled: false)]);
    fakeAsync((async) {
      final notifications = container.read(updateNotificationsProvider);
      notifications.registerBackgroundTask();
      async.elapse(const Duration(seconds: 1));
      expect((async.nonPeriodicTimerCount, async.periodicTimerCount), (0, 0));
    });
  });
}
