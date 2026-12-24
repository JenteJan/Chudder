// The Seerr tab builds its rows as they come into view - all seven used to be
// built and have their pictures fetched on the first frame - and a remote still
// reaches the last of them. Its request dialog refreshes the page only when a
// request was sent.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/api_result.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/providers/connectivity_provider.dart' as net;
import 'package:chudder/providers/seerr/seerr_request_provider.dart';
import 'package:chudder/providers/seerr_dashboard_provider.dart';
import 'package:chudder/providers/seerr_user_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/seerr/widgets/seerr_request_popup.dart';
import 'package:chudder/seerr/seerr_models.dart';
import 'package:chudder/widgets/shared/filled_button_await.dart';
import 'package:chudder/widgets/shared/pull_to_refresh.dart';

import '../screens_render/harness/screen_app.dart';
import 'dpad_fakes.dart';
import 'dpad_walk.dart';

const _keys = [
  'seerr-recently-added',
  'seerr-recent-requests',
  'seerr-trending',
  'seerr-popular-movies',
  'seerr-popular-series',
  'seerr-expected-movies',
  'seerr-expected-series',
];

SeerrDashboardPosterModel _poster(String key, int i) => SeerrDashboardPosterModel(
      id: '$key-$i',
      type: SeerrMediaType.movie,
      tmdbId: 1000 + i,
      title: '$key $i',
      overview: '',
      images: ImagesData(),
      mediaStatus: SeerrMediaStatus.unknown,
      jellyfinItemId: null,
    );

class _Rows extends SeerrDashboard {
  static List<SeerrDashboardPosterModel> _row(String key) => [for (var i = 0; i < 10; i++) _poster(key, i)];

  @override
  SeerrDashboardModel build() => SeerrDashboardModel(
        recentlyAdded: _row('added'),
        recentRequests: _row('requests'),
        trending: _row('trending'),
        popularMovies: _row('movies'),
        popularSeries: _row('series'),
        expectedMovies: _row('soon'),
        expectedSeries: _row('soon-series'),
      );

  @override
  Future<void> fetchDashboard() async {}
}

class _Admin extends SeerrUser {
  @override
  SeerrUserModel? build() => const SeerrUserModel(id: 1, permissions: 2);
}

/// The row the selection is in.
String? _row() {
  String? row;
  FocusManager.instance.primaryFocus?.context?.visitAncestorElements((element) {
    final key = element.widget.key;
    if (key is ValueKey<String> && _keys.contains(key.value)) row = key.value;
    return row == null;
  });
  return row;
}

class _Online extends net.ConnectivityStatus {
  @override
  net.ConnectionState build() => net.ConnectionState.wifi;
}

/// A dialog with everything in, whose request goes nowhere.
class _Request extends SeerrRequest {
  @override
  SeerrRequestModel build() =>
      SeerrRequestModel(poster: _poster('film', 1), currentUser: const SeerrUserModel(id: 1, permissions: 32));

  @override
  Future<void> initialize(SeerrDashboardPosterModel poster) async {}

  @override
  Future<ApiResult<SeerrMediaRequest?>?> submitRequest() async => null;
}

void main() {
  renderScreen('seerr rows dpad', sizes: const [ScreenSize.tvSmall], (r) async {
    await r.open(
      '/seerr',
      seerr: true,
      overrides: [
        seerrDashboardProvider.overrideWith(_Rows.new),
        seerrUserProvider.overrideWith(_Admin.new),
      ],
    );
    expect(find.byKey(ValueKey(_keys.first)), findsWidgets);
    expect(
      find.byKey(ValueKey(_keys.last), skipOffstage: false),
      findsNothing,
      reason: 'a row screens down is not built yet',
    );

    focusNodeIn(find.byKey(ValueKey(_keys.first)).first).requestFocus();
    await r.settle(rounds: 2);
    final rows = <String?>[_row()];
    for (var i = 0; i < 20 && rows.last != _keys.last; i++) {
      await press(r, LogicalKeyboardKey.arrowDown);
      final row = _row();
      if (row != rows.last) rows.add(row);
    }
    expect(rows, _keys, reason: 'down goes through every row in turn');

    final back = <String?>[_row()];
    for (var i = 0; i < 20 && back.last != _keys.first; i++) {
      await press(r, LogicalKeyboardKey.arrowUp);
      final row = _row();
      if (row != back.last) back.add(row);
    }
    expect(back, _keys.reversed, reason: 'and up comes back the same way');
  });

  for (final send in const [false, true]) {
    testWidgets('the page is ${send ? '' : 'not '}refreshed after a dialog that sent ${send ? 'a' : 'no'} request',
        (tester) async {
      var refreshed = 0;
      late BuildContext page;
      await pumpDpad(
        tester,
        overrides: [
          userProvider.overrideWith(AdminUser.new),
          net.connectivityStatusProvider.overrideWith(_Online.new),
          seerrRequestProvider.overrideWith(_Request.new),
        ],
        child: PullToRefresh(
          refreshOnStart: false,
          onRefresh: () async => refreshed++,
          child: (context) {
            page = context;
            return ListView();
          },
        ),
      );
      final closed = openSeerrRequestPopup(page, _poster('film', 1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(SeerrRequestPopup), findsOneWidget);
      if (send) {
        tester.widget<FilledButtonAwait>(find.byType(FilledButtonAwait)).onPressed!();
      } else {
        Navigator.of(tester.element(find.byType(SeerrRequestPopup))).pop();
      }
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await closed;
      expect(find.byType(SeerrRequestPopup), findsNothing);
      expect(refreshed, send ? 1 : 0);
    });
  }
}
