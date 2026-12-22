import 'package:flutter/material.dart';

/// Hands the route [child] is on to [onRoute], and is the only thing built
/// again when that route changes - as it does whenever a page opens over it or
/// closes.
///
/// `ModalRoute.of(context)`, asked by a state with its own context to find out
/// whether it is covered, makes that whole widget depend on the route: from
/// then on everything it builds is built again for every page opened over it,
/// in the very frame the new page has to be built in.
class RouteOf extends StatelessWidget {
  const RouteOf({required this.onRoute, required this.child, super.key});

  final ValueChanged<ModalRoute<dynamic>?> onRoute;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    onRoute(ModalRoute.of(context));
    return child;
  }
}
