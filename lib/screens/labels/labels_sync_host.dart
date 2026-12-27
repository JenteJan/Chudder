import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';

/// Keeps the labels the same on every device while the app is open: looks as
/// it starts, as it comes to the front, as the connection is back and every
/// [every], and hands over what is still waiting when it goes.
class LabelsSyncHost extends ConsumerStatefulWidget {
  const LabelsSyncHost({required this.child, super.key});

  final Widget child;

  static const every = Duration(minutes: 10);

  @override
  ConsumerState<LabelsSyncHost> createState() => _LabelsSyncHostState();
}

class _LabelsSyncHostState extends ConsumerState<LabelsSyncHost> {
  late final AppLifecycleListener _lifecycle;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: _sync,
      onHide: () {
        if (ref.read(labelsProvider.notifier).waiting) _sync();
      },
    );
    _timer = Timer.periodic(LabelsSyncHost.every, (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) _sync();
    });
    // As soon as this account's are read, and again for another account.
    ref.listenManual(labelsReadyProvider, (_, ready) {
      if (ready) _sync();
    }, fireImmediately: true);
    ref.listenManual(offlineStateProvider, (_, offline) {
      if (!offline) _sync();
    });
    // Kept for as long as Home is, whether or not something shows them.
    ref.listenManual(labelsProvider, (_, _) {});
  }

  void _sync() {
    // Not while providers are being worked out.
    Future.microtask(() {
      if (mounted) ref.read(labelsProvider.notifier).sync().ignore();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
