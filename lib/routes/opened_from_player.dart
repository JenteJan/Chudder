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
  Future<void> openFromPlayer(BuildContext context, {WidgetRef? ref, Object? tag}) async {
    final root = ProviderScope.containerOf(context, listen: false).read(routerProvider);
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
