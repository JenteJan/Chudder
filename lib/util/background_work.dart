import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

/// Work that can be done in one go or a step at a time: each step short
/// enough to fit between two frames.
abstract class SteppedWork<T> {
  /// Does the work, one step per element; [result] is ready once the
  /// iteration ends.
  Iterable<void> steps();

  T get result;
}

/// Runs the work [create] makes away from the UI thread: in an isolate on
/// every platform that has them, and on the web - which has none, so
/// `compute` would run it in one block on the main thread - a step at a time
/// with the event loop let in between, so nothing janks.
///
/// [create] runs inside the isolate: it must capture only plain data (lists,
/// numbers, strings), never a ref or a widget.
Future<T> runSteppedWork<T>(SteppedWork<T> Function() create, {String debugName = 'stepped work'}) async {
  if (!kIsWeb) return Isolate.run(() => runSteppedWorkNow(create()), debugName: debugName);
  final work = create();
  final watch = Stopwatch()..start();
  for (final _ in work.steps()) {
    // About half a frame of work, then a breath.
    if (watch.elapsedMilliseconds >= 8) {
      await Future<void>.delayed(Duration.zero);
      watch.reset();
    }
  }
  return work.result;
}

/// Runs [work] to its end right here, all steps at once.
T runSteppedWorkNow<T>(SteppedWork<T> work) {
  for (final _ in work.steps()) {}
  return work.result;
}
