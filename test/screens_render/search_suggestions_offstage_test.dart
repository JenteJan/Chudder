// The Search tab's suggestions, left open as the search goes out of sight,
// and the window then resized.
//
// The suggestions are drawn in an overlay (flutter_typeahead's Floater) that
// is never taken down once shown: shut, it is empty, but it still places
// itself - asking where the field is on screen, during the build - whenever
// the window's size changes, with the search page in sight or not. Where a
// box above the field was built anew in that frame - a page transition, as
// the window crossed into the phone layout - the question threw "RenderBox
// was not laid out", and each one went to the crash log. A 21 hour session
// on 0.15.0 logged it through a whole resize. Before the fix, the case with
// the search behind another tab threw here.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/home_screen.dart';

import 'harness/screen_app.dart';

StackRouter _stack(ScreenRender r, HomeTabs tab) => r.router
    .innerRouterOf<TabsRouter>(HomeRoute.name)!
    .stackRouterOfIndex(tab.index)!;

/// Types into the search field until its suggestions are up.
Future<void> _openSuggestions(
  ScreenRender r, {
  bool layoutFollowsWindow = true,
}) async {
  await r.open('/search', layoutFollowsWindow: layoutFollowsWindow);
  await r.tester.tap(find.byType(TextField).first);
  await r.tester.enterText(find.byType(TextField).first, 'the');
  await r.settle(rounds: 16);
  expect(
    find.text('The Lantern Keeper'),
    findsWidgets,
    reason: 'the suggestions are up',
  );
}

/// Drags the window's corner over [steps] frames - wider and narrower, as a
/// hand does - and returns the errors raised on the way, with how long it
/// took.
///
/// [narrowest] is the width the drag reaches halfway: under 600 the app
/// takes its phone layout, and every page's transition is built anew.
Future<({List<String> errors, Duration took})> _resize(
  ScreenRender r, {
  int steps = 60,
  double? narrowest,
}) async {
  final errors = <String>[];
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    final text = details.exceptionAsString().split('\n').first;
    // The suggestions' overlay placing itself through a box not laid out.
    if (text.contains('was not laid out') ||
        '${details.stack}'.contains('floater.dart')) {
      errors.add(text);
    } else {
      // ignore: avoid_print
      print(
        'other error on the way, not this test\'s: $text ${details.informationCollector?.call().take(2).join(' ')}',
      );
    }
  };
  final start = r.tester.view.physicalSize;
  final watch = Stopwatch()..start();
  try {
    for (var i = 1; i <= steps; i++) {
      // Out and back in, so the steps cross the layout's own breakpoints.
      final t = (i <= steps ~/ 2 ? i : steps - i) / (steps ~/ 2);
      final width = narrowest ?? 560;
      r.tester.view.physicalSize = Size(
        start.width - t * (start.width - width),
        start.height - t * 180,
      );
      await r.tester.pump(const Duration(milliseconds: 16));
    }
  } finally {
    watch.stop();
    FlutterError.onError = previous;
    r.tester.view.physicalSize = start;
    await r.tester.pump();
  }
  return (errors: errors, took: watch.elapsed);
}

void _expectQuiet(String what, ({List<String> errors, Duration took}) result) {
  // ignore: avoid_print
  print(
    '$what: ${result.errors.length} errors over 60 resize steps in ${result.took.inMilliseconds} ms'
    '${result.errors.isEmpty ? '' : ' - ${result.errors.first}'}',
  );
  expect(
    result.errors,
    isEmpty,
    reason: '$what: the hidden suggestions placed themselves on a resize',
  );
}

void main() {
  renderScreen(
    'search suggestions under a pushed page',
    sizes: const [ScreenSize.desktop],
    (r) async {
      await _openSuggestions(r);
      // Opened without the suggestions being picked: a poster in the results.
      unawaited(_stack(r, HomeTabs.search).push(DetailsRoute(id: 'movie-0')));
      await r.settle();
      expect(
        _stack(r, HomeTabs.search).topRoute.name,
        DetailsRoute.name,
        reason: 'the item is open',
      );
      _expectQuiet('covered by a pushed page', await _resize(r));
    },
  );

  renderScreen(
    'search suggestions behind another tab',
    sizes: const [ScreenSize.desktop],
    (r) async {
      await _openSuggestions(r);
      showHomeTab(r.router, HomeTabs.dashboard);
      r.tester.binding.scheduleFrame();
      await r.settle();
      _expectQuiet('behind the dashboard', await _resize(r));
      // And a page opened on that tab, as the 21 hour session had it.
      unawaited(
        _stack(r, HomeTabs.dashboard).push(DetailsRoute(id: 'movie-1')),
      );
      await r.settle();
      _expectQuiet('behind a page on the dashboard', await _resize(r));
    },
  );

  renderScreen(
    'search suggestions shut, then covered',
    sizes: const [ScreenSize.desktop],
    (r) async {
      await _openSuggestions(r);
      // Shut by hand first: the overlay they were drawn in stays put.
      await r.tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await r.settle(rounds: 4);
      unawaited(_stack(r, HomeTabs.search).push(DetailsRoute(id: 'movie-0')));
      await r.settle();
      _expectQuiet('shut, then covered', await _resize(r));

      // Back on the search, the field - kept through the type-ahead being
      // swapped for a fresh one - suggests again, and a remote's or a
      // keyboard's down arrow walks the list.
      await r.tester.binding.handlePopRoute();
      await r.settle();
      await r.tester.tap(find.byType(TextField).first);
      await r.tester.enterText(find.byType(TextField).first, 'lantern');
      await r.settle(rounds: 16);
      expect(
        find.text('The Lantern Keeper'),
        findsWidgets,
        reason: 'the field suggests again',
      );
      await r.tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await r.tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await r.settle();
      expect(
        _stack(r, HomeTabs.search).topRoute.name,
        DetailsRoute.name,
        reason: 'Enter opened the suggestion',
      );
    },
  );

  // The page a film plays in, or a page opened from outside the tabs, covers
  // the whole of Home, and the window narrowed under it past the phone width.
  // (Quiet before the fix too; kept as the case the 21 hour session may have
  // been in.)
  renderScreen(
    'search suggestions shut, Home covered',
    sizes: const [ScreenSize.desktop],
    (r) async {
      await _openSuggestions(r, layoutFollowsWindow: true);
      await r.tester.sendKeyEvent(LogicalKeyboardKey.escape);
      showHomeTab(r.router, HomeTabs.dashboard);
      await r.settle();
      unawaited(
        r.router.navigatorKey.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) =>
                const Scaffold(body: Center(child: Text('Over Home'))),
          ),
        ),
      );
      await r.settle();
      expect(find.text('Over Home'), findsOneWidget);
      _expectQuiet(
        'Home covered, window narrowed to a phone',
        await _resize(r, narrowest: 560),
      );
      _expectQuiet(
        'Home covered, the next drag',
        await _resize(r, narrowest: 560),
      );
    },
  );
}
