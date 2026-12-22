import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/screens/library_search/widgets/alphabet_scrubber.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_body.dart';
import 'package:chudder/widgets/keyboard/on_screen_keyboard.dart';
import 'package:chudder/widgets/navigation_scaffold/components/side_navigation_bar.dart';

class GridFocusTraveler extends ConsumerStatefulWidget {
  final int currentIndex;
  final int itemCount;
  final Function(BuildContext context, int selectedIndex, int index) itemBuilder;
  final SliverGridDelegate gridDelegate;

  /// What each cell shows, as a key: a cell keeps its state - its picture,
  /// already loaded - when the items move, as when a search typed further
  /// drops some results and the rest close up. Without it a cell belongs to
  /// its place in the grid.
  final Key Function(int index)? itemKey;

  /// Whether more items are on their way under the last row: down waits there
  /// for them, instead of leaving for what stands below the grid only until
  /// they are in.
  final bool Function()? moreComing;

  const GridFocusTraveler({
    this.itemKey,
    this.moreComing,
    this.currentIndex = 0,
    required this.itemCount,
    required this.itemBuilder,
    required this.gridDelegate,
    super.key,
  });

  @override
  ConsumerState<GridFocusTraveler> createState() => _GridFocusTravelerState();
}

class _GridFocusTravelerState extends ConsumerState<GridFocusTraveler> {
  late int selectedIndex = widget.currentIndex;
  bool _initializedFocus = false;

  @override
  Widget build(BuildContext context) {
    return FocusTraversalGroup(
      policy: GridFocusTravelerPolicy(
        onChanged: (value) {
          selectedIndex = value;
        },
        moreComing: widget.moreComing,
      ),
      child: Builder(
        builder: (context) {
          if (!_initializedFocus && AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!context.mounted) return;
              // The grid takes the selection when its page opens, not when it
              // is built again under a selection already on the page: a filter
              // that empties the grid and then fills it again - Favourites
              // with none, then "not favourites" - dragged the selection off
              // the chip that was pressed and onto the first card.
              if (_selectionElsewhereOnPage(context)) {
                _initializedFocus = true;
                return;
              }
              final parent = Focus.of(context);
              final nodes = _childNodes(parent).nodes;
              if (nodes.isNotEmpty) {
                nodes.first.requestFocus();
                setState(() {
                  selectedIndex = 0;
                  _initializedFocus = true;
                });
              }
            });
          }

          final keys = _keys();
          return SliverGrid.builder(
            gridDelegate: widget.gridDelegate,
            itemCount: widget.itemCount,
            findChildIndexCallback: keys == null ? null : (key) => keys[key],
            itemBuilder: (context, index) {
              return FocusProvider(
                key: keys == null ? null : widget.itemKey!(index),
                child: Builder(
                  builder: (context) => widget.itemBuilder(context, selectedIndex, index),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

extension on _GridFocusTravelerState {
  /// Each item's place by its key, or null without keys, or with a key twice
  /// (the same item in two libraries), where places are all there is.
  Map<Key, int>? _keys() {
    final itemKey = widget.itemKey;
    if (itemKey == null) return null;
    final keys = <Key, int>{};
    for (var index = 0; index < widget.itemCount; index++) {
      if (keys.putIfAbsent(itemKey(index), () => index) != index) return null;
    }
    return keys;
  }
}

/// Whether something on the grid's own page already has the selection: a
/// live control on the same route, not the page's scope or a node that is
/// only there to catch keys - or the app's keyboard, over every page.
bool _selectionElsewhereOnPage(BuildContext gridContext) {
  // The app's keyboard is being typed on: results that come in as it types
  // stay where they are, and the keys keep the selection.
  if (isKeyboardOpen.value) return true;
  final focused = FocusManager.instance.primaryFocus;
  final focusedContext = focused?.context;
  if (focused == null || focusedContext == null || !focusedContext.mounted) return false;
  if (focused is FocusScopeNode || focused.skipTraversal || !isLiveFocusNode(focused)) return false;
  final route = ModalRoute.of(gridContext);
  return route != null && ModalRoute.of(focusedContext) == route;
}

/// The grid's cells in reading order: line by line, left to right.
///
/// A line is the cells whose tops lie within half a cell of each other, not
/// the cells in a fixed band. A selected card is drawn a little larger than
/// its neighbours (see [FocusScale]) and its rectangle grows with it, so by
/// top edge alone the selected card sorted first on its line whatever column
/// it was in, and "right" from it went to the card at the start of the line -
/// which then became the selected one and sorted first in its turn; the
/// selection could not get past the second column. Bands of a fixed height
/// were no better: the lift is about the centre of the whole card, the node
/// is only the picture at the top of it, so the picture's centre moves a
/// pixel or two, and a line whose centre sat near a band's edge crossed it.
/// Tolerance in the cell's own size cannot be crossed by a five percent lift.
///
/// With them the grid's columns: the most cards on any line. The grid's
/// delegate decides its columns at layout from its own width, so they are
/// read back from where the cards are rather than handed in at build.
({List<FocusNode> nodes, int columns}) _childNodes(FocusNode node) {
  // Each card's place worked out once: a rectangle is a walk up the whole
  // tree, and asked for in every comparison it cost a television some 100 ms
  // a press, twice what a held button leaves.
  final rects = {
    for (final n in node.descendants)
      if (n.canRequestFocus && isLiveFocusNode(n)) n: n.rect,
  };
  final nodes = rects.keys.toList()..sort((a, b) => rects[a]!.top.compareTo(rects[b]!.top));
  final lines = <FocusNode, int>{};
  var line = 0;
  double? lineTop;
  for (final n in nodes) {
    final rect = rects[n]!;
    if (lineTop == null || rect.top - lineTop > rect.height * 0.5) {
      line++;
      lineTop = rect.top;
    }
    lines[n] = line;
  }
  final perLine = <int, int>{};
  for (final l in lines.values) {
    perLine[l] = (perLine[l] ?? 0) + 1;
  }
  final columns = perLine.values.fold(1, (most, count) => count > most ? count : most);
  nodes.sort((a, b) {
    final dy = lines[a]!.compareTo(lines[b]!);
    return dy != 0 ? dy : rects[a]!.center.dx.compareTo(rects[b]!.center.dx);
  });
  return (nodes: nodes, columns: columns);
}

class GridFocusTravelerPolicy extends WidgetOrderTraversalPolicy {
  final Function(int value) onChanged;
  final bool Function()? moreComing;

  GridFocusTravelerPolicy({
    required this.onChanged,
    this.moreComing,
  });

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    final parent = currentNode.parent;
    if (parent == null) {
      return super.inDirection(currentNode, direction);
    }

    final (:nodes, columns: crossAxisCount) = _childNodes(parent);

    final current = nodes.indexOf(currentNode);
    if (current == -1) {
      return super.inDirection(currentNode, direction);
    }

    final itemCount = nodes.length;
    final row = current ~/ crossAxisCount;
    final col = current % crossAxisCount;
    final rowCount = (itemCount / crossAxisCount).ceil();

    int? next;
    switch (direction) {
      case TraversalDirection.left:
        if (col > 0) next = current - 1;
        break;
      case TraversalDirection.right:
        if (col < crossAxisCount - 1 && current + 1 < itemCount) {
          next = current + 1;
        }
        break;
      case TraversalDirection.up:
        if (row > 0) next = current - crossAxisCount;
        break;
      case TraversalDirection.down:
        if (row < rowCount - 1) {
          final candidate = current + crossAxisCount;
          if (candidate < itemCount) next = candidate;
        }
        break;
    }

    if (next != null) {
      final target = nodes[next];
      target.requestFocus();
      onChanged(next);
      return true;
    }

    if (direction == TraversalDirection.left && col == 0) {
      lastMainFocus = currentNode;
      focusNavBar();
      return true;
    }

    // Off the right edge is the letter strip, when this grid's page has one.
    if (direction == TraversalDirection.right) {
      final strip = alphabetScrubberNodeFor(currentNode);
      if (strip != null) {
        lastMainFocus = currentNode;
        strip.requestFocus();
        return true;
      }
    }

    if (direction == TraversalDirection.down && (moreComing?.call() ?? false)) return true;

    // Out of the grid - up to the search row, down past its last line - by
    // the page's own search, over live nodes only. Flutter's search weighed
    // the stale nodes a list leaves behind, and could land on one that is not
    // on screen.
    if (direction == TraversalDirection.up || direction == TraversalDirection.down) {
      return pageVerticalMove(currentNode, direction);
    }
    return super.inDirection(currentNode, direction);
  }
}
