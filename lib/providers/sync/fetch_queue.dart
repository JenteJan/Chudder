import 'dart:async';
import 'dart:developer';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;

/// One turn of [FetchQueue]: the work for one item, which can be told to stop
/// half way.
class FetchRun {
  final Completer<void> _stop = Completer<void>();
  final Completer<void> _done = Completer<void>();

  /// Whether a turn cut short is to be taken again later.
  bool _again = true;

  bool get isStopped => _stop.isCompleted;

  /// Completes when the turn is to end, to cut off a request under way.
  Future<void> get stopped => _stop.future;

  void _end({required bool again}) {
    if (!again) _again = false;
    if (!_stop.isCompleted) _stop.complete();
  }
}

/// Fetches what comes with a download besides the video - its subtitles, its
/// pictures - behind the videos themselves, a few items at a time.
///
/// Nothing here is remembered over a restart: what is still to come is on disk
/// with the item (see [SyncedItem.extrasFile]) and is put back in at launch.
/// What failed is tried again after a while, and at once when the connection
/// changes, so nothing stays missing because the network was away for a moment.
class FetchQueue {
  FetchQueue({
    required this.fetch,
    required this.allowed,
    this.atOnce = 2,
    this.firstRetry = const Duration(minutes: 1),
  });

  /// Does the work for one item. True when nothing is left to do for it.
  final Future<bool> Function(String id, FetchRun run) fetch;

  /// Whether the connection may be used now: asked before each item.
  final bool Function() allowed;

  final int atOnce;
  final Duration firstRetry;
  static const _longestRetry = Duration(minutes: 15);

  final Set<String> _waiting = {};
  final Set<String> _failed = {};
  final Map<String, FetchRun> _running = {};
  Timer? _retry;
  late Duration _retryIn = firstRetry;
  bool _closed = false;

  void add(Iterable<String> ids) {
    _waiting.addAll(ids);
    _next();
  }

  /// Something changed that decides whether fetching is possible: tries what
  /// failed again, and stops what is no longer allowed. With [newConnection]
  /// what is under way starts over, as its connection leads nowhere now.
  void wake({bool newConnection = false}) {
    if (newConnection || !allowed()) {
      for (final run in _running.values) {
        run._end(again: true);
      }
    }
    _retryFailed();
  }

  /// Takes [ids] out and waits until nothing is written for them any more, so
  /// their folders can go.
  Future<void> drop(Iterable<String> ids) async {
    final ending = <Future<void>>[];
    for (final id in ids) {
      _waiting.remove(id);
      _failed.remove(id);
      final run = _running[id];
      if (run == null) continue;
      run._end(again: false);
      ending.add(run._done.future);
    }
    if (ending.isEmpty) return;
    await Future.wait(ending).timeout(const Duration(seconds: 5), onTimeout: () => const []);
  }

  Future<void> clear() => drop({..._waiting, ..._failed, ..._running.keys});

  void close() {
    _closed = true;
    _retry?.cancel();
    clear().ignore();
  }

  void _retryFailed() {
    _retry?.cancel();
    _retry = null;
    _waiting.addAll(_failed);
    _failed.clear();
    _next();
  }

  void _next() {
    while (!_closed && _running.length < atOnce && allowed()) {
      final id = _waiting.where((id) => !_running.containsKey(id)).firstOrNull;
      if (id == null) return;
      _waiting.remove(id);
      _run(id);
    }
  }

  Future<void> _run(String id) async {
    final run = _running[id] = FetchRun();
    var finished = false;
    try {
      finished = await fetch(id, run);
    } catch (e) {
      log('Fetching what comes with $id failed: $e');
    }
    _running.remove(id);
    run._done.complete();
    if (_closed) return;
    if (finished) {
      _retryIn = firstRetry;
    } else if (run._again) {
      if (run.isStopped) {
        _waiting.add(id);
      } else {
        _failed.add(id);
        if (_retry == null) {
          _retry = Timer(_retryIn, _retryFailed);
          final longer = _retryIn * 2;
          _retryIn = longer > _longestRetry ? _longestRetry : longer;
        }
      }
    }
    _next();
  }
}

/// Runs [action] for each of [items], at most [atOnce] at a time, in order.
Future<void> forEachAtOnce<T>(Iterable<T> items, int atOnce, Future<void> Function(T item) action) async {
  final left = items.iterator;
  Future<void> work() async {
    while (left.moveNext()) {
      await action(left.current);
    }
  }

  await Future.wait([for (var i = 0; i < atOnce; i++) work()]);
}

/// How fetching a file ended, from best to worst.
enum FetchOutcome {
  saved,

  /// The server has no such file.
  absent,

  /// The server has trouble with it: worth asking again, but not for ever.
  refused,

  /// The server was not reached, or the file could not be written: to be
  /// tried again until it works.
  unreachable;

  FetchOutcome worst(FetchOutcome other) => other.index > index ? other : this;

  static FetchOutcome ofStatus(int status) => switch (status) {
        >= 200 && < 300 => saved,
        // What a proxy says while the server behind it is away.
        502 || 503 || 504 => unreachable,
        >= 500 || 401 || 408 || 429 => refused,
        _ => absent,
      };
}

/// Saves what [url] gives as [file], piece by piece: a film's picture
/// subtitles are tens of megabytes a track, too much to hold in memory. The
/// file has its name only once it is whole.
Future<FetchOutcome> fetchToFile(
  http.Client client,
  Uri url,
  File file, {
  FetchRun? run,
  Duration answerWithin = const Duration(minutes: 1),
}) async {
  final part = File('${file.path}.part');
  final abort = Completer<void>();
  void cutOff() {
    if (!abort.isCompleted) abort.complete();
  }

  unawaited(run?.stopped.then((_) => cutOff()));
  try {
    if (run?.isStopped ?? false) return FetchOutcome.unreachable;
    final response = await client
        .send(http.AbortableRequest('GET', url, abortTrigger: abort.future))
        .timeout(answerWithin);
    final outcome = response.statusCode == 200 ? FetchOutcome.saved : FetchOutcome.ofStatus(response.statusCode);
    if (response.statusCode != 200) {
      // Read to the end, so the connection can serve the next file.
      await response.stream.timeout(answerWithin).drain<void>();
      return outcome == FetchOutcome.saved ? FetchOutcome.absent : outcome;
    }

    var size = 0;
    final out = await part.open(mode: FileMode.write);
    try {
      await for (final piece in response.stream.timeout(const Duration(minutes: 1))) {
        size += piece.length;
        await out.writeFrom(piece);
      }
    } finally {
      await out.close();
    }
    if (size == 0) {
      await part.delete();
      return FetchOutcome.absent;
    }
    await part.rename(file.path);
    return FetchOutcome.saved;
  } catch (e) {
    cutOff();
    // The path only: the rest of the address holds the token.
    log('Could not fetch ${path.basename(file.path)}: ${e.runtimeType}');
    try {
      if (await part.exists()) await part.delete();
    } catch (_) {}
    return FetchOutcome.unreachable;
  }
}

/// [names] with those that occur twice told apart, whatever their case: two
/// tracks of the same language used to be written over each other.
List<String> distinctFileNames(Iterable<String> names) {
  final used = <String>{};
  return [
    for (final name in names)
      () {
        var distinct = name;
        for (var number = 2; !used.add(distinct.toLowerCase()); number++) {
          distinct = '${path.withoutExtension(name)}.$number${path.extension(name)}';
        }
        return distinct;
      }(),
  ];
}
