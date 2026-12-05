import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_menu.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

Future<void> showItemContextMenu(
    BuildContext context, WidgetRef ref, Offset globalPos, List<ItemAction> actions) async {
  await showLookMenu(
    context: context,
    anchor: Rect.fromLTWH(globalPos.dx, globalPos.dy, 0, 0),
    items: actions.popupMenuItems(useIcons: true),
  );
}

/// The app's sheet of rows: up from the foot of the screen on a touch screen
/// and a remote, and with a pointer hanging off the control that opened it
/// ([anchorForSurface]), as a panel by the button - unless [anchored] is
/// false, for a sheet whose content needs the room.
///
/// [item]'s picture heads the sheet; by its button, where the item is in
/// sight already, its name heads the panel instead.
Future<void> showBottomSheetPill({
  ItemBaseModel? item,
  String? title,
  bool showPill = true,
  Function()? onDismiss,
  EdgeInsets padding = const EdgeInsets.all(16),
  RouteSettings? routeSettings,
  bool anchored = true,
  Rect? anchor,
  required BuildContext context,
  required Widget Function(
    BuildContext context,
    ScrollController scrollController,
  ) content,
}) async {
  final at = anchored ? anchorForSurface(context, anchor: anchor) : null;
  if (at != null) {
    await showAnchoredSurface<void>(
      context: context,
      anchor: at,
      routeSettings: routeSettings,
      builder: (context) => _PillSheet(title: title, item: item, content: content),
    );
    onDismiss?.call();
    return;
  }
  // Hosted on the root navigator: in the nested shell navigator the sheet
  // renders underneath the bottom navigation bar on small windows.
  await showLookModalBottomSheet(
    routeSettings: routeSettings,
    context: context,
    builder: (context) => _PillSheet(title: title, item: item, content: content),
  );
  onDismiss?.call();
}

/// [showBottomSheetPill]'s sheet. A widget of its own for its scroll
/// controllers: made in the route's builder, every rebuild of the route made
/// two more that nothing disposed.
class _PillSheet extends StatefulWidget {
  const _PillSheet({required this.title, required this.item, required this.content});

  final String? title;
  final ItemBaseModel? item;
  final Widget Function(BuildContext context, ScrollController scrollController) content;

  @override
  State<_PillSheet> createState() => _PillSheetState();
}

class _PillSheetState extends State<_PillSheet> {
  final _controller = ScrollController();
  final _contentController = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    _contentController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // By its button the item is in sight: its name heads the panel, not its
    // picture again.
    final anchored = AnchoredSurfaceScope.of(context);
    final item = anchored ? null : widget.item;
    return LookSheet(
      title: widget.title ?? (anchored ? widget.item?.title : null),
      child: ListView(
        shrinkWrap: true,
        controller: _controller,
        children: [
          if (item != null) ...{
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: LookSheet.gutter).copyWith(top: 8),
              child: ItemBottomSheetPreview(item: item),
            ),
            const Divider(indent: LookSheet.gutter, endIndent: LookSheet.gutter),
          },
          widget.content(context, _contentController),
        ],
      ),
    );
  }
}

/// [showModalBottomSheet] for a [LookSheet]: the route's own sheet is made
/// invisible - no colour, no shadow, no outline (the theme's sheet shape
/// would draw its hairline round the whole route) - so the [LookSheet] is
/// the only surface there is.
Future<T?> showLookModalBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  RouteSettings? routeSettings,
  bool useRootNavigator = true,
  bool enableDrag = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: useRootNavigator,
    enableDrag: enableDrag,
    routeSettings: routeSettings,
    backgroundColor: Colors.transparent,
    elevation: 0,
    shape: const RoundedRectangleBorder(),
    constraints: const BoxConstraints(maxWidth: LookSheet.maxWidth),
    builder: (context) => TvModalScope(child: Builder(builder: builder)),
  );
}

/// A bottom sheet in the button look: a [LookPanel] attached to the bottom
/// edge, full width (centred at [maxWidth] on a wide window), rounded at the
/// top only, reaching the very bottom of the screen with the safe area as
/// padding inside it. At most 85% of the screen tall; [child] - a list that
/// shrink-wraps - scrolls in what is left under the header.
///
/// One anatomy for every sheet: a handle on a touch screen; with a [title],
/// one [LookPanelHeader] row - the title and [subtitle] at the start, the
/// [actions] and, on a television, the close at the end; without one no
/// band at all, only on a television a slim line for its close. [gutter] at
/// the foot, under the last row.
///
/// A header that follows a state of its own (a spinner while devices are
/// looked for, a count of who is watching) is [header] instead of [title]:
/// laid on the same line, under the same handle, the television's close at
/// its end.
class LookSheet extends StatelessWidget {
  const LookSheet({
    required this.child,
    this.title,
    this.subtitle,
    this.actions = const [],
    this.header,
    super.key,
  }) : assert(header == null || title == null, 'a sheet has a title or a header of its own, not both');

  final Widget child;
  final String? title;
  final String? subtitle;

  /// The header line as a widget of the caller's - a [LookPanelHeader] in
  /// practice, without a close of its own - in place of [title], [subtitle]
  /// and [actions].
  final Widget? header;

  /// On the header's line, before the close: the sheet's own tools.
  final List<Widget> actions;

  /// How wide a sheet gets on a wide window.
  static const double maxWidth = 720;

  /// The share of the screen a sheet may take.
  static const double maxHeightFactor = 0.85;

  /// Room round a sheet's content: at the foot under its last row, and at
  /// the sides of what is not a row (a button, a paragraph).
  static const double gutter = 16;

  @override
  Widget build(BuildContext context) {
    // Hung off its control (see [showBottomSheetPill]): the same header and
    // list on the panel by the button, without the handle and the safe area.
    if (AnchoredSurfaceScope.of(context)) {
      return AnchoredPanel(title: this.title, subtitle: subtitle, actions: actions, header: this.header, child: child);
    }
    final media = MediaQuery.of(context);
    final look = ButtonLookData.of(context).look;
    final corner = LookPanel.radiusFor(look).topLeft;
    final height = media.size.height;
    final touch = AdaptiveLayout.inputDeviceOf(context) == InputDevice.touch;
    final title = this.title;
    final header = this.header;
    final titled = title != null || header != null;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: math.max(0, math.min(height * maxHeightFactor, height - media.viewPadding.top)),
      ),
      child: LookPanel(
        elevation: 1,
        shape: (side) => RoundedRectangleBorder(side: side, borderRadius: BorderRadius.vertical(top: corner)),
        padding: EdgeInsets.only(
          left: media.padding.left,
          right: media.padding.right,
          bottom: media.padding.bottom + media.viewInsets.bottom + gutter,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (touch) _SheetHandle(compact: titled),
            if (header != null)
              _SheetHeaderLine(header: header)
            else if (title != null)
              // A sheet is dismissed by dragging it away or tapping beside
              // it, and a remote can do neither: on a television the close
              // sits on the title's line. TvDialogClose is nothing at all
              // anywhere else.
              LookPanelHeader(
                title: title,
                subtitle: subtitle,
                actions: actions,
                close: const TvDialogClose(),
                padding: LookPanelHeader.defaultPadding.copyWith(top: touch ? 0 : 4),
              )
            else if (!touch)
              const _UntitledSheetTop(),
            Flexible(child: child),
          ],
        ),
      ),
    );
  }
}

/// A caller's own [LookSheet.header], and on a television the close at the
/// end of its line, where a titled sheet has it.
class _SheetHeaderLine extends ConsumerWidget {
  const _SheetHeaderLine({required this.header});

  final Widget header;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!tvControlsOf(context, ref)) return header;
    return Row(
      children: [
        Expanded(child: header),
        const Padding(
          padding: EdgeInsetsDirectional.only(end: LookPanelHeader.endInset),
          child: TvDialogClose(),
        ),
      ],
    );
  }
}

/// The drag handle of a sheet on a touch screen; [compact] over a header,
/// which brings its own room.
class _SheetHandle extends StatelessWidget {
  const _SheetHandle({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: EdgeInsets.only(top: 10, bottom: compact ? 2 : 10),
        child: Container(
          height: 4,
          width: 32,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.4),
            borderRadius: FladderTheme.largeShape.borderRadius,
          ),
        ),
      ),
    );
  }
}

/// The top of a sheet with no title, away from a touch screen: a small gap
/// above the first row at a desk, and on a television a slim line holding
/// the close - nothing else would let a remote out.
class _UntitledSheetTop extends ConsumerWidget {
  const _UntitledSheetTop();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!tvControlsOf(context, ref)) return const SizedBox(height: 12);
    return const Padding(
      padding: EdgeInsetsDirectional.only(top: 8, end: LookPanelHeader.endInset),
      child: Align(alignment: AlignmentDirectional.centerEnd, child: TvDialogClose()),
    );
  }
}

/// Closes a bottom sheet when a list inside it is dragged down past its top -
/// every bottom sheet in the app, from above the navigator, so none can be
/// left without it.
///
/// A sheet whose content fits is dragged away by the sheet itself, but once
/// the content scrolls the list takes the drag, and pulling down at the top
/// did nothing but stretch it - the sheet could only be closed by its handle
/// or by tapping beside it. Only a finger's drag counts, so it is a phone
/// and tablet thing: a wheel or a remote never pulls past the top.
class SheetOverscrollDismiss extends StatefulWidget {
  const SheetOverscrollDismiss({required this.child, super.key});

  final Widget child;

  /// How far past the top the finger has to pull before the sheet goes.
  static const double threshold = 56;

  static final Expando<bool> _sheetLike = Expando();

  /// For a route that is not a bottom sheet but comes up like one - the
  /// player's panel over an upright phone - and so closes like one.
  static void treatAsSheet(Route<dynamic>? route, bool sheet) {
    if (route != null) _sheetLike[route] = sheet;
  }

  /// How many times a route was looked up for a scroll, for the tests: once
  /// a gesture, not once a frame.
  @visibleForTesting
  static int debugRouteLookups = 0;

  @override
  State<SheetOverscrollDismiss> createState() => _SheetOverscrollDismissState();
}

class _SheetOverscrollDismissState extends State<SheetOverscrollDismiss> {
  /// The sheet the scroll under way is in; null when it is in none (a page,
  /// most of the time), and then the rest of its notifications pass by.
  ModalRoute<dynamic>? _route;
  double _pulled = 0;
  final Expando<bool> _dismissed = Expando();

  /// The sheet [from] sits in, or null. Asked once a gesture, at its start:
  /// this listener hears every scroll of the app, and looking the route up
  /// on each notification walked the tree every frame of every scroll. The
  /// dependency [ModalRoute.of] records lands on the scrollable's gesture
  /// detector (the notification's context), whose rebuild stops at it.
  ModalRoute<dynamic>? _sheetOf(BuildContext from) {
    SheetOverscrollDismiss.debugRouteLookups++;
    final route = ModalRoute.of(from);
    if (route == null) return null;
    final sheet = route is ModalBottomSheetRoute || SheetOverscrollDismiss._sheetLike[route] == true;
    return sheet ? route : null;
  }

  bool _onScroll(ScrollNotification notification) {
    // The cheap checks first: only the innermost list's own vertical scroll
    // (not one bubbling up through another, nor a row scrolled sideways).
    if (notification.depth != 0) return false;
    final metrics = notification.metrics;
    if (metrics.axis != Axis.vertical) return false;
    final from = notification.context;
    if (from == null || !from.mounted) return false;
    if (notification is ScrollStartNotification) {
      _route = _sheetOf(from);
      _pulled = 0;
    }
    final route = _route;
    if (route == null || !route.isCurrent || _dismissed[route] == true) return false;
    switch (notification) {
      // A clamped list (Android) reports what it refused to scroll.
      case OverscrollNotification(:final overscroll, :final dragDetails):
        if (dragDetails != null && overscroll < 0 && metrics.pixels <= metrics.minScrollExtent) {
          _pulled -= overscroll;
        }
      // A bouncing one (iOS) scrolls past its top instead.
      case ScrollUpdateNotification(:final dragDetails):
        _pulled = dragDetails != null && metrics.pixels < metrics.minScrollExtent
            ? metrics.minScrollExtent - metrics.pixels
            : 0;
      case ScrollStartNotification() || ScrollEndNotification():
        _pulled = 0;
    }
    if (_pulled > SheetOverscrollDismiss.threshold) {
      _dismissed[route] = true;
      _pulled = 0;
      route.navigator?.maybePop();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: widget.child,
      );
}

class ItemBottomSheetPreview extends ConsumerWidget {
  final ItemBaseModel item;
  const ItemBottomSheetPreview({required this.item, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      children: [
        Row(
          children: [
            Card(
              child: SizedBox(
                height: 90,
                child: AspectRatio(
                  aspectRatio: 1,
                  child: FladderImage(
                    image: item.images?.primary,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.max,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (item.subText?.isNotEmpty ?? false)
                    Opacity(
                      opacity: 0.75,
                      child: Text(
                        item.subText!,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 2,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}
