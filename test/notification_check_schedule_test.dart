// On a phone the check for new items is registered at every start of the app.
// The one already planned has to keep its time: replaced, it ran again five
// seconds later, in an engine of its own.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workmanager/workmanager.dart' show Workmanager;
// ignore: depend_on_referenced_packages
import 'package:workmanager_platform_interface/workmanager_platform_interface.dart';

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
}
