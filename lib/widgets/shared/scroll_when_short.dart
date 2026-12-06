import 'package:flutter/widgets.dart';

/// [child] at least as long as the room it is given along [scrollDirection],
/// scrolling when the room is shorter than it is - a side bar's list of
/// destinations in a short window, a detail page's row of genre chips.
///
/// The room comes from a [LayoutBuilder], which builds again whenever the
/// room changes - on every step of a window being resized. [child] is made by
/// whoever uses this, not inside that builder, so it is the same widget each
/// time and is left alone: only the scroll view and its minimum height are
/// built again. Made inside the builder, the whole list was.
class ScrollWhenShort extends StatelessWidget {
  const ScrollWhenShort({
    this.scrollDirection = Axis.vertical,
    this.controller,
    this.hitTestBehavior = HitTestBehavior.opaque,
    this.clipBehavior = Clip.hardEdge,
    required this.child,
    super.key,
  });

  final Axis scrollDirection;
  final ScrollController? controller;
  final HitTestBehavior hitTestBehavior;
  final Clip clipBehavior;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        scrollDirection: scrollDirection,
        controller: controller,
        hitTestBehavior: hitTestBehavior,
        clipBehavior: clipBehavior,
        child: ConstrainedBox(
          constraints: switch (scrollDirection) {
            Axis.vertical => BoxConstraints(minHeight: constraints.maxHeight),
            Axis.horizontal => BoxConstraints(minWidth: constraints.maxWidth),
          },
          child: child,
        ),
      ),
    );
  }
}
