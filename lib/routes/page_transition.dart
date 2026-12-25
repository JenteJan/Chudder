import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';

import 'package:chudder/routes/auto_router.gr.dart' show LibraryRoute;
import 'package:chudder/routes/library_pages.dart';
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

  if (modal is PageRoute<dynamic> && (_inPlaceWhenOpened[modal] ??= _opensInPlace(modal))) {
    return _inPlaceTransition(
      context,
      modal,
      _arrivalOf[modal] ??= _arrival(modal, animation),
      secondaryAnimation,
      child,
      compact: isCompact,
    );
  }

  // The Library tab's own page, not drawn while a library arrives over it
  // whole (see [libraryPagesArrivingStill]). Always in the same Offstage, on
  // or off, so the page is never moved to a new parent and built again.
  if (modal?.settings case AutoRoutePage(:final routeData) when routeData.name == LibraryRoute.name) {
    child = ValueListenableBuilder<Set<Key>>(
      valueListenable: libraryPagesArrivingStill,
      child: child,
      builder: (context, arriving, page) => Offstage(offstage: arriving.isNotEmpty, child: page),
    );
  }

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

  // Built again for every frame, so nothing here may listen to [animation]
  // for longer than that: a CurvedAnimation does until the page is gone.
  final closing = animation.status == AnimationStatus.reverse;
  return SlideTransition(position: animation.drive(closing ? _slideOut : _slideIn), child: child);
}

final Animatable<Offset> _slide = Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero);
final Animatable<Offset> _slideIn = _slide.chain(CurveTween(curve: Curves.easeOutCubic));
final Animatable<Offset> _slideOut = _slide.chain(CurveTween(curve: Curves.easeInCubic));

/// Whether each page opened in place, as it was when first built. See
/// [_inPlaceTransition].
final Expando<bool> _inPlaceWhenOpened = Expando<bool>('inPlaceWhenOpened');

/// Each in-place page's opening, as [_arrival] made it.
final Expando<Animation<double>> _arrivalOf = Expando<Animation<double>>('arrival');

/// [animation], or for a library arriving whole (see
/// [libraryPagesArrivingStill]) a complete one until its own opening is over:
/// it is on screen from its first frame, and its way back out still plays.
Animation<double> _arrival(PageRoute<dynamic> route, Animation<double> animation) {
  final page = route.settings;
  if (page is! AutoRoutePage || !libraryPageArrivesStill(page.routeData)) return animation;
  final arrival = ProxyAnimation(kAlwaysCompleteAnimation);
  void settled(AnimationStatus status) {
    if (status.isAnimating) return;
    animation.removeStatusListener(settled);
    arrival.parent = animation;
    libraryPageArrived(page.routeData);
  }

  animation.addStatusListener(settled);
  return arrival;
}

bool _opensInPlace(PageRoute<dynamic> route) {
  final page = route.settings;
  return page is AutoRoutePage && pageOpensInPlace(page.routeData);
}

/// A page in place settles to its size as it fades in, and shrinks a little
/// as it fades out again.
final Animatable<double> _inPlaceGrow = Tween<double>(
  begin: 0.97,
  end: 1,
).chain(CurveTween(curve: Curves.easeOutCubic));
final Animatable<double> _inPlaceFade = CurveTween(curve: const Interval(0, 0.7, curve: Curves.easeOut));

/// A page that is another view of the page under it - a library shown from
/// the Library tab's own page (see [opensInPlace]) - opens in place: it fades
/// in where the tab's page is, settling from a little smaller, rather than
/// sliding or zooming in as a page of its own. The bar, the corner buttons
/// and the window stay where they are, and the library's search pill moves
/// from the tab's page into the library's search field (a hero), so going
/// between the two reads as one view changing.
///
/// Motion turned off in the system leaves the fade alone.
Widget _inPlaceTransition(
  BuildContext context,
  PageRoute<dynamic> route,
  Animation<double> animation,
  Animation<double> secondaryAnimation,
  Widget child, {
  required bool compact,
}) {
  final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  Widget page = still ? child : ScaleTransition(scale: animation.drive(_inPlaceGrow), child: child);
  page = FadeTransition(opacity: animation.drive(_inPlaceFade), child: page);
  // What opens over it later opens the way it does over any page.
  if (!compact && (kIsWeb || desktopZoomPlatforms.contains(Theme.of(context).platform))) {
    page = _desktopUnderneath.buildTransitions<dynamic>(
      route,
      context,
      kAlwaysCompleteAnimation,
      secondaryAnimation,
      page,
    );
  }
  return page;
}

/// The desktops a page zooms open on. macOS among them: it took the platform's
/// slide, so every page opened differently on a Mac than on Windows.
const Set<TargetPlatform> desktopZoomPlatforms = {TargetPlatform.windows, TargetPlatform.linux, TargetPlatform.macOS};

/// The zoom a route plays while others open over it and close again.
const _desktopUnderneath = ZoomPageTransitionsBuilder();
