import 'package:flutter/widgets.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/season_model.dart';
import 'package:chudder/providers/router_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';

/// Pages opened from a player that are still on a stack, by their match id
/// (one of its own for every page pushed).
///
/// Not by the route's key: that is the route's name, the same for every
/// details page, so a key told one page from another not at all.
final Set<LocalKey> _pagesFromPlayer = {};

/// Every stack in [router], hidden tabs' included.
Iterable<StackRouter> _stacks(RoutingController router) sync* {
  if (router is StackRouter) yield router;
  for (final child in router.childControllers) {
    yield* _stacks(child);
  }
}

/// How each full-screen player is left for a page, by the controls showing
/// it: their own way out (their `leavePlayer`) - on a television that stops
/// the film, as Back does there, and elsewhere it goes on in the small player.
final Map<Object, ({Route<dynamic> route, VoidCallback leave})> _playerExits = {};

/// Tells [leavePlayerForPage] how [owner]'s player, the route [context] is
/// in, is left. Again on every change of route; [unbindPlayerExit] when the
/// controls go.
void bindPlayerExit(Object owner, BuildContext context, VoidCallback leave) {
  final route = ModalRoute.of(context);
  if (route == null) return;
  _playerExits[owner] = (route: route, leave: leave);
}

void unbindPlayerExit(Object owner) => _playerExits.remove(owner);

/// The full-screen player that is up, by its controls' way out.
({Route<dynamic> route, VoidCallback leave})? get _activePlayerExit =>
    _playerExits.values.where((exit) => exit.route.isActive).lastOrNull;

/// Takes the full-screen player out of the way of a page about to open, and
/// whatever stands over it - its menu, a panel, an item's sheet in a panel.
///
/// A page pushed while the player was up went on the tab's stack underneath
/// it, out of sight: the player stayed, and on a television the remote was
/// left in a player whose page had moved on. Every way from the player to a
/// page comes through here - [OpenFromPlayer.openFromPlayer] and, for every
/// other push, [LeavePlayerGuard].
///
/// Answers whether there was a player to leave.
bool leavePlayerForPage() {
  final exit = _activePlayerExit;
  if (exit == null) return false;
  // The player's way out pops the route on top, so what is over it goes
  // first. One already on its way out is past already.
  if (!exit.route.isCurrent) exit.route.navigator?.popUntil((route) => route == exit.route);
  exit.leave();
  return true;
}

/// Whether [page] is the details page for [id] opened on [item]. An episode
/// or a season opens its show's page on itself, so the show's page counts
/// only when it was opened on that one; anything else by its id.
bool isSameDetailsPage(DetailsRouteArgs page, {required String id, ItemBaseModel? item}) =>
    page.id == id &&
    switch (item) {
      EpisodeModel(id: final itemId) || SeasonModel(id: final itemId) => page.item?.id == itemId,
      _ => true,
    };

/// With the full-screen player up and a page [isIt] in the tab's stack under
/// it: the pages over that page go, without a transition, and the player is
/// left the way Back leaves it - on a television the film stops and the
/// remote lands back on the page. Answers whether it did.
///
/// "Open show" from an episode started on its show's page used to push a
/// fresh copy of that page over it: a whole show page built and fetched
/// again, its transition on top of the player's, where Back only uncovers
/// the page that is there.
bool backToPageUnderPlayer(StackRouter root, bool Function(DetailsRouteArgs page) isIt) {
  if (_activePlayerExit == null) return false;
  // The tab's stack, under the player: a route of its own on the root
  // navigator, with no page.
  final tab = root.topMostRouter(ignorePagelessRoutes: true);
  if (tab is! StackRouter) return false;
  final pages = tab.stack;
  final at = pages.lastIndexWhere((page) {
    final args = page.routeData.args;
    return args is DetailsRouteArgs && isIt(args);
  });
  if (at < 0) return false;
  final over = {for (final page in pages.skip(at + 1)) page.routeData.matchId};
  if (over.isNotEmpty) tab.removeWhere((data) => over.contains(data.matchId));
  _pagesFromPlayer.removeAll(over);
  leavePlayerForPage();
  return true;
}

/// Leaves the full-screen player for any page pushed while it is up: an
/// item's sheet over the episodes panel, a collection, a person. See
/// [leavePlayerForPage].
class LeavePlayerGuard extends AutoRouteGuard {
  LeavePlayerGuard({required this.pages});

  /// The pages that are browsed to; a lock screen or sign-in leaves the film
  /// where it is.
  final Set<String> pages;

  @override
  void onNavigation(NavigationResolver resolver, StackRouter router) {
    if (!pages.contains(resolver.routeName)) return resolver.next(true);
    // Its page already under the player: back to it, nothing pushed.
    final args = resolver.route.args;
    if (args is DetailsRouteArgs &&
        backToPageUnderPlayer(router.root, (page) => isSameDetailsPage(page, id: args.id, item: args.item))) {
      return resolver.next(false);
    }
    leavePlayerForPage();
    resolver.next(true);
  }
}

/// The item [page] shows, when it is a details page. One opened by its
/// address (a link, the browser's reload) has its id there and no arguments.
/// Only for the page on top: the router writes the newest page's address on
/// every page of the stack.
String? _detailsId(RouteData page) => switch (page.args) {
  DetailsRouteArgs(:final id) => id,
  _ => page.name == DetailsRoute.name ? page.queryParams.optString('id') : null,
};

extension OpenFromPlayer on ItemBaseModel {
  /// [navigateTo], for a page opened from a player: "show details", the title
  /// in the floating bar, a related film, the album or artist under a song.
  ///
  /// Each of those used to push a page of its own, and going back to the
  /// player left it underneath, out of sight, with its backdrop still held on
  /// the graphics card - an image the cache's limit does not count, as it is
  /// in use. An evening of "show details, back to the film" kept them all:
  /// about 8 MB each in a four-hour soak, on top of a fresh window's 0.7 GB.
  ///
  /// Now a page opened from a player takes the place of the last one rather
  /// than stacking on it, and the same item's page, still where it was left,
  /// is simply shown again.
  ///
  /// The full-screen player is left first, the way it is left here: see
  /// [leavePlayerForPage].
  ///
  /// The page already under the player is gone back to, as Back goes there:
  /// "Open show" from an episode started on its show's page. A fresh copy
  /// pushed over it was a whole show page built and fetched again, and its
  /// transition on top of the player's, where Back only uncovers the page
  /// that is there.
  Future<void> openFromPlayer(BuildContext context, {WidgetRef? ref, Object? tag}) async {
    final root = ProviderScope.containerOf(context, listen: false).read(routerProvider);
    if (root != null && backToPageUnderPlayer(root, (page) => _isPageOfThis(page))) return;
    leavePlayerForPage();
    if (root == null) return navigateTo(context, ref: ref, tag: tag);

    var stacks = _stacks(root).toList();
    final before = {
      for (final stack in stacks)
        for (final page in stack.stack) page.routeData.matchId,
    };
    // Pages backed out of by hand are gone already.
    _pagesFromPlayer.retainAll(before);

    final top = root.topMostRouter();
    final topPage = top is StackRouter ? top.stack.lastOrNull : null;
    if (topPage != null && _pagesFromPlayer.contains(topPage.routeData.matchId) && _showsThis(topPage.routeData)) return;

    for (final stack in stacks) {
      stack.removeWhere((data) => _pagesFromPlayer.contains(data.matchId));
    }
    _pagesFromPlayer.clear();

    await navigateTo(context, ref: ref, tag: tag);

    // The push goes through the router's guards, so the page can arrive a
    // frame or two later.
    for (var frame = 0; frame < 10; frame++) {
      await WidgetsBinding.instance.endOfFrame;
      stacks = _stacks(root).toList();
      final added = [
        for (final stack in stacks)
          for (final page in stack.stack)
            if (!before.contains(page.routeData.matchId)) page.routeData.matchId,
      ];
      if (added.isNotEmpty) {
        _pagesFromPlayer.addAll(added);
        return;
      }
    }
  }

  /// [openFromPlayer] for the title of what plays: its page, unless that is
  /// what the player already stands on. A show's page counts for each of its
  /// episodes, on whichever it was opened: they are all on it.
  Future<void> openPlayingPage(BuildContext context) async {
    final root = ProviderScope.containerOf(context, listen: false).read(routerProvider);
    final tab = root?.topMostRouter(ignorePagelessRoutes: true);
    final page = tab is StackRouter ? tab.stack.lastOrNull?.routeData : null;
    if (page != null && _detailsId(page) == _pageId && leavePlayerForPage()) return;
    return openFromPlayer(context);
  }

  /// The id of the page [navigateTo] opens: an episode's or a season's is
  /// its show's.
  String get _pageId => switch (this) {
    EpisodeModel(:final parentId) => parentId ?? id,
    SeasonModel(:final showId) => showId,
    _ => id,
  };

  /// Whether [page] is the page [navigateTo] opens for this item.
  bool _isPageOfThis(DetailsRouteArgs page) => isSameDetailsPage(
    page,
    id: _pageId,
    item: this,
  );

  bool _showsThis(RouteData data) {
    final args = data.args;
    return args is DetailsRouteArgs && args.item?.id == id;
  }
}
