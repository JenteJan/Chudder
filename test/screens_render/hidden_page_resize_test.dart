// What a page out of sight costs while the window is resized: a tab behind
// the one in front, and a page with another one opened over it.
//
// Both are kept, so that going back finds them as they were, and both heard
// every step of a window being dragged: everything in them that reads the
// window's size built again, and a tab behind the others - the tabs sit in an
// IndexedStack - was laid out again at each new size. Now they stand still
// while hidden (HoldWhileHidden) and catch up once shown.
//
// Each case drags the window's corner over 60 frames, in and back out, and
// counts the widgets built and the render boxes laid
// out at new constraints inside the hidden page. Run on its own to see the
// numbers: flutter test test/screens_render/hidden_page_resize_test.dart

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/routes/tab_stack.dart';
import 'package:chudder/screens/dashboard/dashboard_screen.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/screens/library_search/library_search_screen.dart';
import 'package:chudder/widgets/shared/hold_while_hidden.dart';

import 'harness/screen_app.dart';

StackRouter _stack(ScreenRender r, HomeTabs tab) => r.router
    .innerRouterOf<TabsRouter>(HomeRoute.name)!
    .stackRouterOfIndex(tab.index)!;

/// The [type] page's element, offstage or not.
Element _page(Type type) =>
    find.byType(type, skipOffstage: false).evaluate().first;

/// The tab stack [page] is on.
Element _tabOf(Element page) {
  late Element tab;
  page.visitAncestorElements((ancestor) {
    if (ancestor.widget is TabStack) {
      tab = ancestor;
      return false;
    }
    return true;
  });
  return tab;
}

bool _inside(Element element, Element root) {
  if (identical(element, root)) return true;
  var found = false;
  element.visitAncestorElements((ancestor) {
    if (identical(ancestor, root)) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}

List<RenderObject> _renderObjectsUnder(Element root) {
  final found = <RenderObject>[];
  void visit(Element element) {
    if (element is RenderObjectElement) found.add(element.renderObject);
    element.visitChildren(visit);
  }

  visit(root);
  return found;
}

/// The constraints [object] was last laid out at.
// ignore: invalid_use_of_protected_member
Constraints _constraintsOf(RenderObject object) => object.constraints;

class _Cost {
  int hiddenBuilds = 0;
  int hiddenLayouts = 0;
  int allBuilds = 0;
  Duration took = Duration.zero;

  @override
  String toString() =>
      '$hiddenBuilds widgets built and $hiddenLayouts boxes laid out anew in the hidden page; '
      '$allBuilds widgets built in all, ${took.inMilliseconds} ms';
}

/// Drags the window over 60 frames, in to [narrowest] wide and back,
/// counting what is done inside [hidden]. The default stays in the desktop
/// layout; under 600 the app switches to its phone layout, and the page
/// transitions with it, which moves every page into a new parent - each
/// built once again, hidden or not. With [resize] false the same frames go
/// by with the window left as it is: what the page does of its own accord.
Future<_Cost> _drag(
  ScreenRender r,
  Element hidden, {
  int steps = _steps,
  double narrowest = 1000,
  bool resize = true,
}) async {
  final cost = _Cost();
  final previous = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (element, _) {
    cost.allBuilds++;
    if (_inside(element, hidden)) cost.hiddenBuilds++;
  };
  final start = r.tester.view.physicalSize;
  final watch = Stopwatch()..start();
  try {
    var seen = {
      for (final o in _renderObjectsUnder(hidden)) o: _constraintsOf(o),
    };
    for (var i = 1; i <= steps; i++) {
      final t = (i <= steps ~/ 2 ? i : steps - i) / (steps ~/ 2);
      if (resize) {
        r.tester.view.physicalSize = Size(
          start.width - t * (start.width - narrowest),
          start.height - t * 180,
        );
      }
      await r.tester.pump(const Duration(milliseconds: 16));
      final now = {
        for (final o in _renderObjectsUnder(hidden)) o: _constraintsOf(o),
      };
      cost.hiddenLayouts += now.entries
          .where((e) => seen[e.key] != e.value)
          .length;
      seen = now;
    }
  } finally {
    watch.stop();
    cost.took = watch.elapsed;
    debugOnRebuildDirtyWidget = previous;
  }
  r.tester.view.physicalSize = start;
  await r.settle(rounds: 2);
  return cost;
}

const _steps = 60;

/// Drags the window with [hidden] out of sight, and holds what that cost the
/// hidden page to what the same frames cost it with the window left alone.
/// The holding widget itself hears each step, and its box takes each new
/// size: one build and one layout a step, and nothing under them.
Future<void> _measure(ScreenRender r, String what, Element hidden) async {
  final still = await _drag(r, hidden, resize: false);
  final cost = await _drag(r, hidden);
  // ignore: avoid_print
  print('hidden page resize, $what: $cost (window left alone: $still)');
  expect(
    cost.hiddenBuilds - still.hiddenBuilds,
    lessThanOrEqualTo(_steps),
    reason: '$what: $cost',
  );
  expect(cost.hiddenLayouts, lessThanOrEqualTo(_steps), reason: '$what: $cost');
}

void main() {
  renderScreen(
    'hidden page resize: tab behind',
    sizes: const [ScreenSize.desktop],
    (r) async {
      await r.open('/dashboard', layoutFollowsWindow: true);
      final dashboard = _page(DashboardScreen);
      final scroll =
          ((find
                              .descendant(
                                of: find.byType(DashboardScreen),
                                matching: find.byType(Scrollable),
                              )
                              .evaluate()
                              .first
                          as StatefulElement)
                      .state
                  as ScrollableState)
              .position;
      scroll.jumpTo(300);
      await r.settle(rounds: 2);

      showHomeTab(r.router, HomeTabs.search);
      r.tester.binding.scheduleFrame();
      await r.settle();
      await _measure(r, 'the dashboard behind Search', _tabOf(dashboard));

      // Back to it: the same page, where it was left, at the window's size.
      showHomeTab(r.router, HomeTabs.dashboard);
      r.tester.binding.scheduleFrame();
      await r.settle();
      expect(
        identical(_page(DashboardScreen), dashboard),
        isTrue,
        reason: 'the dashboard was built anew',
      );
      expect(scroll.pixels, 300, reason: 'the dashboard lost its place');
      final holds = _renderObjectsUnder(
        _tabOf(dashboard),
      ).whereType<RenderLayoutHold>();
      for (final hold in holds) {
        expect(
          hold.child!.constraints,
          hold.constraints,
          reason: 'the dashboard did not catch up with the window',
        );
      }
    },
  );

  renderScreen(
    'hidden page resize: page covered',
    sizes: const [ScreenSize.desktop],
    (r) async {
      await r.open('/dashboard', layoutFollowsWindow: true);
      final dashboard = _page(DashboardScreen);
      unawaited(
        _stack(r, HomeTabs.dashboard).push(DetailsRoute(id: 'movie-1')),
      );
      await r.settle();
      await _measure(r, 'the dashboard under a film', dashboard);
    },
  );

  // The 21 hour session: the search was typed into and left, and a film
  // opened from the dashboard was being looked at.
  renderScreen(
    'hidden page resize: search behind a film',
    sizes: const [ScreenSize.desktop],
    (r) async {
      await r.open('/search', layoutFollowsWindow: true);
      await r.tester.tap(find.byType(TextField).first);
      await r.tester.enterText(find.byType(TextField).first, 'the');
      await r.settle(rounds: 16);
      await r.tester.sendKeyEvent(LogicalKeyboardKey.escape);
      final search = _tabOf(_page(LibrarySearchScreen));
      showHomeTab(r.router, HomeTabs.dashboard);
      r.tester.binding.scheduleFrame();
      await r.settle();
      unawaited(
        _stack(r, HomeTabs.dashboard).push(DetailsRoute(id: 'movie-1')),
      );
      await r.settle();
      await _measure(r, 'the search behind a film', search);
    },
  );
}
