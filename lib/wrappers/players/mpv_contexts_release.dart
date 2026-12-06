import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'package:media_kit/generated/libmpv/bindings.dart' as generated;

const _libmpv = 'libmpv.so';

/// Stops mpv calling into the isolate that made these contexts, which is
/// gone, then destroys them. Clearing the wakeup callback is what keeps the
/// process alive: mpv calls it under the same lock it sets it with, so no
/// call is under way once this returns. Destroying the contexts frees what
/// they hold, and with the first of them goes FFmpeg's log, which the next
/// context takes over.
void releaseMpvContexts(List<int> addresses) {
  final mpv = generated.MPV(DynamicLibrary.open(_libmpv));
  for (final address in addresses) {
    mpv.mpv_set_wakeup_callback(Pointer.fromAddress(address), nullptr, nullptr);
  }
  _destroyInBackground(addresses);
}

/// Destroying waits for each core to shut down: not on the platform thread.
/// A function of its own, so the closure sent to the isolate holds
/// [addresses] and nothing else.
void _destroyInBackground(List<int> addresses) {
  unawaited(Isolate.run(() => _destroy(addresses)));
}

void _destroy(List<int> addresses) {
  final mpv = generated.MPV(DynamicLibrary.open(_libmpv));
  for (final address in addresses) {
    mpv.mpv_terminate_destroy(Pointer.fromAddress(address));
  }
}
