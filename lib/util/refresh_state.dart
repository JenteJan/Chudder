import 'package:flutter/material.dart';

class RefreshState extends InheritedWidget {
  final GlobalKey<RefreshIndicatorState> refreshKey;
  final bool refreshAble;

  const RefreshState({
    super.key,
    required this.refreshKey,
    this.refreshAble = true,
    required super.child,
  });

  Future<void> refresh() async {
    if (refreshAble) return await refreshKey.currentState?.show();
    return;
  }

  static RefreshState? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<RefreshState>();
  }

  static RefreshState of(BuildContext context) {
    final RefreshState? result = maybeOf(context);
    return result!;
  }

  @override
  bool updateShouldNotify(RefreshState oldWidget) {
    return refreshKey != oldWidget.refreshKey;
  }
}

extension RefreshContextExtension on BuildContext {
  Future<void> refreshData() async {
    if (!mounted) return;
    await refreshSoon(RefreshState.maybeOf(this));
  }
}

/// Refreshes [state]'s page a moment from now: the server answers with what
/// it had before a change it has only just been told about. Nothing when the
/// page has gone in the meantime.
Future<void> refreshSoon(RefreshState? state) async {
  if (state == null) return;
  await Future.delayed(const Duration(milliseconds: 250));
  await state.refresh();
}
