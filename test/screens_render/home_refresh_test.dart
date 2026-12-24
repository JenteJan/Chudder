// What Home asks the server for by itself, minute by minute: seldom while the
// server is heard on the socket, every two minutes with a cast running, and
// the music home only while somebody looks at it.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/dashboard_mode_provider.dart';
import 'package:chudder/providers/websocket/socket_hearing.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/app_in_use.dart';

import 'harness/screen_app.dart';

void main() {
  /// Lets [minutes] pass, the server answering a keep-alive every half minute
  /// where [socket] is given, and says how often Next up was asked for.
  Future<int> pass(ScreenRender r, int minutes, {SocketHearing? socket, String endpoint = 'showsNextUpGet'}) async {
    r.cat.requests.clear();
    for (var i = 0; i < minutes * 2; i++) {
      socket?.heard();
      for (var step = 0; step < 6; step++) {
        await r.tester.pump(const Duration(seconds: 5));
      }
    }
    // One asked for in the last of them is still coming down.
    await r.settle();
    return r.cat.requests.where((request) => request.$1 == endpoint).length;
  }

  Future<void> withHome(WidgetTester tester, Future<void> Function(ScreenRender r, SocketHearing socket) body) async {
    final socket = SocketHearing();
    final r = ScreenRender(tester, look: ButtonLook.values.first, size: ScreenSize.desktop);
    try {
      await r.open('/dashboard', overrides: [socketHearingProvider.overrideWithValue(socket)]);
      await body(r, socket);
    } finally {
      appInUse.value = true;
      await r.close();
    }
    expect(r.problems, isEmpty);
  }

  testWidgets('Home asks every two minutes with a silent socket, every fifteen with one that speaks', (tester) async {
    await withHome(tester, (r, socket) async {
      expect(await pass(r, 10), inInclusiveRange(4, 5), reason: 'connected, and not a word');
      await pass(r, 4, socket: socket);
      expect(await pass(r, 30, socket: socket), 2);
    });
  });

  testWidgets('with a cast running, and after it, Home keeps asking every two minutes', (tester) async {
    await withHome(tester, (r, socket) async {
      await pass(r, 4, socket: socket);
      expect(await pass(r, 10, socket: socket), 0);
      r.container.read(castProvider.notifier).state = const CastState(
        status: CastConnectionStatus.connected,
        connectedDeviceName: 'Living room',
      );
      expect(await pass(r, 10, socket: socket), inInclusiveRange(5, 6), reason: 'the first at once, being due');
      r.container.read(castProvider.notifier).state = const CastState();
      await pass(r, 4, socket: socket);
      expect(await pass(r, 10, socket: socket), 5, reason: 'the television may have been left playing');
    });
  });

  testWidgets('the music home asks only while it is looked at, and catches up once', (tester) async {
    await withHome(tester, (r, socket) async {
      r.container.read(musicDashboardModeProvider.notifier).state = true;
      await r.settle();
      Future<int> asked(int minutes) => pass(r, minutes, socket: socket, endpoint: 'userViewsGet');

      expect(await asked(10), inInclusiveRange(4, 5), reason: 'nothing tells it what was played');

      appInUse.value = false;
      expect(await asked(10), 0, reason: 'behind something else');
      r.cat.requests.clear();
      appInUse.value = true;
      await r.settle();
      expect(r.cat.requests.where((request) => request.$1 == 'userViewsGet'), hasLength(1), reason: 'once on return');

      unawaited(r.router.push(LibrarySearchRoute(parentId: const ['lib-movies'])));
      await r.settle();
      expect(await asked(10), 0, reason: 'behind another page');
      r.cat.requests.clear();
      await r.router.topMostRouter().maybePop();
      await r.settle();
      final atOnce = r.cat.requests.where((request) => request.$1 == 'userViewsGet').length;
      expect(atOnce + await asked(1), 1, reason: 'once when it is shown again');
    });
  });
}
