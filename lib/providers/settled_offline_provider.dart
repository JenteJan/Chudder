import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/connectivity_provider.dart';

/// How long the app has to be offline without a break before pages built
/// from the server change into their offline form.
///
/// The probe can call a server gone for a few seconds on a lossy network, and
/// the server's own restarts take about as long. Every such moment used to
/// swap Home for the downloads - for most people no rows at all - and back.
const kOfflineLayoutDelay = Duration(seconds: 10);

/// Whether the app has been offline for [kOfflineLayoutDelay] without a break:
/// the offline a page's layout goes by. False again the moment it is online.
///
/// Requests still go by the connectivity state itself; this only decides
/// what is shown.
final settledOfflineProvider = NotifierProvider<SettledOffline, bool>(SettledOffline.new);

class SettledOffline extends Notifier<bool> {
  Timer? _timer;

  @override
  bool build() {
    ref.onDispose(() => _timer?.cancel());
    ref.listen<bool>(connectivityStatusProvider.select((value) => value == ConnectionState.offline), (_, offline) {
      _timer?.cancel();
      _timer = null;
      if (!offline) {
        state = false;
      } else if (!state) {
        _settleLater();
      }
    });
    // Read for the first time while offline: the clock starts now. Whoever
    // reads this has nothing to go on about how long it has been, and taking
    // it for settled would empty the very pages this is here to keep.
    if (ref.read(connectivityStatusProvider) == ConnectionState.offline) _settleLater();
    return false;
  }

  void _settleLater() {
    _timer = Timer(kOfflineLayoutDelay, () {
      _timer = null;
      state = true;
    });
  }
}

/// Whether the app is offline but not yet for [kOfflineLayoutDelay]: what is
/// up stays up, and nothing that would only come back empty is asked for.
bool inOfflineBlip(Ref ref) =>
    ref.read(connectivityStatusProvider) == ConnectionState.offline && !ref.read(settledOfflineProvider);
