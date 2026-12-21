import 'package:auto_route/auto_route.dart';

import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/home_screen.dart';

/// The pages that show one library, or a saved filter on libraries: what the
/// side bar's library entries open.
const Set<String> libraryPageNames = {LibrarySearchRoute.name, LiveTvRoute.name};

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
  _ => null,
};

String? _identityOf(RouteData page) => libraryPageIdentity(page.name, page.args, page.queryParams);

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
  tabs.setActiveIndex(HomeTabs.library.index);
  _showOn(stack, route);
}

void _showOn(StackRouter stack, PageRouteInfo route) {
  final pages = stack.stackData;
  final shown = pages.length > 1 && libraryPageNames.contains(pages[1].name) ? pages[1] : null;
  final wanted = libraryPageIdentity(route.routeName, route.args);
  if (shown != null && _identityOf(shown) == wanted) {
    // Already the one shown: back to it, past anything opened from it.
    if (pages.length > 2) {
      stack.popUntil(
        (page) => page.settings is AutoRoutePage && (page.settings as AutoRoutePage).routeData.matchId == shown.matchId,
      );
    }
    return;
  }
  // In one go, so the navigator sees the old library and the new one swap
  // rather than the tab's page come back between them.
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
