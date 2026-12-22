import 'dart:async';

import 'package:flutter/material.dart';

/// The cards that say something is on its way to the player, kept by their
/// routes so that closing them closes nothing else.
abstract final class LoadingCards {
  static final Set<DialogRoute<void>> _open = {};
  static Completer<void>? _allGone;

  /// Opens a card over everything, which only [closeAll] or its own button
  /// closes. Completes when it is gone.
  static Future<void> show({
    required BuildContext context,
    required WidgetBuilder builder,
    RouteSettings? routeSettings,
  }) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    final theme = Theme.of(context);
    final route = DialogRoute<void>(
      context: context,
      builder: builder,
      barrierDismissible: false,
      barrierColor: DialogTheme.of(context).barrierColor ?? theme.dialogTheme.barrierColor ?? Colors.black54,
      settings: routeSettings,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
    );
    _open.add(route);
    _allGone ??= Completer<void>();
    try {
      await navigator.push(route);
    } finally {
      _open.remove(route);
      if (_open.isEmpty) {
        _allGone?.complete();
        _allGone = null;
      }
    }
  }

  static void closeAll() {
    for (final route in _open.toList()) {
      final navigator = route.navigator;
      if (navigator == null || !route.isActive) continue;
      // Under something else it goes without its fade, which nobody sees.
      route.isCurrent ? navigator.pop() : navigator.removeRoute(route);
    }
  }

  /// Once what was loading is on screen: the card gone, and the player's page,
  /// which is opened right after it, there. What is shown before that ends up
  /// behind the page.
  static Future<void> settled() async {
    final gone = _allGone;
    if (gone == null) return;
    await gone.future;
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }
}
