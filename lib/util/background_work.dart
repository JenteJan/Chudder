import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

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
  if (!kIsWeb && !backgroundWorkInline) return Isolate.run(() => runSteppedWorkNow(create()), debugName: debugName);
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

/// Bytes on their way to work in the background, copied once - out of
/// [pieces], as a download brings them - rather than joined, and then copied
/// again with the message to the isolate: a film's picture subtitles are tens
/// of megabytes, held three times over that way while they were read.
///
/// [pieces] can be let go of once this is made. In a browser, which has no
/// isolate to send them to, the bytes are only joined.
class BackgroundBytes {
  BackgroundBytes(List<Uint8List> pieces)
    : _sent = kIsWeb ? null : TransferableTypedData.fromList(pieces),
      _joined = kIsWeb ? _join(pieces) : null;

  final TransferableTypedData? _sent;
  final Uint8List? _joined;

  static Uint8List _join(List<Uint8List> pieces) {
    if (pieces.length == 1) return pieces.single;
    final joined = BytesBuilder(copy: false);
    pieces.forEach(joined.add);
    return joined.takeBytes();
  }

  /// The bytes, where the work is done. Only once: they are handed over.
  Uint8List take() => _joined ?? _sent!.materialize().asUint8List();
}

/// [callback] on [message] off the UI thread: `compute`, which is an
/// isolate everywhere but the web.
Future<R> runInBackground<Q, R>(ComputeCallback<Q, R> callback, Q message, {String? debugLabel}) async {
  if (backgroundWorkInline) return await callback(message);
  return compute(callback, message, debugLabel: debugLabel);
}

/// Tests on fake time set this: the work runs on the test's own thread, a
/// step at a time as on the web, so fake time carries it to its end - an
/// isolate's answer comes back on real time only.
@visibleForTesting
bool backgroundWorkInline = false;

/// Runs [work] to its end right here, all steps at once.
T runSteppedWorkNow<T>(SteppedWork<T> work) {
  for (final _ in work.steps()) {}
  return work.result;
}
