import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';

class NestedScaffold extends ConsumerWidget {
  final Widget body;
  final Widget? background;

  /// Whether the window's title bar and the corner SyncPlay/Cast pair float
  /// over this page's own scroll: an overview tab's page. Scrolled, a soft
  /// shade of the page's colour comes up behind them - see [_ScrolledTopScrim].
  final bool topScrim;
  const NestedScaffold({
    required this.body,
    this.background,
    this.topScrim = false,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final viewSize = AdaptiveLayout.viewSizeOf(context);
    // A phone has its pinned app bar, which brings its own band; a television
    // on the expanded layout has its top bar instead of the corner pair.
    final scrim = topScrim &&
        viewSize != ViewSize.phone &&
        !(viewSize == ViewSize.television &&
            ref.watch(clientSettingsProvider.select((value) => value.useTVExpandedLayout)));
    return Stack(
      alignment: Alignment.bottomCenter,
      children: [
        ?background,
        if (scrim) _ScrolledTopScrim(child: body) else body,
      ],
    );
  }
}

/// A soft shade of the page's colour behind the floating top chrome once the page leaves
/// its top. Scrolled, the rows ran on under the window's buttons and the
/// SyncPlay/Cast pair, poster art straight behind their icons.
class _ScrolledTopScrim extends StatefulWidget {
  const _ScrolledTopScrim({required this.child});

  final Widget child;

  @override
  State<_ScrolledTopScrim> createState() => _ScrolledTopScrimState();
}

class _ScrolledTopScrimState extends State<_ScrolledTopScrim> {
  /// Only the scrim rebuilds, and only when this flips.
  final ValueNotifier<bool> _scrolled = ValueNotifier(false);

  @override
  void dispose() {
    _scrolled.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth == 0 && notification.metrics.axis == Axis.vertical) {
      _scrolled.value = notification.metrics.pixels > 8;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop = AdaptiveLayout.of(context).isDesktop || kIsWeb;
    // Where the corner pair sits (see the navigation scaffold): under the
    // title bar, plus its own 50 and a little air.
    final solid = (isDesktop ? defaultTitleBarHeight : MediaQuery.paddingOf(context).top) + 6 + 50 + 6;
    const fade = 24.0;
    final surface = Theme.of(context).colorScheme.surface;
    return Stack(
      children: [
        NotificationListener<ScrollNotification>(onNotification: _onScroll, child: widget.child),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: solid + fade,
          child: IgnorePointer(
            child: ValueListenableBuilder<bool>(
              valueListenable: _scrolled,
              builder: (context, scrolled, child) => AnimatedOpacity(
                opacity: scrolled ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: child,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    // A soft shade, no solid part: a solid band of the page
                    // colour read as a dark lid over the rows.
                    colors: [surface.withValues(alpha: 0.55), surface.withValues(alpha: 0)],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
