import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide ConnectionState;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/window_drag_strip.dart';
import 'package:chudder/widgets/full_screen_helpers/full_screen_wrapper.dart';
import 'package:chudder/widgets/shared/status_banners.dart';

/// The glyph Windows uses to say "put the window back to the size it was".
///
/// Drawn rather than picked. Material has no restore glyph: the nearest ones
/// are two offset squares, which is what it uses for copy, and a bar across the
/// top, which reads as a second minimise. This is the shape every other window
/// on the desktop shows - a square with a second one behind it, up and to the
/// right - at the same weight as the plain square it alternates with.
class _RestoreIcon extends StatelessWidget {
  final Color color;
  final double size;

  const _RestoreIcon({required this.color, required this.size});

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _RestoreIconPainter(color)),
      );
}

class _RestoreIconPainter extends CustomPainter {
  final Color color;

  const _RestoreIconPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    // Laid out on a 12x12 grid and scaled, so the proportions hold at any size.
    final unit = size.width / 12;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;

    Offset at(double x, double y) => Offset(x * unit, y * unit);

    // The window in front.
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromPoints(at(1, 4), at(8, 11)), Radius.circular(unit * 0.5)),
      paint,
    );

    // And the one behind it, of which only the top and right edges show.
    canvas.drawPath(
      Path()
        ..moveTo(at(4, 4).dx, at(4, 4).dy)
        ..lineTo(at(4, 2).dx, at(4, 2).dy)
        ..lineTo(at(10, 2).dx, at(10, 2).dy)
        ..lineTo(at(10, 8).dx, at(10, 8).dy)
        ..lineTo(at(8, 8).dx, at(8, 8).dy),
      paint,
    );
  }

  @override
  bool shouldRepaint(_RestoreIconPainter oldDelegate) => oldDelegate.color != color;
}

class DefaultTitleBar extends ConsumerStatefulWidget {
  final String? label;
  final double? height;
  final Brightness? brightness;
  const DefaultTitleBar({this.height = defaultTitleBarHeight, this.label, this.brightness, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _DefaultTitleBarState();
}

class _DefaultTitleBarState extends ConsumerState<DefaultTitleBar> {
  bool hovering = false;

  @override
  Widget build(BuildContext context) {
    if (ref.watch(argumentsStateProvider.select((value) => value.htpcMode))) return const SizedBox.shrink();
    final platform = AdaptiveLayout.of(context).platform;
    if (platform == TargetPlatform.android || platform == TargetPlatform.iOS) return const StatusBanners();

    final theme = Theme.of(context);
    final brightness = widget.brightness ?? theme.brightness;
    final iconColor = theme.colorScheme.onSurface.withValues(alpha: 0.65);

    final surfaceColor = theme.colorScheme.surface;
    final titleBarHeight = widget.height ?? defaultTitleBarHeight;
    // From the window itself, never a copy of its own: this bar used to keep
    // one, fed by `window_manager`'s maximise events, which stop arriving for
    // good after a round trip through full screen from a maximised window. In
    // full screen the button shows the restore glyph - pressing it makes the
    // window smaller, as it does from maximised.
    final windowMode = ref.watch(windowModeProvider);
    final showRestore = windowMode == WindowMode.maximized || windowMode == WindowMode.fullScreen;

    return ExcludeFocus(
      child: MouseRegion(
        onEnter: (event) => setState(() => hovering = true),
        onExit: (event) => setState(() => hovering = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          decoration: BoxDecoration(
              gradient: LinearGradient(
            colors: [
              surfaceColor.withValues(alpha: hovering ? 0.7 : 0),
              surfaceColor.withValues(alpha: 0),
            ],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          )),
          height: titleBarHeight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (!kIsWeb)
                switch (platform) {
                  TargetPlatform.android || TargetPlatform.iOS => SizedBox(height: MediaQuery.paddingOf(context).top),
                  TargetPlatform.windows || TargetPlatform.linux => Container(
                      child: Row(
                        children: [
                          Expanded(
                            child: Container(
                              color: Colors.black.withValues(alpha: 0),
                              child: WindowCaptionArea(
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  mainAxisSize: MainAxisSize.max,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.only(left: 16),
                                      child: DefaultTextStyle(
                                        style: TextStyle(
                                          color: iconColor,
                                          fontSize: 14,
                                        ),
                                        child: Text(widget.label ?? ""),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Container(
                            decoration: BoxDecoration(boxShadow: [
                              BoxShadow(
                                color: surfaceColor.withValues(alpha: 0.5),
                                blurRadius: 32,
                                spreadRadius: 10,
                                offset: const Offset(8, -6),
                              ),
                            ]),
                            child: Row(
                              children: [
                                IconButton(
                                  style: IconButton.styleFrom(
                                      hoverColor: brightness == Brightness.light
                                          ? Colors.black.withValues(alpha: 0.1)
                                          : Colors.white.withValues(alpha: 0.2),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2))),
                                  // Only ever minimises: the window has to be
                                  // on screen for this to be pressed at all,
                                  // and it used to ask whether it was minimised
                                  // in order to decide.
                                  onPressed: fullScreenHelper.minimize,
                                  icon: Transform.translate(
                                    offset: const Offset(0, -2),
                                    child: Icon(
                                      Icons.minimize_rounded,
                                      color: iconColor,
                                      size: 20,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  style: IconButton.styleFrom(
                                    hoverColor: brightness == Brightness.light
                                        ? Colors.black.withValues(alpha: 0.1)
                                        : Colors.white.withValues(alpha: 0.2),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                                  ),
                                  // In full screen this only leaves it. It
                                  // used to start leaving without waiting and
                                  // maximise at the same time, and the two
                                  // window moves raced: the window came back
                                  // maximised with the full-screen frame, its
                                  // title bar - these buttons and the strip
                                  // it is dragged by - off the top of the
                                  // screen.
                                  onPressed: fullScreenHelper.toggleMaximized,
                                  icon: showRestore
                                      ? _RestoreIcon(color: iconColor, size: 19)
                                      : Icon(Icons.crop_square_rounded, color: iconColor, size: 19),
                                ),
                                IconButton(
                                  style: IconButton.styleFrom(
                                    hoverColor: Colors.red,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                  onPressed: () async {
                                    windowManager.close();
                                  },
                                  icon: Transform.translate(
                                    offset: const Offset(0, -2),
                                    child: Icon(
                                      Icons.close_rounded,
                                      color: iconColor,
                                      size: 23,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  TargetPlatform.macOS => const SizedBox.shrink(),
                  _ => Text(widget.label ?? "Chudder"),
                },
              const StatusBanners()
            ],
          ),
        ),
      ),
    );
  }
}
