import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/routes/auto_router.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/navigation_scaffold/components/adaptive_fab.dart';
import 'package:chudder/widgets/navigation_scaffold/components/background_image.dart';
import 'package:chudder/widgets/navigation_scaffold/components/destination_model.dart';
import 'package:chudder/widgets/navigation_scaffold/components/playback_chrome_actions.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_button.dart';
import 'package:chudder/widgets/navigation_scaffold/components/settings_user_icon.dart';
import 'package:chudder/widgets/shared/edge_safe_shader_mask.dart';
import 'package:chudder/widgets/shared/look_button.dart';

final topBarNode = FocusScopeNode(debugLabel: 'topBarScope');

FocusNode? _lastContentFocus;
final _contentScopeNode = FocusScopeNode(debugLabel: 'topBarContentScope');

class TopNavigationBar extends ConsumerWidget {
  final int currentIndex;
  final List<DestinationModel> destinations;
  final String currentLocation;
  final Widget child;
  final GlobalKey<ScaffoldState> scaffoldKey;
  const TopNavigationBar({
    required this.currentIndex,
    required this.destinations,
    required this.currentLocation,
    required this.child,
    required this.scaffoldKey,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final barHeight = 55.0;

    final height = barHeight + (MediaQuery.paddingOf(context).top + 12);

    final useBlurredBackground = ref.watch(clientSettingsProvider.select(
          (value) => value.backgroundImage == BackgroundType.blurred && value.enableBlurEffects,
        )) &&
        !topBarNoBlurRoutes.contains(currentLocation);

    final adaptiveLayout = AdaptiveLayout.of(context);

    return Padding(
      padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
      child: Stack(
        children: [
          RepaintBoundary(
            child: FocusScope(
              node: _contentScopeNode,
              child: Actions(
                actions: <Type, Action<Intent>>{
                  DirectionalFocusIntent: CallbackAction<DirectionalFocusIntent>(
                    onInvoke: (intent) {
                      final current = primaryFocus;
                      if (current == null) return null;

                      if (intent.direction == TraversalDirection.up) {
                        final handled = current.focusInDirection(TraversalDirection.up);
                        if (!handled) {
                          _lastContentFocus = current;
                          _focusTopBar();
                        }
                      } else {
                        current.focusInDirection(intent.direction);
                      }
                      return null;
                    },
                  ),
                },
                child: AdaptiveLayoutBuilder(
                  adaptiveLayout: adaptiveLayout.copyWith(
                    statusBarHeight: adaptiveLayout.statusBarHeight + barHeight,
                    topBarHeight: adaptiveLayout.statusBarHeight + barHeight,
                  ),
                  child: (context) => child,
                ),
              ),
            ),
          ),
          PositionedDirectional(
            top: 0,
            start: 0,
            end: 0,
            height: height / 1.3,
            child: RepaintBoundary(
              child: IgnorePointer(
                child: useBlurredBackground
                    ? EdgeSafeShaderMask(
                        shaderCallback: (bounds) {
                          return LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.white,
                              Colors.white.withAlpha(200),
                              Colors.white.withAlpha(0),
                            ],
                          ).createShader(
                            Rect.fromLTRB(0, 10, bounds.width, bounds.height),
                          );
                        },
                        blendMode: BlendMode.dstIn,
                        child: const BackgroundImage(),
                      )
                    : Container(
                        width: double.infinity,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Theme.of(context).colorScheme.surface.withAlpha(255),
                              Theme.of(context).colorScheme.surface.withAlpha(175),
                              Theme.of(context).colorScheme.surface.withAlpha(0),
                            ],
                          ),
                        ),
                      ),
              ),
            ),
          ),
          RepaintBoundary(
            child: FocusScope(
              node: topBarNode,
              child: FocusTraversalGroup(
                policy: _TopBarTraversalPolicy(),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Container(
                    height: height,
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          mainAxisSize: MainAxisSize.max,
                          children: [
                            SizedBox(
                              height: 45,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  spacing: 8,
                                  children: [
                                    // With their backing, as everywhere else in the
                                    // chrome: the bar's fade is gone a little way down
                                    // and the page scrolls up under the pair, where bare
                                    // icons were lost on a poster.
                                    const PlaybackChromeActions(),
                                    // The screen's own action, where it has one.
                                    if (currentIndex >= 0 &&
                                        currentIndex < destinations.length &&
                                        destinations[currentIndex].floatingActionButton != null)
                                      destinations[currentIndex].floatingActionButton!.normal,
                                  ],
                                ),
                              ),
                            ),
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  mainAxisSize: MainAxisSize.max,
                                  children: [
                                    ...destinations.mapIndexed(
                                      (index, destination) {
                                        final isActive = currentIndex == index;
                                        final icon = isActive ? destination.selectedIcon : destination.icon;
                                        return Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 8.0),
                                          // A navigation entry in the look: its
                                          // selected ground and colour, its wash,
                                          // its focus mark.
                                          child: LookButton(
                                            role: LookRole.nav,
                                            selected: isActive,
                                            onTap: () {
                                              _lastContentFocus = null;
                                              destination.action?.call();
                                            },
                                            height: null,
                                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                            child: Builder(
                                              builder: (context) => Row(
                                                spacing: 8,
                                                children: [
                                                  ?icon,
                                                  Text(
                                                    destination.label,
                                                    style: Theme.of(context).textTheme.titleMedium!.copyWith(
                                                          color: DefaultTextStyle.of(context).style.color,
                                                        ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            NavigationButton(
                              label: context.localized.settings,
                              selected: settingsTabShown(context.router.root),
                              // The avatar either way: the entry now draws its
                              // selected glyph, and a gear in place of the
                              // user's picture is not what selected means here.
                              selectedIcon: const ExcludeFocusTraversal(child: SettingsUserIcon()),
                              horizontal: true,
                              expanded: false,
                              icon: const ExcludeFocusTraversal(child: SettingsUserIcon()),
                              onPressed: () => showHomeTab(context.router.root, HomeTabs.settings),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          )
        ],
      ),
    );
  }

  AdaptiveFab actionButton(BuildContext context) {
    return ((currentIndex >= 0 && currentIndex < destinations.length)
            ? destinations[currentIndex].floatingActionButton
            : null) ??
        AdaptiveFab(
          context: context,
          title: context.localized.search,
          key: const Key("Search"),
          onPressed: () => showHomeTab(context.router.root, HomeTabs.search),
          child: const Icon(IconsaxPlusLinear.search_normal_1),
        );
  }
}

void _focusTopBar() {
  final focused = topBarNode.focusedChild;
  if (focused != null && focused.canRequestFocus) {
    focused.requestFocus();
    return;
  }
  for (final descendant in topBarNode.descendants) {
    if (descendant.canRequestFocus && !descendant.skipTraversal) {
      descendant.requestFocus();
      return;
    }
  }
}

bool _focusFirstInContent() {
  for (final descendant in _contentScopeNode.descendants) {
    if (descendant.canRequestFocus && !descendant.skipTraversal && _isLaidOut(descendant)) {
      descendant.requestFocus();
      return true;
    }
  }
  WidgetsBinding.instance.addPostFrameCallback((_) {
    for (final descendant in _contentScopeNode.descendants) {
      if (descendant.canRequestFocus && !descendant.skipTraversal && _isLaidOut(descendant)) {
        descendant.requestFocus();
        return;
      }
    }
  });
  return false;
}

class _TopBarTraversalPolicy extends ReadingOrderTraversalPolicy {
  _TopBarTraversalPolicy();

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    if (direction == TraversalDirection.up) {
      return false;
    }
    if (direction == TraversalDirection.down) {
      if (_lastContentFocus != null && _isLaidOut(_lastContentFocus!)) {
        _lastContentFocus!.requestFocus();
        _lastContentFocus = null;
        return true;
      } else {
        _lastContentFocus = null;
        return _focusFirstInContent();
      }
    }
    if (direction == TraversalDirection.left || direction == TraversalDirection.right) {
      final isRtl = currentNode.context != null ? Directionality.of(currentNode.context!) == TextDirection.rtl : false;
      final isForward = direction == (isRtl ? TraversalDirection.left : TraversalDirection.right);
      final scope = currentNode.enclosingScope;
      if (scope == null) {
        return false;
      }

      final candidates = scope.traversalDescendants
          .where((n) => n.canRequestFocus && FocusTraversalGroup.maybeOfNode(n) == this && _isLaidOut(n))
          .toList();

      if (candidates.isEmpty) return false;

      final sorted = sortDescendants(candidates, currentNode).toList();

      var index = sorted.indexOf(currentNode);
      if (index == -1) {
        index = isForward ? -1 : sorted.length;
      }

      final nextIndex = isForward ? index + 1 : index - 1;

      if (nextIndex < 0 || nextIndex >= sorted.length) {
        return true;
      }

      requestFocusCallback(sorted[nextIndex]);
      return true;
    }
    return super.inDirection(currentNode, direction);
  }
}

bool _isLaidOut(FocusNode node) {
  if (node.context == null || node.context?.mounted != true) return false;
  final ro = node.context?.findRenderObject();
  return ro is RenderBox && ro.hasSize;
}
