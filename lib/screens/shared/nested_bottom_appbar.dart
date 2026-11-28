import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

class NestedBottomAppBar extends ConsumerWidget {
  final Widget child;
  const NestedBottomAppBar({required this.child, super.key});

  /// What the bar adds above and below its [child]: the margin around it and
  /// the padding inside it. The safe-area inset comes on top of this.
  static const double verticalChrome = 8 + 6 + 6 + 8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A capsule in the pill looks, like their buttons and the mini player.
    final radius = BorderRadius.circular(ButtonLookData.of(context).pill ? 999 : 24);
    const inner = EdgeInsets.symmetric(vertical: 6);
    return Padding(
      padding: const EdgeInsets.all(8.0).copyWith(bottom: MediaQuery.paddingOf(context).bottom + 8),
      // The look's own panel: frosted glass, classic's tonal slab,
      // spotlight's plain surface. Glass's frost is a live blur, but over a
      // strip this size it costs little even while the page scrolls under
      // it, and the opaque grey slab it had instead read as no glass at all.
      child: LookPanel(
        elevation: 0,
        radius: radius,
        padding: inner,
        child: child,
      ),
    );
  }
}
