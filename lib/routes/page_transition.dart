import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';

import 'package:chudder/routes/zoom_opening.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/shared/hold_while_hidden.dart';

/// How long a page takes to open and to close: Material's own page duration,
/// so the desktop transition is the one it always was rather than the same
/// animation at a different speed.
const Duration appPageDuration = Duration(milliseconds: 300);

/// The route type of every page the router opens. See [appPageTransition].
RouteType get appRouteType => RouteType.custom(
  transitionsBuilder: appPageTransition,
  duration: appPageDuration,
  reverseDuration: appPageDuration,
);

/// A page opened outside the router - a person's page from a cast list - with
/// the same transition as every page the router opens.
///
/// A [MaterialPageRoute] here took the platform's own transition instead: a
/// slide on a Mac, a zoom on Windows, for a page that opens with the zoom
/// everywhere else.
class AppPageRoute<T> extends PageRouteBuilder<T> {
  AppPageRoute({required WidgetBuilder builder, super.settings})
    : super(
        pageBuilder: (context, _, _) => builder(context),
        transitionsBuilder: appPageTransition,
        transitionDuration: appPageDuration,
        reverseTransitionDuration: appPageDuration,
      );
}

/// Whether each page took the phone's transition, as it was when first built.
/// See [appPageTransition].
final Expando<bool> _compactWhenOpened = Expando<bool>('compactWhenOpened');

/// The one page transition of the app: a wipe in from the right on a small
/// screen, and a zoom on a larger one - the same zoom on every desktop, a Mac
/// included, so a page opens the same way wherever the app runs. Android and
/// iOS keep their own transition at the larger sizes (a television, a
/// tablet).
///
/// A page sliding in reads well where a page fills the window and there is a
/// clear back; on a desktop window, where the page is one panel among several,
/// it looked like the whole app had been shoved sideways.
Widget appPageTransition(
  BuildContext context,
  Animation<double> animation,
  Animation<double> secondaryAnimation,
  Widget child,
) {
  // A page under an opaque one is not drawn, but it heard every step of a
  // window being resized; held, it catches up when it is uncovered.
  child = HoldWhileHidden.route(context, child);
  // Asked of the layout when it is there, and measured directly when it is not
  // - a route can be built before anything has told it how big the window is,
  // and 600 is where [AdaptiveLayout] draws the same line.
  final viewSize = AdaptiveLayout.maybeOf(context)?.data.viewSize;
  final compactNow = viewSize == ViewSize.phone || (viewSize == null && MediaQuery.sizeOf(context).width < 600);
  // Decided once per page, when it is first built, and kept. The two kinds of
  // transition are different widgets round the page, so switching kind as the
  // window crosses 600 moved every page into a new parent - Home with every
  // tab opened in it - and a moved subtree builds again everything in it that
  // reads anything inherited: ~11,000 widgets in one frame with all tabs
  // opened, the worst stutter of a resize.
  final modal = ModalRoute.of(context);
  final isCompact = modal == null ? compactNow : (_compactWhenOpened[modal] ??= compactNow);

  if (!isCompact) {
    final route = modal;
    // Always a page route in practice; without one there is no transition to
    // hand back to the platform, so the page simply arrives.
    if (route is! PageRoute<dynamic>) return child;
    final platform = Theme.of(context).platform;
    if (kIsWeb) {
      // Flutter's zoom, which draws live on the web: no pictures there.
      return _desktopUnderneath.buildTransitions<dynamic>(route, context, animation, secondaryAnimation, child);
    }
    if (desktopZoomPlatforms.contains(platform)) {
      // The zoom, but with the picture of a page being opened taken again as
      // the page fills in. By default the zoom paints the page coming in from
      // a picture taken on its first frame and keeps showing that picture for
      // the whole 300 ms, so the backdrop, the rows and anything that arrives
      // in the meantime all appear at once when it ends. See [ZoomOpening].
      //
      // Only the opening is its own. The zoom is two in one: this route's
      // animation (opening, and closing when it is popped) and the one it
      // plays underneath the routes above it. The second stays Flutter's, on
      // a single picture: a page you come back to is already loaded, and
      // drawing a whole dashboard live for every frame of the way back cost
      // the frame rate.
      return ZoomOpening(
        animation: animation,
        child: _desktopUnderneath.buildTransitions<dynamic>(
          route,
          context,
          kAlwaysCompleteAnimation,
          secondaryAnimation,
          child,
        ),
      );
    }
    return Theme.of(
      context,
    ).pageTransitionsTheme.buildTransitions<dynamic>(route, context, animation, secondaryAnimation, child);
  }

  return SlideTransition(
    position: Tween<Offset>(
      begin: const Offset(1, 0),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic)),
    child: child,
  );
}

/// The desktops a page zooms open on. macOS among them: it took the platform's
/// slide, so every page opened differently on a Mac than on Windows.
const Set<TargetPlatform> desktopZoomPlatforms = {TargetPlatform.windows, TargetPlatform.linux, TargetPlatform.macOS};

/// The zoom a route plays while others open over it and close again.
const _desktopUnderneath = ZoomPageTransitionsBuilder();
