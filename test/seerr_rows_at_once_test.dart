// The Seerr tab's rows do not wait for who the user is; only the one that
// depends on them does.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/providers/seerr_api_provider.dart';
import 'package:chudder/providers/seerr_dashboard_provider.dart';
import 'package:chudder/providers/seerr_service_provider.dart';
import 'package:chudder/providers/seerr_user_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/seerr/seerr_models.dart';

import 'dpad/dpad_fakes.dart';

final _asked = <String>[];

class _Service implements SeerrService {
  Future<List<SeerrDashboardPosterModel>> _row() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = '${invocation.memberName}';
    _asked.add(name);
    if (name.contains('discover')) return _row();
    throw StateError('not answered');
  }
}

class _Api extends SeerrApi {
  @override
  SeerrService build() => _Service();
}

class _Who extends SeerrUser {
  static late Completer<SeerrUserModel?> answer;

  @override
  SeerrUserModel? build() => null;

  @override
  Future<SeerrUserModel?> refreshUser() => answer.future;
}

void main() {
  test('every row but the recently added goes out before the user is known', () async {
    _Who.answer = Completer();
    final container = ProviderContainer(overrides: [
      userProvider.overrideWith(AdminUser.new),
      seerrUserProvider.overrideWith(_Who.new),
      seerrApiProvider.overrideWith(_Api.new),
    ]);
    addTearDown(container.dispose);

    final load = container.read(seerrDashboardProvider.notifier).fetchDashboard();
    await pumpEventQueue();
    expect(_asked.where((name) => name.contains('discover')), hasLength(5));
    expect(_asked.where((name) => name.contains('"media"')), isEmpty);

    // Out of reach: the row is tried all the same, and the load still ends.
    _Who.answer.completeError(StateError('unreachable'));
    await load;
    expect(_asked.where((name) => name.contains('"media"')), hasLength(1));
  });
}
