import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:chudder/routes/auto_router.dart';

/// Provider for the global AutoRouter instance
/// Set from main.dart after initialization
final routerProvider = StateProvider<AutoRouter?>((ref) => null);

/// Get the navigator key from the router for pushing routes without context
GlobalKey<NavigatorState>? getNavigatorKey(Ref ref) {
  return ref.read(routerProvider)?.navigatorKey;
}

/// Where the sheet [name] opened from [context] is hosted, or null when it
/// should not open.
///
/// The floating window and the mini bar over a details page live in an
/// overlay above the router, where there is no Navigator: a sheet opened from
/// there threw, and the button seemed to do nothing. Those get the app's own
/// navigator. And as the window stays above the sheets it opens, its buttons
/// stay pressable: a sheet from there takes the place of the one that is up
/// rather than stacking on it, and the same sheet again stays as it is
/// (null) instead of opening a second copy.
BuildContext? sheetHost(BuildContext context, {required String name}) {
  if (Navigator.maybeOf(context, rootNavigator: true) != null) return context;
  final navigator = ProviderScope.containerOf(context, listen: false).read(routerProvider)?.navigatorKey.currentState;
  if (navigator == null) return null;
  Route<dynamic>? top;
  navigator.popUntil((route) {
    top = route;
    return true;
  });
  if (top?.settings.name == name) return null;
  navigator.popUntil((route) => route is! PopupRoute);
  return navigator.context;
}
