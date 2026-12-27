import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';

/// Calls [onReturn] when the app is in front again after it was out of sight:
/// behind another app, the television's home screen or minimised. A window that
/// only lost the focus was in sight all along.
class AppReturn {
  AppReturn(this.onReturn) {
    _listener = AppLifecycleListener(
      onHide: () => _away = true,
      onResume: () {
        if (!_away) return;
        _away = false;
        final last = _last;
        if (last != null && clock.now().difference(last) < _apart) return;
        _last = clock.now();
        _timer?.cancel();
        _timer = Timer(_settle, onReturn);
      },
    );
  }

  final VoidCallback onReturn;

  /// The connections from before are let go of as the app comes back; asked at
  /// that same moment, a question went down with them.
  static const _settle = Duration(milliseconds: 400);

  /// Going back and forth asks once.
  static const _apart = Duration(seconds: 10);

  late final AppLifecycleListener _listener;
  bool _away = false;
  DateTime? _last;
  Timer? _timer;

  void dispose() {
    _timer?.cancel();
    _listener.dispose();
  }
}
