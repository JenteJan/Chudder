// A page's first load through [PullToRefresh]: started at once, run once, and
// the spinner only for a load that is still going after a moment.

import 'dart:async';

import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/widgets/shared/pull_to_refresh.dart';

class _Online extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.wifi;

  void go(ConnectionState to) => state = to;

  static int refreshesAsked = 0;

  @override
  void refreshAsked() => refreshesAsked++;
}

/// Pumps frame after frame: an animation only counts from its first frame.
Future<void> _pumpFor(WidgetTester tester, Duration total) async {
  const step = Duration(milliseconds: 10);
  for (var elapsed = Duration.zero; elapsed < total; elapsed += step) {
    await tester.pump(step);
  }
}

Finder get _spinner => find.byType(RefreshProgressIndicator);

void main() {
  late int runs;
  late Duration loadTime;
  late GlobalKey<RefreshIndicatorState> key;

  late SchedulerPhase startedIn;
  late ValueNotifier<bool> visible;

  Future<void> pumpPage(WidgetTester tester, {bool refreshOnStart = true, bool loadWhileBuilding = false}) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          connectivityStatusProvider.overrideWith(_Online.new),
          offlineStateProvider.overrideWith((ref) => ref.watch(connectivityStatusProvider) == ConnectionState.offline),
        ],
        child: MaterialApp(
          home: Scaffold(
            // Stands in for a page pushed over this one, or its tab left.
            body: ValueListenableBuilder<bool>(
              valueListenable: visible,
              builder: (context, visible, _) => TickerMode(
                enabled: visible,
                child: PullToRefresh(
                  refreshKey: key,
                  refreshOnStart: refreshOnStart,
                  onRefresh: () async {
                    runs++;
                    startedIn = SchedulerBinding.instance.schedulerPhase;
                    await Future<void>.delayed(loadTime);
                  },
                  child: (context) => Builder(builder: (context) {
                    // What library search does from didUpdateWidget on web.
                    if (loadWhileBuilding) key.load();
                    return ListView(children: const [SizedBox(height: 40)]);
                  }),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  setUp(() {
    runs = 0;
    loadTime = const Duration(milliseconds: 50);
    key = GlobalKey<RefreshIndicatorState>();
    visible = ValueNotifier(true);
  });

  testWidgets('the first load starts at once, runs once and shows no spinner when it is quick', (tester) async {
    await pumpPage(tester);
    // Not after the indicator's 150ms snap: on the frame the page was built.
    expect(runs, 1);

    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 10));
      expect(_spinner, findsNothing);
    }
    expect(runs, 1);
  });

  testWidgets('a page that is gone leaves no focus node behind', (tester) async {
    await pumpPage(tester);
    await tester.pump(const Duration(seconds: 1));
    final node = tester
        .widget<Focus>(find.descendant(of: find.byType(PullToRefresh), matching: find.byType(Focus)).first)
        .focusNode!;
    await tester.pumpWidget(const SizedBox());
    expect(() => node.addListener(() {}), throwsFlutterError);
  });

  testWidgets('a slow first load brings the spinner down late and still runs once', (tester) async {
    loadTime = const Duration(seconds: 1);
    await pumpPage(tester);
    expect(runs, 1);

    await _pumpFor(tester, kRefreshIndicatorDelay - const Duration(milliseconds: 20));
    expect(_spinner, findsNothing);

    await _pumpFor(tester, const Duration(milliseconds: 300));
    expect(_spinner, findsOneWidget);
    expect(runs, 1, reason: 'the indicator joins the load already running');

    await _pumpFor(tester, const Duration(seconds: 2));
    expect(_spinner, findsNothing);
    expect(runs, 1);
  });

  testWidgets('a load that ends while the spinner is still coming down is not run again', (tester) async {
    // Ends inside the indicator's snap, which starts at the delay.
    loadTime = kRefreshIndicatorDelay + const Duration(milliseconds: 60);
    await pumpPage(tester);

    await _pumpFor(tester, const Duration(seconds: 2));
    expect(runs, 1);
    expect(_spinner, findsNothing);
  });

  testWidgets('a pull and F5 have what still waits for an answer asked for again', (tester) async {
    loadTime = const Duration(seconds: 1);
    await pumpPage(tester, refreshOnStart: false);
    _Online.refreshesAsked = 0;

    await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(_spinner, findsOneWidget);
    expect(_Online.refreshesAsked, 1);

    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    expect(_Online.refreshesAsked, 2, reason: 'also while the indicator is down');
    await _pumpFor(tester, const Duration(seconds: 2));
    expect(runs, 1);
  });

  testWidgets('a show() during the first load joins it', (tester) async {
    loadTime = const Duration(milliseconds: 500);
    await pumpPage(tester);
    await _pumpFor(tester, const Duration(milliseconds: 50));

    unawaited(key.currentState!.show());
    await _pumpFor(tester, const Duration(seconds: 2));
    expect(runs, 1);
  });

  testWidgets('a refresh asked for after the first load runs again', (tester) async {
    await pumpPage(tester);
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(runs, 1);

    unawaited(key.currentState!.show());
    await _pumpFor(tester, const Duration(milliseconds: 120));
    expect(runs, 1, reason: 'a refresh somebody asked for still waits for the snap');
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(runs, 2);
  });

  testWidgets('without refreshOnStart nothing loads until asked, and load() starts one', (tester) async {
    await pumpPage(tester, refreshOnStart: false);
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(runs, 0);

    final loaded = key.load();
    expect(runs, 1);
    await _pumpFor(tester, const Duration(milliseconds: 500));
    await loaded;
    expect(_spinner, findsNothing);

    // And a second load() asked for while one runs joins it.
    loadTime = const Duration(milliseconds: 200);
    final second = key.load();
    final third = key.load();
    expect(identical(second, third), isTrue);
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(runs, 2);
  });

  testWidgets('a load() asked for while the tree builds starts once the frame is done', (tester) async {
    await pumpPage(tester, refreshOnStart: false);
    await pumpPage(tester, refreshOnStart: false, loadWhileBuilding: true);
    expect(runs, 1);
    expect(startedIn, isNot(SchedulerPhase.persistentCallbacks));
    await _pumpFor(tester, const Duration(milliseconds: 500));
  });

  testWidgets('a page covered while its spinner comes down does not hand a later refresh the old load',
      (tester) async {
    loadTime = const Duration(milliseconds: 400);
    await pumpPage(tester);
    // The indicator starts coming down at the delay; the page is covered in
    // the middle of that, and its animation stands still.
    await _pumpFor(tester, kRefreshIndicatorDelay + const Duration(milliseconds: 50));
    visible.value = false;
    await _pumpFor(tester, const Duration(seconds: 2));
    expect(runs, 1);

    // Asked for while covered - a player closing, say - and then shown again.
    unawaited(key.currentState!.show());
    await tester.pump();
    visible.value = true;
    await _pumpFor(tester, const Duration(seconds: 2));
    expect(runs, 2);
    expect(_spinner, findsNothing);
  });

  testWidgets('a slow load on a page out of sight brings no spinner down', (tester) async {
    loadTime = const Duration(seconds: 1);
    visible.value = false;
    await pumpPage(tester);
    await _pumpFor(tester, const Duration(seconds: 2));
    expect(runs, 1);

    visible.value = true;
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(runs, 1);
    expect(_spinner, findsNothing);
  });

  group('the connection drops', () {
    void go(WidgetTester tester, ConnectionState to) =>
        (ProviderScope.containerOf(tester.element(find.byType(PullToRefresh))).read(connectivityStatusProvider.notifier)
                as _Online)
            .go(to);

    /// Whether the spinner was seen in the next [total].
    Future<bool> spins(WidgetTester tester, Duration total) async {
      var seen = false;
      for (var elapsed = Duration.zero; elapsed < total; elapsed += const Duration(milliseconds: 10)) {
        await tester.pump(const Duration(milliseconds: 10));
        seen |= _spinner.evaluate().isNotEmpty;
      }
      return seen;
    }

    testWidgets('and is back while the page is out of sight: refreshed once, without the spinner', (tester) async {
      await pumpPage(tester);
      await _pumpFor(tester, const Duration(milliseconds: 500));
      visible.value = false;
      await _pumpFor(tester, const Duration(milliseconds: 100));
      go(tester, ConnectionState.offline);
      await _pumpFor(tester, const Duration(seconds: 1));
      go(tester, ConnectionState.wifi);
      await _pumpFor(tester, const Duration(seconds: 1));
      expect(runs, 1);

      visible.value = true;
      expect(await spins(tester, const Duration(seconds: 2)), isFalse);
      expect(runs, 2);
    });

    testWidgets('and is still gone when the page is shown: refreshed then, and again once it is back', (tester) async {
      await pumpPage(tester);
      await _pumpFor(tester, const Duration(milliseconds: 500));
      visible.value = false;
      await _pumpFor(tester, const Duration(milliseconds: 100));
      go(tester, ConnectionState.offline);
      await _pumpFor(tester, const Duration(seconds: 1));
      visible.value = true;
      expect(await spins(tester, const Duration(seconds: 4)), isTrue);
      expect(runs, 2);

      visible.value = false;
      await _pumpFor(tester, const Duration(milliseconds: 100));
      go(tester, ConnectionState.wifi);
      await _pumpFor(tester, const Duration(seconds: 1));
      visible.value = true;
      expect(await spins(tester, const Duration(seconds: 2)), isTrue);
      expect(runs, 3);
    });

    testWidgets('while the page is looked at: refreshed for either turn, and seen to be', (tester) async {
      await pumpPage(tester);
      await _pumpFor(tester, const Duration(milliseconds: 500));
      go(tester, ConnectionState.offline);
      expect(await spins(tester, const Duration(seconds: 4)), isTrue);
      expect(runs, 2);
      go(tester, ConnectionState.wifi);
      expect(await spins(tester, const Duration(seconds: 2)), isTrue);
      expect(runs, 3);
    });
  });
}
