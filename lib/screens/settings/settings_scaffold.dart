import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/screens/shared/user_icon.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/router_extension.dart';
import 'package:chudder/widgets/shared/defer_until_settled.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';

class SettingsScaffold extends ConsumerStatefulWidget {
  final String label;
  final ScrollController? scrollController;
  final double itemSpacing;
  final List<Widget> items;
  final List<Widget> bottomActions;
  final bool showUserIcon;

  /// Whether the narrow layout's header has a back button. A tab's own page
  /// has nothing to go back to.
  final bool showBackButton;
  final bool showBackButtonNested;

  /// Whether the page beside a list names itself too, with the way back in
  /// front: one opened from another page there, not from the list.
  final bool titleNested;

  /// What the back button does, when not leaving the page.
  final VoidCallback? onBack;
  final Widget? floatingActionButton;
  const SettingsScaffold({
    required this.label,
    this.scrollController,
    this.itemSpacing = 0.0,
    required this.items,
    this.bottomActions = const [],
    this.floatingActionButton,
    this.showUserIcon = false,
    this.showBackButton = true,
    this.showBackButtonNested = false,
    this.titleNested = false,
    this.onBack,
    super.key,
  });

  /// The room at either side of a settings page's items: 16, and 24 on a
  /// big window or a television.
  static double gutterOf(BuildContext context) => AdaptiveLayout.viewSizeOf(context) >= ViewSize.desktop ? 24 : 16;

  @override
  ConsumerState<SettingsScaffold> createState() => _SettingsScaffoldState();
}

class _SettingsScaffoldState extends ConsumerState<SettingsScaffold> {
  /// Whether the page has been drawn once. Its first frame is the top of it,
  /// the next one the rest of the rows in sight and those a list keeps ready
  /// below them: all at once, the press that opened the page went unanswered
  /// for as long as the whole of it took.
  bool _drawn = false;

  /// How many items the first frame has.
  static const _firstItems = 9;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _drawn = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final bottomActions = widget.bottomActions;
    final padding = MediaQuery.paddingOf(context);
    final singleLayout = AdaptiveLayout.layoutModeOf(context) == LayoutMode.single;
    return Scaffold(
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: widget.floatingActionButton,
      body: Padding(
        padding: EdgeInsets.only(top: AdaptiveLayout.of(context).topBarHeight),
        child: Column(
          children: [
            Flexible(
              child: CustomScrollView(
                controller: widget.scrollController,
                scrollCacheExtent: _drawn ? null : const ScrollCacheExtent.pixels(0),
                slivers: [
                  if (singleLayout)
                    SliverAppBar.large(
                      automaticallyImplyLeading: false,
                      leading: widget.showBackButton
                          ? Center(child: LookBackButton(onTap: widget.onBack ?? () => backAction(context)))
                          : null,
                      flexibleSpace: FlexibleSpaceBar(
                        titlePadding: EdgeInsets.only(left: padding.left, right: padding.right, bottom: 4)
                            .add(const EdgeInsets.symmetric(horizontal: 16)),
                        title: Row(
                          children: [
                            // A long title is drawn as large as fits a phone.
                            Expanded(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: AlignmentDirectional.centerStart,
                                child: Text(
                                  widget.label,
                                  maxLines: 1,
                                  style: Theme.of(context).textTheme.headlineLarge,
                                ),
                              ),
                            ),
                            if (widget.showUserIcon)
                              SizedBox.fromSize(
                                size: const Size.fromRadius(14),
                                child: UserIcon(
                                  user: ref.watch(userProvider),
                                  cornerRadius: 200,
                                ),
                              )
                          ],
                        ),
                        expandedTitleScale: 1.2,
                      ),
                      expandedHeight: 100,
                      collapsedHeight: 80,
                      pinned: false,
                      floating: true,
                    )
                  else
                    SliverToBoxAdapter(
                      // With no title bar over it (a television) the page
                      // stands off the screen's top edge, as the list beside
                      // it does; its first row touched the edge.
                      child: Padding(
                        padding: MediaQuery.paddingOf(context).copyWith(bottom: 0).add(
                              EdgeInsets.only(top: AdaptiveLayout.of(context).topBarHeight == 0 ? 24 : 0),
                            ),
                        child: Row(
                          children: [
                            if ((widget.showBackButtonNested || widget.titleNested) &&
                                !AdaptiveLayout.televisionOf(context))
                              LookBackButton(onTap: widget.onBack ?? () => backAction(context)),
                            if (widget.titleNested)
                              Expanded(
                                child: Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: SettingsScaffold.gutterOf(context),
                                    vertical: 12,
                                  ),
                                  child: Text(
                                    widget.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context).textTheme.headlineSmall,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  // One gutter for everything on the page, in both layouts: the
                  // two-pane one gave its items none, so a row, a banner and
                  // its focus mark ran to the pane's very edge while the groups
                  // stood in by a gutter of their own.
                  SliverPadding(
                    padding: (singleLayout ? padding.copyWith(top: 0, bottom: 0) : EdgeInsets.zero)
                        .add(EdgeInsets.symmetric(horizontal: SettingsScaffold.gutterOf(context))),
                    sliver: SettingsPageGutter(
                      child: SliverList.separated(
                        itemBuilder: (context, index) => items[index],
                        // No space inside a group: its pieces are one card, and a gap
                        // between them cut through its rounded outline.
                        separatorBuilder: (context, index) =>
                            SizedBox(height: _joins(items[index], items[index + 1]) ? 0 : widget.itemSpacing / 2),
                        itemCount: _drawn ? items.length : math.min(_firstItems, items.length),
                      ),
                    ),
                  ),
                  // With actions, the row under the list is what clears the
                  // bottom bar.
                  SliverToBoxAdapter(child: SizedBox(height: 40 + (bottomActions.isEmpty ? padding.bottom : 0))),
                ],
              ),
            ),
            if (bottomActions.isNotEmpty) ...{
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4).add(
                  EdgeInsets.only(bottom: padding.bottom),
                ),
                child: Row(
                  spacing: 16,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: bottomActions,
                ),
              ),
            },
          ],
        ),
      ),
    );
  }

  /// Whether [a] and [b] are pieces of one settings group.
  static bool _joins(Widget a, Widget b) =>
      (a is SettingsListGroupTitle || (a is SettingsListChild && !a.isLast)) && b is SettingsListChild && !b.isFirst;

  void backAction(BuildContext context) {
    if (kIsWeb) {
      if (AdaptiveLayout.layoutModeOf(context) == LayoutMode.single && context.tabsRouter.activeIndex != 0) {
        context.tabsRouter.setActiveIndex(0);
      } else {
        context.router.pop();
      }
    } else {
      context.router.popBack();
    }
  }
}

/// The chosen page beside a settings list (the settings and the control
/// panel alike): a gutter of its own, and no wider than a form reads well -
/// on a wide screen its rows ran to 1500 px - set against the list rather
/// than floating in the middle. One width for both, so moving between them
/// the right edge stays where it was.
class SettingsContentPane extends StatelessWidget {
  const SettingsContentPane({required this.child, super.key});

  final Widget child;

  static const double maxWidth = 880;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1600;
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: MediaQuery.paddingOf(context).left,
        end: wide ? 24 : 16,
      ),
      child: Align(
        alignment: AlignmentDirectional.topStart,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: maxWidth),
          // A frame after the list it stands beside: both at once was one
          // long frame before anything of either showed.
          child: DeferUntilSettled(order: 1, child: child),
        ),
      ),
    );
  }
}
