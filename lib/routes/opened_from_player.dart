import 'package:flutter/widgets.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/item_base_model.dart';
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
  final exit = _playerExits.values.where((exit) => exit.route.isActive).lastOrNull;
  if (exit == null) return false;
  // The player's way out pops the route on top, so what is over it goes
  // first. One already on its way out is past already.
  if (!exit.route.isCurrent) exit.route.navigator?.popUntil((route) => route == exit.route);
  exit.leave();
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
    if (pages.contains(resolver.routeName)) leavePlayerForPage();
    resolver.next(true);
  }
}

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
  Future<void> openFromPlayer(BuildContext context, {WidgetRef? ref, Object? tag}) async {
    final root = ProviderScope.containerOf(context, listen: false).read(routerProvider);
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

  bool _showsThis(RouteData data) {
    final args = data.args;
    return args is DetailsRouteArgs && args.item?.id == id;
  }
}
