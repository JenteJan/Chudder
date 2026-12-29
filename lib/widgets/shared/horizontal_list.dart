import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/sticky_header_text.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_body.dart';
import 'package:chudder/widgets/navigation_scaffold/components/side_navigation_bar.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/follow_scroll.dart';
import 'package:chudder/widgets/shared/focus_row.dart';
import 'package:chudder/widgets/shared/picture_arrow_button.dart';
import 'package:chudder/widgets/shared/route_of.dart';

/// The rows currently on screen, so that something drawn on top of them can
/// push one along.
///
/// The side navigation bar covers the start of every row on the page. What is
/// under it is the part of the row you have already scrolled past, and it can
/// be seen through the bar's gradient — so it looks tappable, and a tap that
/// lands between the bar's buttons used to fall through onto a poster nobody
/// could properly see. Scrolling that part back into view is what the tap
/// meant, and it is what the row's own left arrow already does.
abstract final class HorizontalListOverlayTaps {
  static final List<_HorizontalListState> _rows = [];

  static void _register(_HorizontalListState row) => _rows.add(row);

  static void _unregister(_HorizontalListState row) => _rows.remove(row);

  /// The row under [globalPosition], if one is there.
  ///
  /// Searched newest first: a row on the page you are looking at is registered
  /// after the ones on the page you opened it from.
  static _HorizontalListState? _rowAt(Offset globalPosition) {
    for (final row in _rows.reversed) {
      if (!row.mounted) continue;
      if (!(row._route?.isCurrent ?? true)) continue;

      final box = row.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;

      if ((box.localToGlobal(Offset.zero) & box.size).contains(globalPosition)) return row;
    }
    return null;
  }

  /// Whether a tap there would have a row to act on.
  ///
  /// Asked before the tap is taken rather than after: something covering the
  /// page may only claim the taps it can actually do something with, and has
  /// to let the rest reach whatever is underneath.
  static bool hasRowAt(Offset globalPosition) => _rowAt(globalPosition) != null;

  /// Steps the row under [globalPosition] back by one screenful, as its own
  /// arrow would. Returns whether there was a row there to step.
  static bool nudgeRowAt(Offset globalPosition) {
    final row = _rowAt(globalPosition);
    row?._nudge(-1);
    return row != null;
  }
}

/// How tall [HorizontalList] makes itself for a given item shape.
///
/// Shared so that a placeholder standing in for a row that has not arrived can
/// reserve the exact height the row will take, and the page does not jump when
/// it does.
double horizontalListHeight(BuildContext context, WidgetRef ref, {double? dominantRatio}) =>
    AdaptiveLayout.poster(context).rowHeight(
      ref.watch(clientSettingsProvider.select((value) => value.posterSize)),
      shape: dominantRatio ?? 1.0,
    );

/// The gap [HorizontalList] leaves between its items. 8 ran one card's title
/// into the next one's.
const double horizontalListItemGap = 12.0;

/// The room a page leaves between one section and the next - a row of cards
/// and the heading under it - on Home, a library, Favourites, Seerr and the
/// details pages alike. With the slack under a row's captions and the
/// heading's own 4 px that reads as about 32 px above a heading; the heading
/// sits 12 px over its own row (its 4 px plus the row's 8). Pages used 8 here
/// and 32 there, so a heading crowded the row above it on one screen and
/// floated on the next.
const double sectionSpacing = 20.0;

/// The bar above a row: its name and whatever sits beside it on the left, and
/// a slot at the far end.
///
/// Pulled out of [HorizontalList] so that a section which swaps a row for
/// something that is not a row - the show page's episodes, between the row and
/// the list - can put the identical bar above both. Anything rebuilt by hand
/// drifts by a few pixels, and a control that moves when you use it is the one
/// thing a view switch must not do.
class HorizontalListTitleBar extends StatelessWidget {
  final EdgeInsets contentPadding;
  final String? label;
  final String? subtext;
  final VoidCallback? onLabelClick;
  final List<Widget> titleActions;
  final List<Widget> trailingTitleActions;

  const HorizontalListTitleBar({
    required this.contentPadding,
    this.label,
    this.subtext,
    this.onLabelClick,
    this.titleActions = const [],
    this.trailingTitleActions = const [],
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: contentPadding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (label != null)
                  Flexible(
                    child: ExcludeFocus(
                      child: StickyHeaderText(
                        label: label ?? "",
                        onClick: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad ? null : onLabelClick,
                      ),
                    ),
                  ),
                if (subtext != null)
                  Flexible(
                    child: ExcludeFocus(
                      child: Text(
                        subtext!,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
                            ),
                      ),
                    ),
                  ),
                ...titleActions
              ],
            ),
          ),
          ...trailingTitleActions,
        ].addPadding(const EdgeInsets.symmetric(horizontal: 6)),
      ),
    );
  }
}

class HorizontalList<T> extends ConsumerStatefulWidget {
  final bool autoFocus;
  final String? label;
  final List<Widget> titleActions;

  /// Put at the far end of the title bar, away from the name.
  final List<Widget> trailingTitleActions;
  final VerticalDirection? titleActionsPosition;
  final Function()? onLabelClick;
  final String? subtext;
  final List<T> items;
  final int? startIndex;

  /// The scroll arrows and the jump-to-current dot in the header's top right.
  /// Off for a row that sits at the very top of a screen, where they collide
  /// with the chrome in that corner.
  final bool showScrollControls;
  final Widget Function(BuildContext context, int index) itemBuilder;
  final Function(int index)? onFocused;
  final bool scrollToEnd;
  final EdgeInsets contentPadding;
  final double? dominantRatio;
  final double? height;
  final bool shrinkWrap;
  final double Function(int index)? itemWidthBuilder;
  final ValueChanged<bool>? onFocusChange;

  /// Where the row comes to rest on the page when the selection arrives in
  /// it (see [EnsureVisibleHelper.ensureVisible]: on a remote every row rests
  /// at the same line). Null for a row whose page places it itself.
  ///
  /// Once, on arriving: moving along the row does not move it on the page,
  /// and the rows that asked the page to reveal them on every step started
  /// a scroll up the whole tree for each press.
  final double? revealAlignment;

  /// Which thing item [index] is, the same for the same thing whatever the
  /// list it is in. With it the row keeps its cards by what they show rather
  /// than where they sit: a refresh that moves a thing along the row moves
  /// its card - and the selection on it - with it, and one that drops the
  /// selected thing hands the selection to the thing beside it, in this row.
  final Object Function(int index)? itemId;

  /// How wide every card is, where they are all as wide. With it a row that
  /// comes up while the page scrolls builds its cards over a few frames.
  final double? cardWidth;

  /// Whether the card to all of it closes the row for a mouse and a finger
  /// too, as it does for a remote: there is more than the row has room for.
  final bool seeAll;

  const HorizontalList({
    this.autoFocus = false,
    required this.items,
    required this.itemBuilder,
    this.onFocused,
    this.startIndex,
    this.showScrollControls = true,
    this.seeAll = false,
    this.height,
    this.label,
    this.titleActions = const [],
    this.trailingTitleActions = const [],
    this.titleActionsPosition = VerticalDirection.up,
    this.onLabelClick,
    this.scrollToEnd = false,
    this.contentPadding = const EdgeInsets.symmetric(horizontal: 16),
    this.subtext,
    this.shrinkWrap = false,
    this.dominantRatio,
    this.itemWidthBuilder,
    this.onFocusChange,
    this.revealAlignment = 0.5,
    this.itemId,
    this.cardWidth,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _HorizontalListState();
}

class _HorizontalListState extends ConsumerState<HorizontalList> {
  final FocusNode parentNode = FocusNode();
  FocusNode? lastFocused;

  /// Set for a row that came up while its page was scrolling; see [_Turns].
  _Turns? _turns;
  final GlobalKey _listViewKey = GlobalKey();
  final ScrollController _scrollController = ScrollController();
  final contentPadding = horizontalListItemGap;
  double? contentWidth;
  double? _firstItemWidth;
  bool hasFocus = false;

  /// The route of the page this row is on; see [RouteOf].
  ModalRoute<dynamic>? _route;

  /// Whether the selection left this row only because a page was pushed over
  /// the one it is on.
  ///
  /// A row used to hear that as losing the selection outright: it told the
  /// page (the television row folded its selected card back to a small one
  /// and dropped the summary under it), and on coming back it went through
  /// arriving all over again - re-scrolled itself, re-centred the page. All of
  /// which you could see: the card moved, the page shifted. But nothing was
  /// left. The page on top has the selection for a while, and it comes back
  /// to the very card it left. So while a page is over this one the row stays
  /// exactly as it was, and the only thing it does on the way back is check
  /// that the card is still in view.
  bool _focusUnderCover = false;

  /// Runs once the covering page is gone, in case the selection did not come
  /// back here - then the row really has lost it.
  Timer? _uncoverSettle;

  /// Whether the row was told to be somewhere else while a page was over it
  /// with the selection - the show page moving on to the next episode while
  /// the player that played this one is still closing. The selection then
  /// comes back to that place instead of the card it left.
  bool _startMovedUnderCover = false;

  /// The arrows only exist while the pointer is over the row, the way the
  /// dashboard's banner does it — a row you are not pointing at should not be
  /// wearing two buttons.
  /// Only the edge arrows care, and they listen; the row itself - every
  /// poster in it - used to rebuild twice for each pass of the pointer.
  final ValueNotifier<bool> _hovered = ValueNotifier(false);

  /// How much of an item is picture rather than the title under it. The arrows
  /// centre on the picture, which is the band your eye reads as the row.
  ///
  /// Only the arrows listen: it is known once a row has been laid out, and set
  /// as state it built every new row a second time straight after the first -
  /// on a television, which has no arrows, too.
  final ValueNotifier<double> _artworkFraction = ValueNotifier(1.0);


  @override
  void initState() {
    super.initState();
    _measureFirstItem();
    // Only the arrows listen, so a scroll doesn't rebuild the row itself.
    _scrollController.addListener(_updateScrollEdges);
    HorizontalListOverlayTaps._register(this);
    // Asked of the page's scroll without following it.
    final page = context.findAncestorStateOfType<ScrollableState>();
    if (widget.cardWidth != null && (page?.position.isScrollingNotifier.value ?? false)) _turns = _Turns();
  }

  /// Whether there is anything left to scroll to, each way. Notifiers rather
  /// than state: a row of posters has no business rebuilding on every frame of
  /// a scroll just to fade an arrow.
  final ValueNotifier<bool> _canScrollBack = ValueNotifier(false);
  final ValueNotifier<bool> _canScrollOn = ValueNotifier(false);

  void _updateScrollEdges() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    _canScrollBack.value = position.pixels > position.minScrollExtent + 1;
    _canScrollOn.value = position.pixels < position.maxScrollExtent - 1;
  }

  /// Presses on the arrows not yet gone through: on, or back when negative.
  int _nudges = 0;
  bool _nudging = false;

  /// A screenful along: the first card that was not whole comes to the row's
  /// start going on, and to its end going back. Never one skipped over.
  ///
  /// One press after the other, each from where the row then is: a second
  /// quick press used to count from halfway and got nowhere. Where a press
  /// goes is read off the cards as they are laid out, which can each be of
  /// their own width, and those further on only are once the row is there.
  Future<void> _nudge(int direction) async {
    _nudges += direction;
    if (_nudging) return;
    _nudging = true;
    try {
      while (mounted && _nudges != 0 && _scrollController.hasClients) {
        final step = _nudges.sign;
        _nudges -= step;
        final target = _clampToExtent(_nudgeOffset(step));
        await _scrollController.animateTo(
          target,
          duration: Duration(milliseconds: _nudges == 0 ? 250 : 120),
          curve: Curves.easeOutCubic,
        );
        if (!mounted || !_scrollController.hasClients) return;
        // Taken over on the way, by a drag or the wheel: theirs now.
        if ((_scrollController.offset - target).abs() > 1) return;
        if (_nudges != 0) await WidgetsBinding.instance.endOfFrame;
      }
    } finally {
      _nudges = 0;
      _nudging = false;
    }
  }

  double _nudgeOffset(int direction) {
    const slack = 1.0;
    final position = _scrollController.position;
    final from = position.pixels;
    final window = position.viewportDimension - widget.contentPadding.horizontal;
    final cards = _laidOutCards();
    if (direction > 0) {
      for (final (:start, :width) in cards) {
        // One wider than the row is stepped past.
        if (start > from + slack && start + width > from + window + slack) return start;
      }
      return from + window;
    }
    for (final (:start, :width) in cards.reversed) {
      if (start >= from - slack) continue;
      // As many of its width as fit with it at the row's end: those before it
      // may not be laid out.
      final pitch = width + contentPadding;
      final fit = ((window + contentPadding + slack) ~/ pitch).clamp(1, widget.items.length);
      return start + pitch - fit * pitch;
    }
    return from - window;
  }

  /// Where the cards now laid out begin in the row, and how wide they are.
  List<({double start, double width})> _laidOutCards() {
    RenderSliverMultiBoxAdaptor? sliver;
    void find(RenderObject child) {
      if (sliver != null) return;
      if (child is RenderSliverMultiBoxAdaptor) {
        sliver = child;
      } else {
        child.visitChildren(find);
      }
    }

    _listViewKey.currentContext?.findRenderObject()?.visitChildren(find);
    return [
      for (var child = sliver?.firstChild; child != null; child = sliver!.childAfter(child))
        // Every other child is the gap between two cards.
        if (sliver!.indexOf(child).isEven) (start: sliver!.childScrollOffset(child)!, width: child.size.width),
    ];
  }

  @override
  void didUpdateWidget(covariant HorizontalList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.height != widget.height) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _measureFirstItem();
      });
    }
    // A row whose contents are picked elsewhere - the show page's episodes,
    // where a season is chosen below the row - gets told where to be after it
    // was built, not only when.
    if (widget.startIndex != null && widget.startIndex != oldWidget.startIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToPosition(widget.startIndex!, duration: const Duration(milliseconds: 250));
      });
      // The selection goes along when it is in the row: on a remote the
      // selected card is where you are, and a row that moved on without it
      // left you on the episode you had just watched.
      if (_focusUnderCover) {
        _startMovedUnderCover = true;
      } else if (parentNode.hasFocus && FocusManager.instance.primaryFocus != parentNode) {
        final start = widget.startIndex!;
        _afterLayout(() => _focusItem(start, onFocused: () => _onItemFocused(start)));
      }
    }
    if (!identical(oldWidget.items, widget.items)) _keepSelection(oldWidget);
  }

  /// Where each thing is in the row now, by [HorizontalList.itemId].
  Map<Object, int>? _indexById;
  List<Object?>? _indexedItems;

  Map<Object, int> get _indexes {
    final itemId = widget.itemId;
    if (itemId == null) return const {};
    if (_indexById == null || !identical(_indexedItems, widget.items)) {
      _indexedItems = widget.items;
      _indexById = {for (var index = widget.items.length - 1; index >= 0; index--) itemId(index): index};
    }
    return _indexById!;
  }

  /// The selection stays on the thing it was on when the row is handed new
  /// things - last session's row replaced by this one's, a refresh moving
  /// what was watched last to the front.
  ///
  /// The card itself is kept (see the list's [_ItemKey]s), so a thing that is
  /// still here keeps the selection by itself, wherever it went; it is only
  /// brought back into view. A thing that has gone hands it to the nearest of
  /// its old neighbours that is still here - before its card goes, so the
  /// selection never passes through another row on the way, which would have
  /// scrolled the page there.
  void _keepSelection(HorizontalList oldWidget) {
    final oldId = oldWidget.itemId;
    if (widget.itemId == null || oldId == null) return;
    final held = FocusManager.instance.primaryFocus;
    if (held == null || !parentNode.hasFocus || held == parentNode) return;
    final oldIndex = _indexOfNode(held);
    if (oldIndex < 0 || oldIndex >= oldWidget.items.length) return;
    final indexes = _indexes;

    final stays = indexes[oldId(oldIndex)];
    if (stays != null) {
      if (stays != oldIndex) _afterLayout(() => _revealIndex(stays, duration: const Duration(milliseconds: 250)));
      return;
    }
    if (widget.items.isEmpty) return;

    final nodes = _nodesInRow(parentNode);
    for (var distance = 1; distance < oldWidget.items.length; distance++) {
      for (final neighbour in [oldIndex + distance, oldIndex - distance]) {
        if (neighbour < 0 || neighbour >= oldWidget.items.length) continue;
        final target = indexes[oldId(neighbour)];
        if (target == null) continue;
        final node = nodes.where((n) => _indexOfNode(n) == neighbour).firstOrNull;
        if (node != null) {
          node.requestFocus();
          _afterLayout(() => _revealIndex(target, duration: const Duration(milliseconds: 250)));
        } else {
          // Not built: the row holds the selection until its card is.
          parentNode.requestFocus();
          _afterLayout(() => _focusItem(target, onFocused: () => _onItemFocused(target)));
        }
        return;
      }
    }
    // None of its neighbours is left either: the same place in the new row.
    final target = oldIndex.clamp(0, widget.items.length - 1);
    parentNode.requestFocus();
    _afterLayout(() => _focusItem(target, onFocused: () => _onItemFocused(target)));
  }

  void _afterLayout(VoidCallback action) => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) action();
      });

  /// The first item's card, once it is laid out.
  RenderBox? _firstItemBox() {
    final list = _listViewKey.currentContext;
    if (list == null) return null;
    RenderBox? found;
    void visit(Element element) {
      if (found != null) return;
      final widget = element.widget;
      if (widget is _RailItem) {
        // Not into the cards: an item's own subtree is never another item.
        final box = element.renderObject;
        if (widget.index == 0 && box is RenderBox && box.hasSize) found = box;
        return;
      }
      element.visitChildElements(visit);
    }

    (list as Element).visitChildElements(visit);
    return found;
  }

  @override
  void dispose() {
    HorizontalListOverlayTaps._unregister(this);
    _stopUncoverWatch();
    _turns?.dispose();
    _scrollController.removeListener(_updateScrollEdges);
    _canScrollBack.dispose();
    _canScrollOn.dispose();
    _hovered.dispose();
    _artworkFraction.dispose();
    super.dispose();
  }

  void _measureFirstItem() {
    if (_firstItemWidth != null) return;
    _afterLayout(() {
      final box = _firstItemBox();
      if (box != null) {
        _firstItemWidth = box.size.width;
        _measureArtwork(box);
        // Where the row begins, so it is placed rather than moved: animating
        // this meant every row on a page slid itself into position the moment
        // the page opened, which reads as the page still settling.
        _scrollToPosition(widget.startIndex ?? 0, instant: true);
      }

      // Not from under a dialog or a page on top: the row built while the
      // dialog was up took the selection out of it, the dialog took it back,
      // and the two passed it to and fro.
      if ((FocusProvider.autoFocusOf(context) || widget.autoFocus) &&
          AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad &&
          !_coveredByRoute() &&
          // A row built as the page scrolls it into view does not take the
          // selection from the card the press landed on.
          !pageHasSelection(context)) {
        _focusItem(widget.startIndex ?? 0);
      }
    });
  }

  /// How many items the list builds: the row's own, and the "see all" card
  /// at its end on a remote.
  int get _itemCount =>
      widget.onLabelClick != null && (widget.seeAll || AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad)
          ? widget.items.length + 1
          : widget.items.length;

  /// Which item [node] belongs to, or -1 when it is none of this row's.
  ///
  /// Read off the item it sits in rather than worked out from where it is
  /// drawn: that was a walk through the layout and the scroll offset on every
  /// press, and wrong for a card still sliding into place.
  static int _indexOfNode(FocusNode node) =>
      node.context?.findAncestorWidgetOfExactType<_RailItem>()?.index ?? -1;

  /// Gives the selection to item [index], as soon as the list has built it.
  ///
  /// A list builds only the items near the screen, so one just scrolled to
  /// may have no card yet; it has after the next layout.
  void _focusItem(int index, {bool afterLayout = true, VoidCallback? onFocused}) {
    final node = _nodesInRow(parentNode).where((n) => _indexOfNode(n) == index).firstOrNull;
    if (node != null) {
      node.requestFocus();
      onFocused?.call();
      return;
    }
    if (!afterLayout) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusItem(index, afterLayout: false, onFocused: onFocused);
    });
  }

  /// A press along the row from the last card it has built, towards one it
  /// has not: brings that card in and selects it.
  ///
  /// Pressed quickly, the selection outruns the row's scrolling and reaches
  /// the last card built while the next is still off screen. The row used to
  /// jump all the way back to its start for a press to the left, and do
  /// nothing at all for one to the right. Returns false when there is no
  /// such card - the row's real end.
  bool _focusOffscreen(FocusNode from, int step) {
    final index = _indexOfNode(from);
    final target = index + step;
    if (index == -1 || target < 0 || target >= _itemCount || !_scrollController.hasClients) return false;
    final offset = _revealOffset(target);
    if (offset != null) _scrollController.jumpTo(offset);
    _focusItem(target, onFocused: () => _onItemFocused(target));
    return true;
  }

  /// A card of this row has been moved to with the arrows.
  void _onItemFocused(int index, {int? intervalMillis}) {
    if (index < widget.items.length) widget.onFocused?.call(index);
    // Only as far as it takes - see [_revealOffset]. The selection walks
    // across the cards in view and the row moves once it reaches the last of
    // them.
    _revealIndex(index, duration: _durationForInterval(intervalMillis));
  }

  /// An item that stacks a picture over a title is a column as tall as the
  /// item itself, and its first child is the picture. An item that is all
  /// picture has no such column and keeps the whole height.
  void _measureArtwork(RenderBox item) {
    if (!item.hasSize || item.size.height <= 0) return;

    RenderFlex? column;
    void visit(RenderObject node) {
      if (column != null) return;
      if (node is RenderFlex &&
          node.direction == Axis.vertical &&
          node.hasSize &&
          (node.size.height - item.size.height).abs() < 1) {
        column = node;
        return;
      }
      node.visitChildren(visit);
    }

    item.visitChildren(visit);

    final picture = column?.firstChild;
    if (picture is! RenderBox || !picture.hasSize) return;

    final fraction = (picture.size.height / item.size.height).clamp(0.2, 1.0);
    if (mounted && (fraction - _artworkFraction.value).abs() > 0.01) _artworkFraction.value = fraction;
  }

  final Duration scrollMinDuration = const Duration(milliseconds: 75);
  final Duration scrollMaxDuration = const Duration(milliseconds: 275);

  Duration _durationForInterval(int? intervalMillis) {
    if (intervalMillis == null) return scrollMaxDuration;

    const minInterval = 50;
    const maxInterval = 300;

    final clamped = intervalMillis.clamp(minInterval, maxInterval);
    final t = (clamped - minInterval) / (maxInterval - minInterval);
    final minMs = scrollMinDuration.inMilliseconds;
    final maxMs = scrollMaxDuration.inMilliseconds;
    final ms = (minMs + t * (maxMs - minMs)).round();
    return Duration(milliseconds: ms);
  }

  double _cumulativeOffset(int index) {
    final widthBuilder = widget.itemWidthBuilder;
    if (widthBuilder == null) {
      return index * ((_firstItemWidth ?? 0) + contentPadding);
    }
    double offset = 0;
    for (var i = 0; i < index; i++) {
      offset += widthBuilder(i) + contentPadding;
    }
    return offset;
  }

  /// Where the row is actually allowed to sit.
  ///
  /// Worth having in one place because every path here sets the offset by hand
  /// - a position outside the extent is not refused, it is sprung back from,
  /// which is the bounce.
  double _clampToExtent(double offset) {
    final position = _scrollController.position;
    return offset.clamp(position.minScrollExtent, position.maxScrollExtent);
  }

  /// Puts the row back inside its extent once the extent is known for certain.
  ///
  /// A lazily built list does not know how long it is: until the items are laid
  /// out, [ScrollPosition.maxScrollExtent] is extrapolated from the handful
  /// that are. Landing on the last episode of a show means jumping to that
  /// estimate, and when the real items turn out a little narrower than the
  /// guess, the position we jumped to is suddenly past the end - so the row
  /// springs back, having appeared to overshoot.
  void _settleWithinExtent() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      if (position.pixels > position.maxScrollExtent || position.pixels < position.minScrollExtent) {
        _scrollController.jumpTo(_clampToExtent(position.pixels));
      }
    });
  }

  /// How wide item [index] is, by the same reckoning as [_cumulativeOffset].
  double _itemWidth(int index) => widget.itemWidthBuilder?.call(index) ?? _firstItemWidth ?? 0;

  /// The offset that brings item [index] whole into the row, or null when it
  /// already is.
  ///
  /// As little as it takes, and only when it takes anything: a card past the
  /// end of the row comes in to sit at that end, a card past the start at
  /// that start, and a card already in view leaves the row where it is. The
  /// selection used to be scrolled to the start of the row on every press, so
  /// it lived at the left edge and every step moved the whole row under it.
  /// Now it walks across the cards you can see, and the row only starts to
  /// move once it reaches the last of them - and stays where it is when the
  /// selection is simply given back to a card that never left the screen.
  ///
  /// "In view" is the row's own padded window. Nothing is clipped at its
  /// edges, so a card just outside it is still drawn - under the side bar at
  /// the start, cut by the window at the end - but it is not one you would
  /// call on screen.
  double? _revealOffset(int index) {
    if (_firstItemWidth == null || !_scrollController.hasClients) return null;
    final position = _scrollController.position;
    final window = position.viewportDimension - widget.contentPadding.horizontal;
    final start = _cumulativeOffset(index);
    final end = start + _itemWidth(index);
    final pixels = position.pixels;
    const slack = 0.5;

    final double target;
    if (end - start > window || start < pixels - slack) {
      target = start;
    } else if (end > pixels + window + slack) {
      target = end - window;
    } else {
      return null;
    }
    final clamped = _clampToExtent(target);
    return (clamped - pixels).abs() <= slack ? null : clamped;
  }

  /// Brings item [index] into view if it is not, see [_revealOffset].
  Future<void> _revealIndex(int index, {Duration? duration}) async {
    final target = _revealOffset(index);
    if (target == null) return;
    await _animateTo(target, duration: duration);
  }

  Future<void> _scrollToPosition(int index, {Duration? duration, bool instant = false}) async {
    if (_firstItemWidth == null || !_scrollController.hasClients) return;
    await _animateTo(_clampToExtent(_cumulativeOffset(index)), duration: duration, instant: instant);
  }

  Future<void> _animateTo(double target, {Duration? duration, bool instant = false}) async {
    if (!_scrollController.hasClients) return;

    if (instant) {
      _scrollController.jumpTo(target);
    } else {
      await followScroll(_scrollController.position, target, duration: duration ?? scrollMaxDuration);
    }
    _settleWithinExtent();
  }

  @override
  Widget build(BuildContext context) => RouteOf(onRoute: (route) => _route = route, child: _row(context));

  Widget _row(BuildContext context) {
    final hasPointer = AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer;
    // The extents aren't known until the list has laid out once.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updateScrollEdges();
    });
    final titleBarWidget = HorizontalListTitleBar(
      contentPadding: widget.contentPadding,
      label: widget.label,
      subtext: widget.subtext,
      onLabelClick: widget.onLabelClick,
      titleActions: widget.titleActions,
      trailingTitleActions: widget.trailingTitleActions,
    );
    final hasLabel = widget.label != null || widget.titleActions.isNotEmpty || widget.trailingTitleActions.isNotEmpty;
    return RepaintBoundary(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (hasLabel && widget.titleActionsPosition == VerticalDirection.up) titleBarWidget,
          FocusRow(
            focusNode: parentNode,
            traversalPolicy: HorizontalRailFocus(
              parentNode: parentNode,
              focusOffscreen: _focusOffscreen,
              onFocused: (node, {int? intervalMillis}) {
                lastFocused = node;
                final index = _indexOfNode(node);
                if (index != -1) _onItemFocused(index, intervalMillis: intervalMillis);
              },
            ),
            onFocusChange: (value) {
              if (value) _turns?.all();
              if (!value) {
                if (hasFocus && _coveredByRoute()) {
                  // A page over this one has the selection for now. Nothing
                  // here changes; see [_focusUnderCover].
                  _focusUnderCover = true;
                  _watchForUncover();
                  return;
                }
                _stopUncoverWatch();
                hasFocus = false;
                widget.onFocusChange?.call(false);
                return;
              }
              if (_focusUnderCover) {
                // Back from under the page. The widget above never heard the
                // selection leave, so it does not hear it return either; the
                // card is only checked to be in view, which it will be unless
                // the page changed under the cover.
                final start = _startMovedUnderCover ? widget.startIndex : null;
                _stopUncoverWatch();
                if (start != null) {
                  // Straight away, from here: by the next frame the route
                  // has put the selection back on the card it left.
                  hasFocus = true;
                  _focusItem(start, onFocused: () => _onItemFocused(start));
                  return;
                }
                hasFocus = false;
              } else {
                widget.onFocusChange?.call(true);
              }
              if (hasFocus) return;
              hasFocus = true;
              _settleOnSelection();
            },
            onGroupFocused: (groupNode) => _settleOnSelection(),
            child: MouseRegion(
              onEnter: (event) => _hovered.value = true,
              onExit: (event) => _hovered.value = false,
              child: SizedBox(
                height: widget.height ?? horizontalListHeight(context, ref, dominantRatio: widget.dominantRatio),
                child: Stack(
                  children: [
                    ListView.separated(
                      key: _listViewKey,
                      controller: _scrollController,
                      clipBehavior: Clip.none,
                      scrollDirection: Axis.horizontal,
                      padding: widget.contentPadding,
                      // Three items ahead rather than one: a row flicked
                      // hard used to arrive at posters that had not started
                      // loading until they were already in view.
                      scrollCacheExtent: ScrollCacheExtent.pixels((_firstItemWidth ?? 250) * 3),
                      // The cards found again by what they show; see
                      // [HorizontalList.itemId].
                      findItemIndexCallback:
                          widget.itemId == null ? null : (key) => key is _ItemKey ? _indexes[key.id] : null,
                      itemBuilder: (context, index) {
                        if (index == widget.items.length) {
                          return _RailItem(
                            index: index,
                            child: PosterPlaceHolder(
                              onTap: widget.onLabelClick ?? () {},
                              aspectRatio: widget.dominantRatio ?? AdaptiveLayout.poster(context).ratio,
                            ),
                          );
                        }
                        final child = widget.itemBuilder(context, index);
                        // Keyed by which item it is, not by where it sits.
                        //
                        // The cards carry a key of their own - see [PosterRow] -
                        // but it used to sit on the child of an unkeyed
                        // Container, and a list matches the children it is
                        // handed. Matching by position, the row could only
                        // rebuild: every update - the server saying an episode's
                        // progress changed, a row coming back with the same
                        // films in a different order - threw away the cards and
                        // built new ones. New cards are new state and new focus
                        // nodes, so anything the row was holding, the selection
                        // included, went with them. Keyed here, the list moves
                        // the cards it already has and they survive the update.
                        //
                        // Found again by that key when a refresh moves them, too
                        // (see [HorizontalList.itemId]): a list keeps a child
                        // by its key only when it is told where that key has
                        // gone, and otherwise matches the children by place.
                        final itemId = widget.itemId;
                        return KeyedSubtree(
                          key: itemId != null ? _ItemKey(itemId(index)) : child.key ?? ValueKey(index),
                          child: _RailItem(
                            index: index,
                            child: switch (_turns) {
                              final turns? => _InTurn(turns: turns, width: widget.cardWidth!, child: child),
                              null => child,
                            },
                          ),
                        );
                      },
                      separatorBuilder: (context, index) => SizedBox(width: contentPadding),
                      itemCount: _itemCount,
                    ),
                    // At the ends of the row rather than in a card next to the
                    // title: they point at the content they scroll, and they are
                    // out of the way of whatever sits in the screen's corner.
                    if (widget.showScrollControls && widget.items.length > 1 && hasPointer) ...[
                      _EdgeArrow(
                        alignment: Alignment.centerLeft,
                        inset: widget.contentPadding.left,
                        artworkFraction: _artworkFraction,
                        icon: IconsaxPlusLinear.arrow_left_1,
                        visible: _canScrollBack,
                        hovered: _hovered,
                        onTap: () => _nudge(-1),
                      ),
                      _EdgeArrow(
                        alignment: Alignment.centerRight,
                        inset: widget.contentPadding.right,
                        artworkFraction: _artworkFraction,
                        icon: IconsaxPlusLinear.arrow_right_3,
                        visible: _canScrollOn,
                        hovered: _hovered,
                        onTap: () => _nudge(1),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (hasLabel && widget.titleActionsPosition == VerticalDirection.down) titleBarWidget,
        ],
      ),
    );
  }

  /// The selection has arrived in this row: settle it on a card, bring that
  /// card into view and tell the page.
  ///
  /// Whatever actually holds the selection keeps it. This used to decide for
  /// itself which of its cards ought to be selected - its own [lastFocused],
  /// or failing that whichever card was first fully in view - and then request
  /// focus on it. Coming back from a pushed page the selection is already on
  /// the right card, so that took it away again: onto the card before, or onto
  /// whatever the scroll offset had left at the left edge, which is why it
  /// landed one along or a row off. Geometry only when nothing here is
  /// selected, which is what that fallback was written for: arriving from
  /// another row.
  ///
  /// Every step of this leaves a row alone that is already right, so it is
  /// safe to arrive at twice - the group node and the row's own focus change
  /// both call it.
  void _settleOnSelection() {
    // Nothing to settle under a dialog or a page on top; see [_focusUnderCover].
    if (_coveredByRoute()) return;
    final nodesOnSameRow = _nodesInRow(parentNode);
    if (_selectionHeldElsewhere(nodesOnSameRow)) return;
    final held = FocusManager.instance.primaryFocus;
    final currentNode = (held != null && nodesOnSameRow.contains(held))
        ? held
        : nodesOnSameRow.contains(lastFocused)
            ? lastFocused
            : _firstFullyVisibleNode(context, nodesOnSameRow);
    if (currentNode == null) return;

    lastFocused = currentNode;
    final index = _indexOfNode(currentNode);
    if (index != -1 && index < widget.items.length) widget.onFocused?.call(index);
    final revealAlignment = widget.revealAlignment;
    if (revealAlignment != null) context.ensureVisible(alignment: revealAlignment);
    // Into view as well as selected: the card a row remembers is often the one
    // the page opened on, which the row has since been scrolled away from.
    // Only if it is out of view, though - a card that never left the screen
    // is not moved, see [_revealOffset].
    if (index != -1) _revealIndex(index, duration: const Duration(milliseconds: 250));
    currentNode.requestFocus();
  }

  /// Whether a page has been pushed over the one this row is on.
  ///
  /// Every navigator on the way up, not only the nearest: a details page is
  /// pushed on the tab's own navigator, a dialog or the player on the root's,
  /// and either takes the selection away from here for a while.
  bool _coveredByRoute() {
    // A row a list has set aside is still mounted but no longer in the tree,
    // and asking such an element for its route throws. Not live, not covered:
    // the selection is treated as gone, which for a row that is going is right.
    if (!mounted || (context as Element).renderObject?.attached != true) return false;
    var route = _route;
    while (route != null) {
      if (!route.isCurrent) return true;
      final navigatorContext = route.navigator?.context;
      route = navigatorContext == null ? null : ModalRoute.of(navigatorContext);
    }
    return false;
  }

  /// Listens for the covering page to go, see [_focusUnderCover].
  void _watchForUncover() {
    // Once, however often this is asked: removeListener takes off one
    // registration per call, so a second one would outlive the stop.
    FocusManager.instance.removeListener(_onFocusWhileCovered);
    FocusManager.instance.addListener(_onFocusWhileCovered);
  }

  void _stopUncoverWatch() {
    _focusUnderCover = false;
    _startMovedUnderCover = false;
    _uncoverSettle?.cancel();
    _uncoverSettle = null;
    FocusManager.instance.removeListener(_onFocusWhileCovered);
  }

  void _onFocusWhileCovered() {
    if (!mounted) {
      _stopUncoverWatch();
      return;
    }
    if (_coveredByRoute()) return;
    // The page on top has gone. The selection is on its way back here - the
    // route hands it to its scope, and the navigator's observer puts it on the
    // card it left - but not in this very frame. Long enough for a transition
    // to finish; if the selection has not come back by then it went somewhere
    // else, and this row lost it after all.
    FocusManager.instance.removeListener(_onFocusWhileCovered);
    _uncoverSettle?.cancel();
    _uncoverSettle = Timer(const Duration(milliseconds: 700), () {
      _uncoverSettle = null;
      if (!mounted || !_focusUnderCover) return;
      _focusUnderCover = false;
      if (parentNode.hasFocus) return;
      hasFocus = false;
      widget.onFocusChange?.call(false);
    });
  }

  /// Whether the selection is already on a card that is not one of ours.
  ///
  /// Every row hears about the selection arriving on the page, not only the row
  /// it arrived in. A row that does not have it used to carry on and hand the
  /// selection to its own remembered card anyway - so coming back from a pushed
  /// page, the right card was selected and then a row further up took it. A row
  /// with no claim leaves it alone.
  bool _selectionHeldElsewhere(List<FocusNode> nodesOnSameRow) {
    final held = FocusManager.instance.primaryFocus;
    if (held == null || nodesOnSameRow.contains(held)) return false;
    return held.context?.findAncestorWidgetOfExactType<PosterWidget>() != null;
  }
}

/// A card's key in its row: which thing it shows; see [HorizontalList.itemId].
class _ItemKey extends LocalKey {
  const _ItemKey(this.id);

  final Object id;

  @override
  bool operator ==(Object other) => other is _ItemKey && other.id == id;

  @override
  int get hashCode => Object.hash(_ItemKey, id);
}

/// Lets the cards of a new row come a few a frame.
///
/// A row is built before it is in view, as the page scrolls towards it, and
/// all its cards in one frame held a television up for some 90 ms at every
/// row. A page that opens has its rows whole at once, as it always had.
class _Turns extends ChangeNotifier {
  static const _perFrame = 2;

  int _asked = 0;
  int _let = _perFrame;
  bool _waiting = false, _gone = false;

  /// All of them had their turn: what comes in from here on, as the row is
  /// scrolled along, is there at once.
  bool _done = false;

  /// A card's place in the queue, in the order they are built.
  int take() {
    final turn = _asked++;
    if (!has(turn)) _next();
    return turn;
  }

  bool has(int turn) => _done || turn < _let;

  void _next() {
    if (_waiting) return;
    _waiting = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _waiting = false;
        if (_gone || _done) return;
        _let += _perFrame;
        _done = _let >= _asked;
        notifyListeners();
        if (!_done) _next();
      })
      ..ensureVisualUpdate();
  }

  /// The selection is here: every card at once, for it to go to.
  void all() {
    if (_done) return;
    _done = true;
    notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }
}

/// A card that waits for its turn, its place kept.
class _InTurn extends StatefulWidget {
  const _InTurn({required this.turns, required this.width, required this.child});

  final _Turns turns;
  final double width;
  final Widget child;

  @override
  State<_InTurn> createState() => _InTurnState();
}

class _InTurnState extends State<_InTurn> {
  late final int _turn = widget.turns.take();
  late bool _here = widget.turns.has(_turn);

  @override
  void initState() {
    super.initState();
    if (!_here) widget.turns.addListener(_look);
  }

  void _look() {
    if (!widget.turns.has(_turn)) return;
    widget.turns.removeListener(_look);
    setState(() => _here = true);
  }

  @override
  void dispose() {
    if (!_here) widget.turns.removeListener(_look);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _here ? widget.child : SizedBox(width: widget.width);
}

/// One item of the row, carrying which item it is, so a card's focus node
/// can tell its index by looking up rather than by measuring.
class _RailItem extends StatelessWidget {
  final int index;
  final Widget child;

  const _RailItem({required this.index, required this.child});

  @override
  Widget build(BuildContext context) => child;
}

FocusNode? _firstFullyVisibleNode(
  BuildContext context,
  List<FocusNode> nodes,
) {
  if (nodes.isEmpty) return null;
  final isRtl = Directionality.of(context) == TextDirection.rtl;

  final scrollable = Scrollable.of(context);

  final viewportBox = scrollable.context.findRenderObject() as RenderBox;
  final viewportSize = viewportBox.size;

  for (final node in isRtl ? nodes.reversed : nodes) {
    final renderObj = node.context?.findRenderObject();
    if (renderObj is RenderBox) {
      final topLeft = renderObj.localToGlobal(Offset.zero, ancestor: viewportBox);
      final bottomRight = renderObj.localToGlobal(renderObj.size.bottomRight(Offset.zero), ancestor: viewportBox);

      final nodeRect = Rect.fromPoints(topLeft, bottomRight);

      final fullyVisible = nodeRect.left >= 0 &&
          nodeRect.right <= viewportSize.width &&
          nodeRect.top >= 0 &&
          nodeRect.bottom <= viewportSize.height;

      if (fullyVisible) {
        return node;
      }
    }
  }

  return isRtl ? nodes.lastOrNull : nodes.firstOrNull;
}

List<FocusNode> _nodesInRow(FocusNode parentNode) {
  // Measured once each: where a card is on screen is worked out through
  // everything above it, and sorting by it asked at every comparison.
  final across = {
    for (final node in parentNode.descendants)
      if (node.canRequestFocus && isLiveFocusNode(node)) node: node.rect.center.dx,
  };
  return across.keys.toList()..sort((a, b) => across[a]!.compareTo(across[b]!));
}

class HorizontalRailFocus extends WidgetOrderTraversalPolicy {
  final FocusNode parentNode;
  final void Function(FocusNode node, {int? intervalMillis}) onFocused;

  /// Moves on from [node] by [step] items to one the row has not built yet,
  /// see [_HorizontalListState._focusOffscreen]; false at the row's end.
  final bool Function(FocusNode node, int step) focusOffscreen;
  static DateTime? _lastMoveTime;
  static TraversalDirection? _lastDirection;

  HorizontalRailFocus({
    required this.parentNode,
    required this.onFocused,
    required this.focusOffscreen,
  });

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    final isRtl = Directionality.of(currentNode.context!) == TextDirection.rtl;
    final towardsSidebar = isRtl ? TraversalDirection.right : TraversalDirection.left;
    final rowNodes = _nodesInRow(parentNode);
    final index = rowNodes.indexOf(currentNode);
    if (index == -1) return false;

    if (direction == TraversalDirection.left) {
      if (index == 0) {
        // The first card built is not always the row's first: off its edge
        // there may be cards still to come, which go before the side bar.
        if (focusOffscreen(currentNode, isRtl ? 1 : -1)) return true;
        if (direction == towardsSidebar) {
          lastMainFocus = currentNode;
          if (focusNavBar()) return true;
        }
        return false;
      }

      final target = rowNodes[index - 1];
      final now = DateTime.now();
      final interval = _lastMoveTime == null || _lastDirection != TraversalDirection.left
          ? null
          : now.difference(_lastMoveTime!).inMilliseconds;
      _lastMoveTime = now;
      _lastDirection = TraversalDirection.left;

      target.requestFocus();
      onFocused(target, intervalMillis: interval);
      return true;
    }

    if (direction == TraversalDirection.right) {
      if (index < rowNodes.length - 1) {
        final target = rowNodes[index + 1];
        final now = DateTime.now();
        final interval = _lastMoveTime == null || _lastDirection != TraversalDirection.right
            ? null
            : now.difference(_lastMoveTime!).inMilliseconds;
        _lastMoveTime = now;
        _lastDirection = TraversalDirection.right;

        target.requestFocus();
        onFocused(target, intervalMillis: interval);
      } else if (focusOffscreen(currentNode, isRtl ? -1 : 1)) {
        return true;
      } else if (direction == towardsSidebar) {
        lastMainFocus = currentNode;
        if (focusNavBar()) return true;
      }
      return true;
    }

    // Up or down: out of the row, by the page's own search - geometry over
    // live nodes only. Flutter's search weighed the stale nodes a list
    // leaves behind: it threw on them in a debug build, and in a release one
    // could land on something that is not on screen, which is how down off
    // the dashboard's first row went nowhere.
    if (direction == TraversalDirection.up || direction == TraversalDirection.down) {
      return pageVerticalMove(currentNode, direction);
    }
    return super.inDirection(currentNode, direction);
  }
}

/// A scroll arrow at one end of a row, over the content it scrolls.
///
/// The same button, inset and fade the dashboard's banner uses, so the two
/// read as one control rather than two takes on the same idea. It appears
/// while the pointer is over the row, and only on the side there is something
/// left to scroll to.
class _EdgeArrow extends StatefulWidget {
  const _EdgeArrow({
    required this.alignment,
    required this.inset,
    required this.artworkFraction,
    required this.icon,
    required this.visible,
    required this.hovered,
    required this.onTap,
  });

  final Alignment alignment;

  /// The row's own padding. The list is inset by it but this stack is not, so
  /// without it the left arrow sits under the navigation rail, which draws over
  /// the body — visible only as an arrow that does nothing.
  final double inset;

  /// How much of the item is picture. The arrow centres on that rather than on
  /// the cell, so it does not ride low against the title underneath.
  final ValueListenable<double> artworkFraction;
  final IconData icon;
  final ValueListenable<bool> visible;
  final ValueListenable<bool> hovered;
  final VoidCallback onTap;

  @override
  State<_EdgeArrow> createState() => _EdgeArrowState();
}

class _EdgeArrowState extends State<_EdgeArrow> {
  /// How long after a press the arrow's place still takes presses once the
  /// arrow itself is gone.
  static const _holdFor = Duration(milliseconds: 700);

  /// Just pressed. At the row's end the arrow goes from under the mouse, and
  /// one more quick press then opened the card it had been lying over.
  bool _held = false;
  Timer? _release;

  void _hold() {
    _release?.cancel();
    _release = Timer(_holdFor, () => setState(() => _held = false));
    if (!_held) setState(() => _held = true);
  }

  void _press() {
    _hold();
    widget.onTap();
  }

  @override
  void dispose() {
    _release?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final EdgeInsets padding = EdgeInsets.only(
      left: widget.alignment == Alignment.centerLeft ? widget.inset + 16 : 16,
      right: widget.alignment == Alignment.centerRight ? widget.inset + 16 : 16,
    );
    final held = _held;
    return ValueListenableBuilder<double>(
      valueListenable: widget.artworkFraction,
      builder: (context, fraction, child) => Align(
        alignment: Alignment(widget.alignment.x, fraction - 1),
        child: child,
      ),
      child: ListenableBuilder(
        listenable: Listenable.merge([widget.visible, widget.hovered]),
        builder: (context, child) {
          final show = widget.visible.value && widget.hovered.value;
          // Pressable once it is there, not once it has been asked for: the
          // arrow lies over the first and last poster of the row, and for the
          // quarter second it spent fading in it took the press meant for
          // them.
          return TweenAnimationBuilder<double>(
            tween: Tween<double>(end: show ? 1 : 0),
            duration: const Duration(milliseconds: 250),
            child: child,
            builder: (context, opacity, child) => IgnorePointer(
              ignoring: opacity < 1 && !held,
              child: Opacity(opacity: opacity, child: child),
            ),
          );
        },
        child: Padding(
          padding: padding,
          child: PictureArrowButton(icon: widget.icon, onTap: _press),
        ),
      ),
    );
  }
}
