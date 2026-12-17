// Removing something from Continue watching: the resume point cleared on the
// server, then the rows asked for again - and nothing asked for when nothing
// was cleared.

import 'package:flutter/material.dart' hide ConnectionState;

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/dashboard_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/continue_actions.dart';

import 'dpad/dpad_fakes.dart';

class _Online extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.wifi;
}

class _User extends AdminUser {
  _User(this.online);

  final bool online;
  var clears = 0;

  @override
  Future<Response<UserData>?> clearResumePoint(String itemId) async {
    clears++;
    // Offline the real one tells the user and clears nothing.
    if (!online) return null;
    return Response(http.Response('', 200), const UserData());
  }
}

class _Dashboard extends DashboardNotifier {
  _Dashboard(super.ref);

  var refetches = 0;

  @override
  Future<void> refetchContinue() async => refetches++;
}

final _film = MovieModel(
  originalTitle: 'Film',
  premiereDate: DateTime(2019),
  sortName: 'Film',
  status: '',
  name: 'Film',
  id: 'film',
  overview: const OverviewModel(),
  userData: const UserData(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
  canDownload: false,
  canDelete: null,
);

void main() {
  Future<({_User user, _Dashboard dashboard, List<UserData?> changed})> remove(
    WidgetTester tester, {
    required bool online,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final user = _User(online);
    late _Dashboard dashboard;
    final changed = <UserData?>[];
    late BuildContext context;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          connectivityStatusProvider.overrideWith(_Online.new),
          userProvider.overrideWith(() => user),
          dashboardProvider.overrideWith((ref) => dashboard = _Dashboard(ref)),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Consumer(
            builder: (ctx, ref, _) {
              ref.watch(dashboardProvider);
              context = ctx;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    await removeFromContinueWatching(
      context,
      _film,
      onUserDataChanged: changed.add,
    );
    await tester.pump(const Duration(seconds: 1));
    return (user: user, dashboard: dashboard, changed: changed);
  }

  testWidgets(
    'online, the resume point is cleared and the rows are asked for again',
    (tester) async {
      final (:user, :dashboard, :changed) = await remove(tester, online: true);
      expect(user.clears, 1);
      expect(changed, hasLength(1));
      expect(dashboard.refetches, 1);
    },
  );

  testWidgets('offline, nothing was cleared, so nothing is asked for again', (
    tester,
  ) async {
    final (:user, :dashboard, :changed) = await remove(tester, online: false);
    expect(user.clears, 1);
    expect(changed, isEmpty);
    expect(dashboard.refetches, 0);
  });
}
