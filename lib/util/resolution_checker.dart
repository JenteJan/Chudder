import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:screen_retriever/screen_retriever.dart';

import 'package:chudder/widgets/full_screen_helpers/full_screen_helper_desktop.dart';

import 'package:chudder/providers/arguments_provider.dart';

/// In HTPC mode, fills the screen again when the primary display's resolution
/// changes - a television switching modes, say.
///
/// Told by the engine rather than by asking: every desktop embedder passes on
/// a change of displays (WM_DISPLAYCHANGE on Windows) as a metrics change. It
/// used to ask screen_retriever for the primary display every two seconds for
/// as long as the app ran. screen_retriever's own screen events only report a
/// display added or removed, not a new resolution, so they would not do.
class ResolutionChecker extends ConsumerStatefulWidget {
  final Widget child;
  const ResolutionChecker({required this.child, super.key});

  @override
  ConsumerState<ResolutionChecker> createState() => _ResolutionCheckerState();
}

class _ResolutionCheckerState extends ConsumerState<ResolutionChecker> with WidgetsBindingObserver {
  Size? _primarySize;
  List<(int, Size, double)> _displays = const [];
  bool _watching = false;

  static List<(int, Size, double)> _displaysNow() => [
    for (final display in WidgetsBinding.instance.platformDispatcher.displays)
      (display.id, display.size, display.devicePixelRatio),
  ];

  @override
  void initState() {
    super.initState();
    if (!ref.read(argumentsStateProvider).htpcMode) return;
    _watching = true;
    _displays = _displaysNow();
    WidgetsBinding.instance.addObserver(this);
    screenRetriever.getPrimaryDisplay().then((display) => _primarySize ??= display.size);
  }

  @override
  void didChangeMetrics() {
    // Called for every frame of a window being resized as well; only a change
    // in the displays themselves - their size or their scale - is worth
    // asking about the primary one.
    final now = _displaysNow();
    if (listEquals(now, _displays)) return;
    _displays = now;
    _checkPrimary();
  }

  Future<void> _checkPrimary() async {
    final size = (await screenRetriever.getPrimaryDisplay()).size;
    if (!mounted || size == _primarySize) return;
    final hadOne = _primarySize != null;
    _primarySize = size;
    if (hadOne) await FullScreenHelper.refillDisplay();
  }

  @override
  void dispose() {
    if (_watching) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
