import 'dart:async';
import 'dart:developer';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart' as mpv;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'package:chudder/wrappers/players/mpv_contexts_release.dart'
    if (dart.library.html) 'package:chudder/stubs/web/mpv_contexts_release_web.dart';

/// Every mpv context the app makes, so that one left behind by an earlier
/// Dart isolate of the same process is shut down before it can bring the
/// process down.
///
/// On Android the app's isolate can end while its process lives on:
/// audio_service keeps the FlutterEngine past the activity and destroys it
/// with its service, and the next launch starts a new engine - a new isolate -
/// in the same process. An mpv context the old isolate never disposed (the
/// card preview's is kept for the life of the app, the film player's between
/// films) stays, and its wakeup callback is a NativeCallable that died with
/// that isolate. The first time mpv wakes it, the process aborts: "Callback
/// invoked after it has been deleted". Nothing has to happen in the old
/// context for that: the first context of a process is where FFmpeg logs
/// every context's messages, so a warning from the film playing now, on that
/// film's demux thread, is enough (TV, 2026-12-06).
///
/// Each context is listed in a file of this process until it is disposed. A
/// new isolate finds what the list still holds and clears those contexts'
/// wakeup callbacks before it makes a context of its own.
abstract final class MpvContexts {
  static MpvContextList? _list;

  /// Only where an isolate can end before its process does.
  static bool get _applies => !kIsWeb && Platform.isAndroid;

  /// Clears and shuts down the contexts an earlier isolate of this process
  /// left. Run once at start-up, before any player is made.
  static Future<void> releaseLeftovers() async {
    if (!_applies) return;
    try {
      final key = processKey();
      if (key == null) return;
      final directory = Directory(path.join((await getTemporaryDirectory()).path, 'mpv-contexts'));
      final list = MpvContextList.forProcess(directory, key);
      final leftovers = list.takeLeftovers();
      _list = list;
      if (leftovers.isEmpty) return;
      log('MpvContexts: releasing ${leftovers.length} context(s) an earlier isolate left');
      releaseMpvContexts(leftovers);
    } catch (error) {
      log('MpvContexts: could not look for leftovers: $error');
    }
  }

  /// A player whose context is listed until [dispose] lets go of it.
  static mpv.Player create(mpv.PlayerConfiguration configuration) {
    final player = mpv.Player(configuration: configuration);
    final list = _list;
    final platform = player.platform;
    if (list != null && platform is mpv.NativePlayer) {
      _added[player] = platform.handle.then<int?>((address) {
        list.add(address);
        return address;
      }, onError: (_) => null);
    }
    return player;
  }

  /// Disposes [player] and takes its context off the list, once media_kit has
  /// cleared the context's wakeup callback (it destroys the context later).
  static Future<void> dispose(mpv.Player player) async {
    final added = _added.remove(player);
    try {
      await player.dispose();
    } finally {
      final address = await added;
      if (address != null) _list?.remove(address);
    }
  }

  static final Map<mpv.Player, Future<int?>> _added = {};

  /// This process, told apart from an earlier one that had the same pid: its
  /// start time, from /proc.
  @visibleForTesting
  static String? processKey() {
    final stat = File('/proc/self/stat').readAsStringSync();
    // The name in brackets may hold spaces; the fields after it do not.
    final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
    // Field 22 of stat, the start time, is the 20th after the name.
    if (fields.length < 20) return null;
    return '$pid-${fields[19]}';
  }
}

/// The contexts of one process, in a file of their own in [directory].
class MpvContextList {
  MpvContextList.forProcess(this.directory, this.processKey);

  final Directory directory;
  final String processKey;

  File get _file => File(path.join(directory.path, processKey));

  final Set<int> _addresses = {};

  /// What an earlier isolate of this process listed, and nothing of other
  /// processes: their files go, their contexts went with them.
  List<int> takeLeftovers() {
    if (!directory.existsSync()) return const [];
    final leftovers = <int>[];
    for (final entry in directory.listSync()) {
      if (entry is! File) continue;
      if (path.basename(entry.path) == processKey) {
        leftovers.addAll(entry.readAsLinesSync().map(int.tryParse).nonNulls.where((address) => address != 0));
      }
      entry.deleteSync();
    }
    return leftovers;
  }

  void add(int address) {
    if (address == 0 || !_addresses.add(address)) return;
    _write();
  }

  void remove(int address) {
    if (_addresses.remove(address)) _write();
  }

  void _write() {
    try {
      if (_addresses.isEmpty) {
        if (_file.existsSync()) _file.deleteSync();
        return;
      }
      directory.createSync(recursive: true);
      _file.writeAsStringSync(_addresses.join('\n'), flush: true);
    } catch (error) {
      log('MpvContexts: could not write the list: $error');
    }
  }
}
