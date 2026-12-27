import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:auto_route/auto_route.dart';

import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/routes/page_transition.dart' show appPageDuration;
import 'package:chudder/screens/home_screen.dart';

/// The pages that show one library, a saved filter on libraries or a label:
/// what the bar's entries under its tabs open.
const Set<String> libraryPageNames = {LibrarySearchRoute.name, LiveTvRoute.name, LabelRoute.name};

/// Which library a library page shows, to tell one from another: its
/// libraries (with a saved filter's key among them), or Live TV's view.
/// Null for any other page.
String? libraryPageIdentity(String name, Object? args, [Parameters? query]) => switch (name) {
  LibrarySearchRoute.name => switch (args) {
    LibrarySearchRouteArgs(:final parentId) => 'library:${(parentId ?? const []).join(',')}',
    // Opened from an address (the web), with no arguments made in the app.
    _ => 'library:${(query?.optList('parentId') ?? const []).join(',')}',
  },
  LiveTvRoute.name => 'live-tv:${args is LiveTvRouteArgs ? args.viewId : query?.optString('viewId') ?? ''}',
  LabelRoute.name => switch (args) {
    LabelRouteArgs(:final labelId) => 'label:$labelId',
    _ => null,
  },
  _ => null,
};

String? _identityOf(RouteData page) => libraryPageIdentity(page.name, page.args, page.queryParams);

/// Whether [page] was opened on a part of its library - its favourites or one
/// genre, from a row's name on the Library tab - rather than from the bar:
/// the library's own entry shows the whole of it, not that part.
bool _opensOnPart(RouteData page) => switch (page.args) {
  LibrarySearchRouteArgs(key: null, :final favourites, :final genres) =>
    favourites != null || (genres?.containsValue(true) ?? false),
  _ => false,
};

/// Opens [route], a library page from one of the bar's library entries, on the
/// Library tab: the one place that decides where a library opens.
///
/// The Library tab is where the libraries are, so a library picked from the
/// bar is shown there, whichever tab was on screen. It used to open on that
/// tab - Collections on top of the dashboard - and the dashboard was then the
/// collection until it was pressed twice.
///
/// One library at a time: the tab holds its own page and the library shown
/// from it. Another library takes the place of the one shown, with whatever
/// was opened from it; the library already shown is gone back to.
void showLibraryPage(StackRouter root, PageRouteInfo route) {
  route = _keyedByLibrary(route);
  final tabs = root.innerRouterOf<TabsRouter>(HomeRoute.name);
  if (tabs == null) {
    root.navigate(
      HomeRoute(
        children: [
          PageRouteInfo(HomeTabs.library.stackName, initialChildren: [const LibraryRoute(), route]),
        ],
      ),
    );
    return;
  }
  if (root.current.name != HomeRoute.name) root.popUntilRouteWithName(HomeRoute.name);
  final stack = tabs.stackRouterOfIndex(HomeTabs.library.index);
  if (stack == null) {
    // The tab is built the first time it shows, and its stack with it: the
    // stack starts out holding its own page and the library.
    tabs.navigate(PageRouteInfo(HomeTabs.library.stackName, initialChildren: [const LibraryRoute(), route]));
    return;
  }
  // Opened in place, with its fade, only over the tab's own page on screen.
  // From anywhere else - another tab, a page opened from a library - the tab's
  // page was seen for the length of that fade on the way to the library.
  final overviewShown = tabs.activeIndex == HomeTabs.library.index && stack.stackData.length == 1;
  _showOn(stack, route, still: !overviewShown);
  tabs.setActiveIndex(HomeTabs.library.index);
}

/// The keys of the library pages arriving on the Library tab whole, with no
/// opening of their own and the tab's own page not drawn under them (see
/// [libraryPageArrivesStill]): shown from another tab, the tab's page came up
/// first and the library faded in over it.
final ValueNotifier<Set<Key>> libraryPagesArrivingStill = ValueNotifier(const {});

Key? _pageKeyOf(Object? args) => switch (args) {
  LibrarySearchRouteArgs(:final key) => key,
  LiveTvRouteArgs(:final key) => key,
  LabelRouteArgs(:final key) => key,
  _ => null,
};

/// Whether the library page [data] holds is arriving whole: see
/// [libraryPagesArrivingStill]. Asked by the page's transition.
bool libraryPageArrivesStill(RouteData data) {
  final key = _pageKeyOf(data.args);
  return key != null && libraryPagesArrivingStill.value.contains(key);
}

/// Done arriving: the page is there, and its opening - had it played - over.
void libraryPageArrived(RouteData data) {
  final key = _pageKeyOf(data.args);
  if (key == null || !libraryPagesArrivingStill.value.contains(key)) return;
  libraryPagesArrivingStill.value = {...libraryPagesArrivingStill.value}..remove(key);
}

void _markArrivingStill(PageRouteInfo route) {
  final key = _pageKeyOf(route.args);
  if (key == null) return;
  libraryPagesArrivingStill.value = {...libraryPagesArrivingStill.value, key};
  // However the page's opening ends - or if it never plays, replaced before
  // its first frame - the tab's own page is not left undrawn.
  Timer(appPageDuration * 2, () {
    if (!libraryPagesArrivingStill.value.contains(key)) return;
    libraryPagesArrivingStill.value = {...libraryPagesArrivingStill.value}..remove(key);
  });
}

/// [route] with its page keyed by the library it shows.
///
/// Another library takes the shown one's place in one go (see [_showOn]),
/// and the navigator, seeing a page of the same kind in the same place,
/// updates the old one rather than building a new one: the library page kept
/// its state - the first library's search, filters and chips - under the
/// second library's arguments, and the grid stayed on the library the tab was
/// first opened on. Keyed by its library, the page is built anew for another.
PageRouteInfo _keyedByLibrary(PageRouteInfo route) {
  final identity = libraryPageIdentity(route.routeName, route.args);
  if (identity == null) return route;
  final key = ValueKey('library-page:$identity');
  return switch (route.args) {
    final LibrarySearchRouteArgs args when args.key == null => LibrarySearchRoute(
      query: args.query,
      parentId: args.parentId,
      favourites: args.favourites,
      sortOrder: args.sortOrder,
      sortingOptions: args.sortingOptions,
      types: args.types,
      genres: args.genres,
      studios: args.studios,
      itemFilters: args.itemFilters,
      tags: args.tags,
      years: args.years,
      recursive: args.recursive,
      isDefault: args.isDefault,
      pickFor: args.pickFor,
      focusSearch: args.focusSearch,
      key: key,
      children: route.initialChildren,
    ),
    final LiveTvRouteArgs args when args.key == null => LiveTvRoute(
      viewId: args.viewId,
      key: key,
      children: route.initialChildren,
    ),
    final LabelRouteArgs args when args.key == null => LabelRoute(
      labelId: args.labelId,
      key: key,
      children: route.initialChildren,
    ),
    _ => route,
  };
}

void _showOn(StackRouter stack, PageRouteInfo route, {bool still = false}) {
  final pages = stack.stackData;
  final shown = pages.length > 1 && libraryPageNames.contains(pages[1].name) ? pages[1] : null;
  final wanted = libraryPageIdentity(route.routeName, route.args);
  if (shown != null && _identityOf(shown) == wanted && !_opensOnPart(shown)) {
    // Already the one shown: back to it, past anything opened from it -
    // whatever the stack counts, as a person's page is not on it.
    stack.popUntil(
      (page) => page.settings is AutoRoutePage && (page.settings as AutoRoutePage).routeData.matchId == shown.matchId,
    );
    return;
  }
  // In one go, so the navigator sees the old library and the new one swap
  // rather than the tab's page come back between them.
  // A library page in the place of another is the same page told so, with
  // nothing to open; anything else opens, and [still] whole.
  if (still && (shown == null || shown.name != route.routeName)) _markArrivingStill(route);
  stack.removeWhere((page) => page.matchId != pages.first.matchId, notify: false);
  stack.push(route);
}

/// Whether [page] is another view of the page right under it, [below]: a
/// library shown from the Library tab's own page. Such a page opens in place
/// (see `appPageTransition`): the tab's page and its library are one place.
bool opensInPlace(RouteData page, RouteData below) =>
    below.name == LibraryRoute.name && libraryPageNames.contains(page.name);

/// [opensInPlace] for the page [data] holds, looked up on its own stack.
bool pageOpensInPlace(RouteData data) {
  final router = data.router;
  if (router is! StackRouter) return false;
  final pages = router.stackData;
  final index = pages.indexWhere((page) => page.matchId == data.matchId);
  return index > 0 && opensInPlace(data, pages[index - 1]);
}

/// The Library tab's stack, while that tab is the one on screen; null
/// otherwise.
StackRouter? shownLibraryTabStack(StackRouter router) {
  final root = router.root;
  if (root.current.name != HomeRoute.name) return null;
  final tabs = root.innerRouterOf<TabsRouter>(HomeRoute.name);
  if (tabs == null || tabs.activeIndex != HomeTabs.library.index) return null;
  return tabs.stackRouterOfIndex(HomeTabs.library.index);
}

/// The entry of the bar (see `BarKeys`) whose library or label is open on the
/// Library tab, that tab being on screen; null when none is.
String? shownBarPage(StackRouter router) {
  final pages = shownLibraryTabStack(router)?.stackData ?? const <RouteData>[];
  final identity = pages.length > 1 ? _identityOf(pages[1]) : null;
  if (identity == null || _opensOnPart(pages[1])) return null;
  final colon = identity.indexOf(':');
  final id = identity.substring(colon + 1);
  return identity.startsWith('label:') ? '${BarKeys.label}$id' : '${BarKeys.library}$id';
}
