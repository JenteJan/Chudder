import 'package:flutter/material.dart';

/// How wide the side rail stands on screen now, 0 while there is none - a
/// phone's bottom bar, the player or a photo over it, or no rail at all.
///
/// Kept by [RailWidthReporter] for the dialogs: they dim the page and leave
/// the rail as it is (see [RailClearScrim]).
final ValueNotifier<double> sideRailWidth = ValueNotifier(0);

/// Tells [sideRailWidth] how wide the rail it wraps is, for as long as it is
/// on screen.
class RailWidthReporter extends StatefulWidget {
  const RailWidthReporter({required this.width, required this.child, super.key});

  /// 0 while the rail is faded out over a full-screen page.
  final double width;
  final Widget child;

  @override
  State<RailWidthReporter> createState() => _RailWidthReporterState();
}

class _RailWidthReporterState extends State<RailWidthReporter> {
  @override
  void initState() {
    super.initState();
    _report();
  }

  @override
  void didUpdateWidget(RailWidthReporter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.width != widget.width) _report();
  }

  // After the frame: a notifier changed during a build would rebuild the
  // dialogs listening in the middle of it.
  void _report() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) sideRailWidth.value = widget.width;
  });

  @override
  void dispose() {
    WidgetsBinding.instance.addPostFrameCallback((_) => sideRailWidth.value = 0);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The dim behind a dialog, drawn by the dialog itself beside the rail
/// rather than by its route over the whole window: opening a dialog darkened
/// the rail with everything else, and the app's way around went out of
/// sight for as long as it was open. The dialog centres in the room beside
/// the rail, where the page it belongs to is.
///
/// Only for a dialog route that brings no dim of its own (barrier colour
/// transparent - see [showTvDialog]); one with its own, or any other route,
/// gets [child] untouched.
class RailClearScrim extends StatelessWidget {
  const RailClearScrim({required this.child, this.hidden = false, super.key});

  final Widget child;

  /// Something covers the rail (the player): dim the whole window.
  final bool hidden;

  /// The dim, as a dialog's barrier has it.
  static const Color color = Colors.black54;

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    if (route is! RawDialogRoute || (route.barrierColor?.a ?? 0) > 0) return child;
    return ValueListenableBuilder<double>(
      valueListenable: sideRailWidth,
      builder: (context, width, _) {
        final rail = hidden ? 0.0 : width;
        final inset = EdgeInsetsDirectional.only(start: rail);
        return Stack(
          fit: StackFit.expand,
          children: [
            Padding(
              padding: inset,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                // Beside the dialog closes it, as the barrier would; over the
                // rail the route's own (clear) barrier does.
                onTap: route.barrierDismissible ? () => Navigator.of(context).maybePop() : null,
                child: const ColoredBox(color: color),
              ),
            ),
            Padding(padding: inset, child: child),
          ],
        );
      },
    );
  }
}
