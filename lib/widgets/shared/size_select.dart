import 'package:flutter/widgets.dart';

/// Builds [builder] with something worked out from the window's size, and
/// builds it again only when that something changes.
///
/// Reading [MediaQuery.sizeOf] ties whoever reads it to every pixel of a
/// window being resized: a page that read it at the top of its build to pick
/// a height that, on a desktop, is clamped to the same number anyway was
/// built again in full on every step of the drag - the banner on Home was a
/// thousand widgets a step. Here only this one small widget hears the size;
/// what [builder] makes is built again when [select] gives a different value.
///
/// [builder] runs in a context of its own, so whatever else it depends on
/// (the theme, a provider) still rebuilds it as usual.
class MediaSizeSelect<T> extends StatefulWidget {
  const MediaSizeSelect({
    required this.select,
    required this.builder,
    super.key,
  });

  /// What the builder needs from the size. Compared with `==`.
  final T Function(Size size) select;

  final Widget Function(BuildContext context, T value) builder;

  @override
  State<MediaSizeSelect<T>> createState() => _MediaSizeSelectState<T>();
}

class _MediaSizeSelectState<T> extends State<MediaSizeSelect<T>> {
  _Selected<T>? _built;

  @override
  void didUpdateWidget(MediaSizeSelect<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A new builder may make something different from the same value.
    _built = null;
  }

  @override
  Widget build(BuildContext context) {
    final value = widget.select(MediaQuery.sizeOf(context));
    final built = _built;
    // The same widget as last time when the value is the same: Flutter then
    // leaves everything under it as it was.
    if (built != null && built.value == value) return built;
    return _built = _Selected<T>(value: value, builder: widget.builder);
  }
}

/// [MediaSizeSelect] for the room a widget is given rather than the window:
/// a [LayoutBuilder] whose [builder] runs again only when [select] gives a
/// different value.
///
/// A LayoutBuilder builds again whenever its constraints change - on every
/// step of a window being resized - and what its builder made was built
/// again with it, though most builders only need to know, say, how tall a
/// letter can be, which stops changing once there is room for all of them.
class LayoutSelect<T> extends StatefulWidget {
  const LayoutSelect({required this.select, required this.builder, super.key});

  /// What the builder needs from the constraints. Compared with `==`.
  final T Function(BoxConstraints constraints) select;

  final Widget Function(BuildContext context, T value) builder;

  @override
  State<LayoutSelect<T>> createState() => _LayoutSelectState<T>();
}

class _LayoutSelectState<T> extends State<LayoutSelect<T>> {
  _Selected<T>? _built;

  @override
  void didUpdateWidget(LayoutSelect<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _built = null;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final value = widget.select(constraints);
        final built = _built;
        if (built != null && built.value == value) return built;
        return _built = _Selected<T>(value: value, builder: widget.builder);
      },
    );
  }
}

/// A widget kept by a [State] and made again only when what it is made from
/// changes - [from], compared with `==` (a record of the values it reads).
///
/// Flutter leaves a subtree alone when it is handed the very same widget
/// again, and only then. Inside a build that runs on every step of a window
/// resize - one that lays things out by the window's size - a part that does
/// not move with the size can be kept this way, and is not built again.
/// [forget] when something [build] reads from the context, such as the
/// theme, may have changed: from `didChangeDependencies`.
class KeptWidget<K> {
  K? _from;
  Widget? _built;

  Widget of(K from, Widget Function() build) {
    final built = _built;
    if (built != null && _from == from) return built;
    _from = from;
    return _built = build();
  }

  void forget() => _built = null;
}

class _Selected<T> extends StatelessWidget {
  const _Selected({required this.value, required this.builder, super.key});

  final T value;
  final Widget Function(BuildContext context, T value) builder;

  @override
  Widget build(BuildContext context) => builder(context, value);
}

/// The window's size as it is now, for a callback - a scroll handler, a tap -
/// rather than a build.
///
/// [MediaQuery.sizeOf] called from a callback still subscribes the widget the
/// context belongs to, to every later size change: one scroll and the whole
/// navigation scaffold was built again on every step of every resize after it.
Size mediaSizeNow(BuildContext context) =>
    context.getInheritedWidgetOfExactType<MediaQuery>()?.data.size ?? Size.zero;

/// [child] padded and constrained by what the window's size gives, worked
/// out here, below whoever made [child].
///
/// The child comes in made, so a window being resized builds this thin
/// wrapper again and leaves what is inside it as it was. Read in a page's own
/// build, the size had a resize build the whole page - a detail page's
/// header, its title, buttons and facts - on every step of the drag.
class WindowSized extends StatelessWidget {
  const WindowSized({
    this.padding,
    this.constraints,
    required this.child,
    super.key,
  });

  /// Read with [MediaQuery.sizeOf] and the like on the context given.
  final EdgeInsetsGeometry Function(BuildContext context)? padding;
  final BoxConstraints Function(BuildContext context)? constraints;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    Widget result = child;
    if (constraints case final constraints?) {
      result = ConstrainedBox(constraints: constraints(context), child: result);
    }
    if (padding case final padding?) {
      result = Padding(padding: padding(context), child: result);
    }
    return result;
  }
}
