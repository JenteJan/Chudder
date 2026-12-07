import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter/services.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/widgets/shared/size_select.dart';
import 'package:chudder/widgets/shared/adjusted_media_query.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/providers/dashboard_mode_provider.dart';
import 'package:chudder/providers/dashboard_provider.dart';
import 'package:chudder/providers/navigation_history_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/providers/window_title_provider.dart';
import 'package:chudder/routes/auto_router.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/screens/shared/animated_fade_size.dart';
import 'package:chudder/screens/shared/nested_bottom_appbar.dart';
import 'package:chudder/screens/video_player/audio_player_full_screen.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/navigation_scaffold/components/destination_model.dart';
import 'package:chudder/widgets/navigation_scaffold/components/fladder_app_bar.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_player_bar.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_video_window.dart';
import 'package:chudder/widgets/navigation_scaffold/components/playback_chrome_actions.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_body.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_drawer.dart';
import 'package:chudder/widgets/navigation_scaffold/components/phone_bottom_bars.dart';
import 'package:chudder/widgets/navigation_scaffold/persistent_navigation_chrome.dart';
import 'package:chudder/widgets/shared/animated_visibility.dart';
import 'package:chudder/widgets/shared/hide_on_scroll.dart';
import 'package:chudder/widgets/shared/status_banners.dart';
import 'package:chudder/widgets/split_area/split_area.dart';

/// The height of the row of entries in the phone's bottom bar.
const double _phoneBarRowHeight = 56;

class NavigationScaffold extends ConsumerStatefulWidget {
  /// Index into [destinations] of the active tab, or -1 when none matches.
  final int currentIndex;
  final Widget? nestedChild;
  final List<DestinationModel> destinations;
  final GlobalKey<NavigatorState>? nestedNavigatorKey;

  /// Whether the active tab is on its own page, rather than on one opened
  /// from it - a film, a library - which the tab keeps on its stack.
  final bool atTabRoot;

  /// Which page is on top of the tab; a new one brings the bottom bar back.
  final Object? pageKey;

  /// The tab on screen, whether or not the bar has an entry for it - Settings
  /// has none among the others, only the profile picture.
  final HomeTabs? activeTab;
  const NavigationScaffold({
    required this.currentIndex,
    this.activeTab,
    this.nestedChild,
    required this.destinations,
    this.nestedNavigatorKey,
    this.atTabRoot = true,
    this.pageKey,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _NavigationScaffoldState();
}

class _NavigationScaffoldState extends ConsumerState<NavigationScaffold> {
  /// Whether the phone's bottom bar is up: see [ScrollAwayBar].
  final _barShown = ScrollAwayController();

  /// One backdrop for the shell's frosted glass - the chrome's round buttons,
  /// the bottom bar, the mini player bar - which all blur the same page: read
  /// once rather than once for each of them, every frame the page scrolls.
  final _backdrop = BackdropKey();
  final GlobalKey<ScaffoldState> _key = GlobalKey();

  /// Watches for playback that is running with nothing on screen to show it.
  Timer? _orphanedPlaybackTimer;

  int get currentIndex => widget.currentIndex;

  /// The active destination's route name, for the pieces that still
  /// label themselves with it. Derived from the index rather than the
  /// other way round.
  /// The bar's entry for the tab on screen, or null for a tab without one.
  ///
  /// Settings has no entry - its button is the profile picture - so its
  /// index is -1, and elementAtOrNull throws a RangeError for a negative
  /// index rather than returning null.
  DestinationModel? get currentDestination =>
      currentIndex < 0 ? null : widget.destinations.elementAtOrNull(currentIndex);

  String get currentLocation => currentDestination?.route?.routeName ?? 'Nothing';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((value) {
      ref.read(viewsProvider.notifier).fetchViews();
      // The dashboard's first load, from here rather than from the dashboard:
      // its page is built inside the tab's own navigator a frame after this
      // one, and on a launch that frame is a long one. The dashboard asks as
      // well once it is there, and shares this load rather than starting its
      // own.
      if (widget.activeTab == HomeTabs.dashboard &&
          !ref.read(musicDashboardModeProvider) &&
          !(ref.read(dashboardProvider).hasContinueRows && !ref.read(dashboardProvider).fromSnapshot)) {
        ref.read(dashboardProvider.notifier).refresh().ignore();
      }
      context.router.addListener(() {
        _key.currentState?.closeDrawer();
      });
    });
  }

  @override
  void dispose() {
    _orphanedPlaybackTimer?.cancel();
    _barShown.dispose();
    super.dispose();
  }

  /// Anything playing must be visible somewhere.
  ///
  /// The player is shown by one of two things: the full-screen route, or the
  /// minimized surfaces (the floating window, or the bar). Which one is decided
  /// by [VideoPlayerState] - and `fullScreen` with no route on screen shows
  /// neither. Media then plays on with nothing to see and nothing to press,
  /// which is where "it starts the audio but no player appears" keeps coming
  /// from: resuming group playback, an item switch that skipped its push, a
  /// route popped from under a start that was still in flight. Each of those
  /// has been patched where it happened, and another one turns up.
  ///
  /// So rather than guard every path that pushes the route, this notices the
  /// combination that cannot be right and falls back to the minimized player -
  /// there is always a way back to full screen from there.
  ///
  /// Audio is the exception: it genuinely renders full screen without the video
  /// route, so it is left alone.
  void _keepPlaybackVisible({required bool orphaned}) {
    if (!orphaned) {
      _orphanedPlaybackTimer?.cancel();
      _orphanedPlaybackTimer = null;
      return;
    }
    if (_orphanedPlaybackTimer?.isActive == true) return;

    // Long enough to sit out a route push and its transition, so this only
    // ever fires on a state that has actually settled wrong.
    _orphanedPlaybackTimer = Timer(const Duration(milliseconds: 1200), () {
      if (!mounted) return;
      final stillOrphaned = ref.read(playBackModel) != null &&
          ref.read(mediaPlaybackProvider).state == VideoPlayerState.fullScreen &&
          !ref.read(mediaPlaybackProvider).buffering &&
          !ref.read(isVideoPlayerRouteOpenProvider) &&
          ref.read(playBackModel)?.item is! AudioModel;
      if (!stillOrphaned) return;
      ref.read(mediaPlaybackProvider.notifier).update(
            (state) => state.copyWith(state: VideoPlayerState.minimized),
          );
    });
  }

  @override
  void didUpdateWidget(covariant NavigationScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Another page, or another tab: the bar comes back for it, whatever the
    // last page had scrolled it to.
    if (widget.pageKey != oldWidget.pageKey || widget.currentIndex != oldWidget.currentIndex) _barShown.show();
    if (widget.currentIndex != oldWidget.currentIndex && currentIndex != -1) {
      Future.microtask(() {
        if (mounted) {
          ref.read(windowTitleProvider.notifier).clearStack();
          // Forward re-opens a page that was left, onto whichever tab is on
          // screen - so a page left on another tab would land on this one.
          ref.read(navigationHistoryProvider).clear();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final views = ref.watch(viewsProvider.select((value) => value.views));
    final playerState = ref.watch(mediaPlaybackProvider.select((value) => value.state));
    final currentItem = ref.watch(playBackModel.select((value) => value?.item));
    final playerMinimized = playerState == VideoPlayerState.minimized;
    // A minimized video floats in its own little window - drawn above the
    // router, over the side bar, by MinimizedPlayerOverlay; everything else
    // the minimized player handles keeps the bottom bar, which is this
    // scaffold's to fit the content around.
    final showPlayerBar = playerMinimized && !useFloatingVideoWindow(context, ref);
    final showAudioFullScreen = playerState == VideoPlayerState.fullScreen && currentItem is AudioModel;
    final showAudioSidePanel = showAudioFullScreen && AdaptiveLayout.layoutModeOf(context) == LayoutMode.dual;

    // Not while the film is still opening: the player is pushed once it has
    // loaded, and on a slow television that takes longer than the wait - the
    // bottom bar came up under the loading card, a second picture with it,
    // for a moment of extra work at the slowest time. Nor on a television at
    // all, which has no minimized player: leaving the player there stops.
    _keepPlaybackVisible(
      orphaned: currentItem != null &&
          playerState == VideoPlayerState.fullScreen &&
          !ref.watch(mediaPlaybackProvider.select((value) => value.buffering)) &&
          !ref.watch(argumentsStateProvider.select((value) => value.leanBackMode)) &&
          !ref.watch(isVideoPlayerRouteOpenProvider) &&
          currentItem is! AudioModel,
    );
    final showAudioOverlay = showAudioFullScreen && !showAudioSidePanel;

    final isDesktop = AdaptiveLayout.of(context).isDesktop || kIsWeb;

    final padding = MediaQuery.paddingOf(context);

    // Less the mini bar's share while it floats over a page above this one:
    // this scaffold fits its own bar itself (see [RootPlayerBarInset]).
    final rootBarInset = RootPlayerBarInset.of(context);
    final paddingOf = padding.copyWith(
      bottom: (padding.bottom - rootBarInset).clamp(0.0, double.infinity),
    );
    final viewPaddingOf = MediaQuery.viewPaddingOf(context);

    final bottomPadding = isDesktop ? 12.0 : paddingOf.bottom;
    final bottomViewPadding = isDesktop ? 12.0 : viewPaddingOf.bottom;
    final isHomeScreen = currentIndex != -1;

    // Settings is a tab too, and keeps the phone's bar - with nothing in it
    // lit, since its button is the profile picture. It is no overview screen,
    // though: no corner action and no SyncPlay and Cast over it.
    final showsBottomBar = isHomeScreen || widget.activeTab == HomeTabs.settings;

    // A tab's own page, as opposed to a film or a library opened on it:
    // those keep the bar, but bring buttons of their own.
    final onTabsOwnPage = isHomeScreen && widget.atTabRoot;

    final calculatedBottomViewPadding =
        showPlayerBar ? floatingPlayerHeight(context) + bottomViewPadding : bottomViewPadding;

    final currentTab = widget.activeTab ?? currentDestination?.tab ?? HomeTabs.dashboard;

    final fullScreenChildRoute = fullScreenRoutes.contains(context.router.current.name);

    final showsPhoneBar =
        !showAudioFullScreen && showsBottomBar && AdaptiveLayout.viewSizeOf(context) == ViewSize.phone;

    // The minimized player's bar - casting, music, or a video minimized to
    // the bar - sits on a phone's bottom bar, where the window starts too,
    // not under it. See [PhoneBottomBars].
    final playerBarOverPhoneBar = playerBarRidesPhoneBar(showPlayerBar: showPlayerBar, showsPhoneBar: showsPhoneBar);

    // How much of the bottom of the page the bars cover, for the pages to
    // leave room for. The bar's full height even while it is scrolled away:
    // the page's extent jumping with the bar left the end of every list
    // under it the moment it came back up.
    final contentBottomPadding = paddingOf.bottom +
        (showPlayerBar ? floatingPlayerHeight(context) + 12 : 0) +
        (showsPhoneBar ? _phoneBarRowHeight + NestedBottomAppBar.verticalChrome : 0);

    // The phone's bottom bar, scrolling away with whichever page is on top -
    // a tab's own, or a library or film opened on it - and back with every
    // page that comes. It used to follow the tab's own page alone: hidden
    // there, it stayed gone over a library opened from it.
    Widget phoneBar(BuildContext scaffoldContext) => ScrollAwayBar(
      controller: _barShown,
      child: NestedBottomAppBar(
        // A little lower than it was, and every entry a square as wide
        // as it is tall - the lit one's lighter ground included - for as
        // long as the bar is wide enough to give each one that; narrower,
        // they share what there is.
        child: SizedBox(
          height: _phoneBarRowHeight,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: widget.destinations
                .map(
                  (destination) => Flexible(
                    child: AspectRatio(
                      aspectRatio: 1,
                      child: destination.toNavigationButton(
                        widget.destinations.indexOf(destination) == currentIndex,
                        false,
                        false,
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
        ),
      ),
    );

    Widget buildMainScaffold(BuildContext scaffoldContext) {
      return BackdropGroup(backdropKey: _backdrop, child: Scaffold(
        key: _key,
        appBar: fullScreenChildRoute ||
                (showAudioFullScreen && AdaptiveLayout.layoutModeOf(scaffoldContext) == LayoutMode.single)
            ? null
            : FladderAppBar(
                isDesktop: isDesktop,
                label: currentIndex == -1 ? "" : null,
              ),
        extendBodyBehindAppBar: true,
        resizeToAvoidBottomInset: false,
        extendBody: true,
        // Bottom right on every layout, and on every overview screen: the
        // screen's own action where it has one, Search everywhere else. It used
        // to be the phone's alone, with desktop hiding the same action away in
        // the navigation bar instead.
        // Only the screen's own action: Search is an entry in the bar now,
        // so a corner button for it would say the same thing twice. And
        // only on the tab's own page - not over a film opened on it.
        floatingActionButton: !showAudioFullScreen && onTabsOwnPage ? currentDestination?.fabWidget : null,
        // Attached whenever the audio overlay is not up, rather than only on
        // routes we currently believe we are on. The hamburger that opens it
        // is only ever rendered by the home screens anyway, and tying the
        // drawer's EXISTENCE to a route name meant any stale name left the
        // button pressing a Scaffold with no drawer - visible, and inert.
        drawer: !showAudioFullScreen
            ? NestedNavigationDrawer(
                toggleExpanded: (value) => _key.currentState?.closeDrawer(),
                views: views,
                destinations: widget.destinations,
                currentLocation: currentLocation,
                currentIndex: currentIndex,
              )
            : null,
        // Only the hamburger opens it. A swipe in from the left edge is
        // Android's back gesture on almost every phone, so the two fought over
        // the same stroke and the drawer came out when the user meant back.
        drawerEnableOpenDragGesture: false,
        bottomNavigationBar: AnimatedVisibility(
          visible: showsPhoneBar,
          hiddenHeight: calculatedBottomViewPadding,
          duration: const Duration(milliseconds: 250),
          child: PhoneBottomBars(
            playerBar: playerBarOverPhoneBar ? const FloatingPlayerBar() : null,
            phoneBar: phoneBar(scaffoldContext),
          ),
        ),
        body: widget.nestedChild != null
            ? NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  // The size now, not subscribed to: read from here with
                  // sizeOf, one scroll had this whole scaffold built again on
                  // every step of every window resize after it.
                  _barShown.handle(notification, minViewport: mediaSizeNow(context).height / 2);
                  return false;
                },
                child: NavigationBody(
                  child: widget.nestedChild!,
                  parentContext: scaffoldContext,
                  currentIndex: currentIndex,
                  destinations: widget.destinations,
                  currentLocation: currentLocation,
                  drawerKey: _key,
                  bottomPadding: contentBottomPadding,
                ),
              )
            : null,
      ));
    }

    final Widget audioOverlay = showAudioFullScreen
        ? const AudioPlayerFullScreen(
            key: ValueKey("audio_full_screen"),
          )
        : const SizedBox.shrink();

    // Back means "go to the first tab" only while we are ON a tab. A details
    // screen, settings or the player is not a destination, so currentIndex is
    // -1 there - and treating that as "not the first tab" turned every back
    // gesture on those screens into a navigate() to the Dashboard. auto_route
    // then reshuffled the stack to surface it, deleting the tab routes
    // underneath; a few pops later the stack no longer matched anything the
    // navigation knew, which is what took the drawer away with it.
    // Back only reaches here once the tab has nothing left of its own to
    // pop: the pages opened on a tab are on the tab's own navigator, and
    // back takes those off first. That leaves two cases.
    //  - on a later tab: go to the first tab rather than closing the app.
    //  - already on the first tab: close the app.
    //
    // Closing used to be left to the navigator. Every tab's navigator has a
    // say in whether Home may be popped, though, and a tab further along
    // that still holds pages says no - so it is done here, out loud.
    return PopScope(
      canPop: !showAudioOverlay && currentIndex == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (showAudioOverlay) {
          return;
        }
        if (currentIndex != 0) {
          widget.destinations.first.action!();
          return;
        }
        if (widget.atTabRoot && !kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
          SystemNavigator.pop();
        }
      },
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: [
          Positioned.fill(
            child: AdjustedMediaQuery(
              padding: (_) => paddingOf.copyWith(
                bottom: showPlayerBar && !playerBarOverPhoneBar
                    ? floatingPlayerHeight(context) + 12 + bottomPadding
                    : bottomPadding,
              ),
              viewPadding: (_) => viewPaddingOf.copyWith(bottom: calculatedBottomViewPadding),
              child: SplitArea(
                axis: Axis.horizontal,
                areas: [
                  Area(
                    initialArea: 0.7,
                  ),
                  Area(
                    initialArea: 0.3,
                    minArea: 0.2,
                    maxArea: 0.5,
                    constraints: const BoxConstraints(minWidth: 200, maxWidth: 500),
                  ),
                ],
                children: [
                  buildMainScaffold(context),
                  if (showAudioSidePanel)
                    SizedBox(
                      width: double.infinity,
                      child: audioOverlay,
                    ),
                ],
              ),
            ),
          ),
          Material(
            color: Colors.transparent,
            child: AnimatedFadeSize(
              child: SizedBox(
                width: double.infinity,
                child: showPlayerBar && !playerBarOverPhoneBar ? const FloatingPlayerBar() : const SizedBox.shrink(),
              ),
            ),
          ),
          // Sticky in the corner, over the content: the desktop rail used to
          // carry these, where they scrolled away with it and sat nowhere near
          // the phone's. The phone has them in its app bar, and the TV's
          // expanded layout in its top bar, where a d-pad can still reach them.
          //
          // A television that is *not* on that expanded layout falls back to
          // the side rail, which carries them nowhere - so from a sofa there
          // was no way to join a group or pick a device without starting
          // something playing first. It gets the desktop's corner pair, in the
          // desktop's position, rather than a placement of its own.
          //
          // Overview screens only: a detail screen has its own button row and
          // carries them there, and this would land on top of it. The same
          // goes for the Search tab: its own page is the library grid, whose
          // toolbar already ends in the pair.
          if (!showAudioFullScreen &&
              !fullScreenChildRoute &&
              onTabsOwnPage &&
              currentTab != HomeTabs.search &&
              AdaptiveLayout.viewSizeOf(context) != ViewSize.phone)
            Positioned(
              // Directly under the window's close button, plus a little air so
              // they don't sit flush against the title bar. The title bar's
              // height is already in the padding here, so adding it again is
              // what left a gap the size of a second title bar.
              top: (isDesktop ? defaultTitleBarHeight : paddingOf.top) + 6,
              // On the page's own gutter, as the page's content ends: at 8 it
              // sat nearer the edge than anything under it.
              right: AdaptiveLayout.adaptivePadding(context).right,
              // A soft dark base under the pair: glass's frosted circles and
              // spotlight's bare icons lost their edges on bright poster art.
              // Scrolled, the page's own scrim also comes up behind them (see
              // NestedScaffold.topScrim).
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.all(Radius.circular(999)),
                  boxShadow: [BoxShadow(color: Color(0x73000000), blurRadius: 24, spreadRadius: -2)],
                ),
                child: PlaybackChromeActions(),
              ),
            ),
          if (showAudioOverlay) audioOverlay,
          if (!AdaptiveLayout.of(context).isDesktop) const Align(alignment: Alignment.topCenter, child: StatusBanners())
        ],
      ),
    );
  }
}
