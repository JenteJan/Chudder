// The searches kept for the search field: the newest fifty.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_provider.dart';

import 'dpad/dpad_fakes.dart';

void main() {
  test('the oldest makes room, and one searched again is the newest', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      userProvider.overrideWith(AdminUser.new),
    ]);
    addTearDown(container.dispose);

    final user = container.read(userProvider.notifier);
    for (var i = 0; i < 60; i++) {
      user.addSearchQuery('film $i');
    }
    user.addSearchQuery('film 20');
    final kept = container.read(userProvider)!.searchQueryHistory;
    expect(kept, [for (var i = 10; i < 60; i++) if (i != 20) 'film $i', 'film 20']);
  });
}
