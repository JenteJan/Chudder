import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:chudder/providers/websocket/jellyfin_websocket.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket_provider.dart';
import 'package:chudder/providers/websocket/websocket_log.dart';
import 'package:chudder/util/app_in_use.dart';

/// What the server says has changed in the libraries: one LibraryChanged
/// message, or several merged into one batch.
///
/// Ids are kept the way the server writes them in these messages and in every
/// item it sends: 32 hex digits, no dashes. Ones written any other way are
/// brought to that form on the way in.
@immutable
class LibraryChange {
  const LibraryChange({
    this.added = const {},
    this.updated = const {},
    this.removed = const {},
    this.foldersAddedTo = const {},
    this.foldersRemovedFrom = const {},
    this.collectionFolders = const {},
    this.overflow = false,
    this.unplaced = false,
  });

  /// Everything changed: more ids came in than are worth keeping (see
  /// [kLibraryChangeMaxIds]), so whatever asks is told it is touched.
  const LibraryChange.everything() : this(overflow: true);

  final Set<String> added;
  final Set<String> updated;
  final Set<String> removed;

  /// The folders new items went into: a season for a new episode, a show for
  /// a new season, a library's folder for a new film.
  final Set<String> foldersAddedTo;
  final Set<String> foldersRemovedFrom;

  /// The libraries (the user's views) the added and removed items are in.
  final Set<String> collectionFolders;

  /// See [LibraryChange.everything].
  final bool overflow;

  /// Whether a message merged into this batch named no library, whatever the
  /// others name: see [librariesKnown].
  final bool unplaced;

  /// Whether [collectionFolders] says where all of it is. A server that could
  /// not work that out, or only changed things, names none.
  bool get librariesKnown => !overflow && !unplaced && collectionFolders.isNotEmpty;

  int get _size =>
      added.length +
      updated.length +
      removed.length +
      foldersAddedTo.length +
      foldersRemovedFrom.length +
      collectionFolders.length;

  bool get isEmpty => !overflow && _size == 0;

  /// Whether anything came or went, rather than only changed.
  bool get addsOrRemoves =>
      overflow || added.isNotEmpty || removed.isNotEmpty || foldersAddedTo.isNotEmpty || foldersRemovedFrom.isNotEmpty;

  /// Whether one of [folderIds] - a library, a folder, a show or a season -
  /// gained or lost something.
  bool contentsChangedIn(Iterable<String> folderIds) =>
      overflow ||
      folderIds.any(
        (id) => foldersAddedTo.contains(id) || foldersRemovedFrom.contains(id) || collectionFolders.contains(id),
      );

  /// Whether something new went into one of [folderIds], or into the library
  /// one of them is. Only roughly for a library: a batch names the libraries
  /// of what it added and removed together.
  bool addedTo(Iterable<String> folderIds) =>
      overflow ||
      folderIds.any(
        (id) => foldersAddedTo.contains(id) || (foldersAddedTo.isNotEmpty && collectionFolders.contains(id)),
      );

  /// Whether one of [ids] itself was changed (its metadata, artwork, files).
  bool updatedAny(Iterable<String> ids) => overflow || ids.any(updated.contains);

  /// Whether one of [ids] is gone.
  bool removedAny(Iterable<String> ids) => overflow || ids.any(removed.contains);

  /// Whether one of [ids] - the item a page is about, a folder it lists - was
  /// changed, or gained or lost something: what a page showing it refreshes
  /// for.
  bool concerns(Iterable<String> ids) => updatedAny(ids) || contentsChangedIn(ids);

  /// Whether any of [ids] was changed, removed, or gained or lost something.
  bool touches(Iterable<String> ids) =>
      overflow ||
      ids.any(
        (id) =>
            updated.contains(id) ||
            removed.contains(id) ||
            foldersAddedTo.contains(id) ||
            foldersRemovedFrom.contains(id) ||
            collectionFolders.contains(id),
      );

  /// This and [other] as one batch. An item added and then removed within
  /// one batch is simply gone; one removed and then added again is there.
  LibraryChange merge(LibraryChange other) {
    if (overflow || other.overflow) return const LibraryChange.everything();
    final merged = LibraryChange(
      added: {...added.difference(other.removed), ...other.added},
      updated: {...updated, ...other.updated},
      removed: {...removed.difference(other.added), ...other.removed},
      foldersAddedTo: {...foldersAddedTo, ...other.foldersAddedTo},
      foldersRemovedFrom: {...foldersRemovedFrom, ...other.foldersRemovedFrom},
      collectionFolders: {...collectionFolders, ...other.collectionFolders},
      unplaced: !librariesKnown || !other.librariesKnown,
    );
    return merged._size > kLibraryChangeMaxIds ? const LibraryChange.everything() : merged;
  }

  /// The `Data` of a LibraryChanged message; null for one that cannot be read
  /// or says nothing.
  static LibraryChange? fromMessageData(Object? data) {
    if (data is! Map) return null;
    Set<String> ids(String key) {
      final list = data[key];
      if (list is! List) return const {};
      return {
        for (final id in list)
          if (id is String && id.isNotEmpty) normaliseId(id),
      };
    }

    final change = LibraryChange(
      added: ids('ItemsAdded'),
      updated: ids('ItemsUpdated'),
      removed: ids('ItemsRemoved'),
      foldersAddedTo: ids('FoldersAddedTo'),
      foldersRemovedFrom: ids('FoldersRemovedFrom'),
      collectionFolders: ids('CollectionFolders'),
    );
    if (change.isEmpty) return null;
    return change._size > kLibraryChangeMaxIds ? const LibraryChange.everything() : change;
  }

  /// An id in the form the server writes it in: lower case, no dashes.
  static String normaliseId(String id) => id.contains('-') ? id.replaceAll('-', '').toLowerCase() : id.toLowerCase();

  @override
  String toString() => overflow
      ? 'LibraryChange(everything)'
      : 'LibraryChange(+${added.length} ~${updated.length} -${removed.length} '
            'folders +${foldersAddedTo.length} -${foldersRemovedFrom.length} libraries ${collectionFolders.length})';
}

/// More ids than this in one batch and it is sent on as "everything changed":
/// a first scan of a big library would otherwise hold tens of thousands of
/// them, and nothing on screen is helped by knowing which.
const int kLibraryChangeMaxIds = 5000;

/// How long the server has to stay quiet before a batch goes out.
const Duration kLibraryChangeQuiet = Duration(seconds: 4);

/// How long a batch is held at most, however busy the server stays: a library
/// scan sends for minutes, and new things should still show up during it.
const Duration kLibraryChangeMaxWait = Duration(seconds: 20);

/// Gathers [LibraryChange]s into batches: one goes out once the server has
/// been quiet for [quiet], or [maxWait] after the first change of the batch,
/// whichever comes first. While [hold] is set nothing goes out; what came in
/// meanwhile goes out as one batch once it is lifted.
///
/// The server batches too - Jellyfin holds its changes for its "library update
/// duration", 30 s by default, then sends them per user - but it sends a batch
/// early once it holds 2000 items, and a 10.x server extends the wait with
/// every change. Gathering here is what makes a whole scan cost a few
/// refreshes rather than one per message, whatever the server does.
class LibraryChangeBatcher {
  LibraryChangeBatcher({required this.onBatch, this.quiet = kLibraryChangeQuiet, this.maxWait = kLibraryChangeMaxWait});

  final void Function(LibraryChange batch) onBatch;
  final Duration quiet;
  final Duration maxWait;

  LibraryChange? _pending;
  Timer? _quietTimer;
  Timer? _maxTimer;
  bool _hold = false;

  /// Whether a batch is waiting to go out.
  bool get hasPending => _pending != null;

  void add(LibraryChange change) {
    _pending = _pending?.merge(change) ?? change;
    if (_hold) return;
    _quietTimer?.cancel();
    _quietTimer = Timer(quiet, _flush);
    _maxTimer ??= Timer(maxWait, _flush);
  }

  /// Nothing goes out while this is set - the app is behind something else
  /// and nobody would see the refresh. Lifting it sends what came in since.
  set hold(bool value) {
    if (_hold == value) return;
    _hold = value;
    if (value) {
      _cancelTimers();
    } else if (_pending != null) {
      _flush();
    }
  }

  bool get hold => _hold;

  void _flush() {
    _cancelTimers();
    final batch = _pending;
    _pending = null;
    if (batch == null || _hold) {
      _pending = batch;
      return;
    }
    onBatch(batch);
  }

  void _cancelTimers() {
    _quietTimer?.cancel();
    _maxTimer?.cancel();
    _quietTimer = null;
    _maxTimer = null;
  }

  void dispose() => _cancelTimers();
}

/// The one place the app hears that the libraries changed: new films and
/// episodes, ones changed or removed. Its state is the latest batch, a new
/// object each time.
///
/// Gathered first (see [LibraryChangeBatcher]) and held while the app is not
/// in use ([appInUse]), so a scan running while a game is in front costs
/// nothing until somebody looks. What is on screen decides for itself whether
/// a batch concerns it and refreshes once it is shown; see
/// `PullToRefresh.liveUpdates`.
final libraryChangesProvider = StateNotifierProvider<LibraryChangesNotifier, LibraryChange?>(
  (ref) => LibraryChangesNotifier(ref.read(jellyfinWebSocketControllerProvider.notifier).messages, inUse: appInUse),
);

class LibraryChangesNotifier extends StateNotifier<LibraryChange?> {
  LibraryChangesNotifier(
    Stream<Map<String, dynamic>> messages, {
    required ValueListenable<bool> inUse,
    Duration quiet = kLibraryChangeQuiet,
    Duration maxWait = kLibraryChangeMaxWait,
  }) : _inUse = inUse,
       super(null) {
    _batcher = LibraryChangeBatcher(onBatch: _send, quiet: quiet, maxWait: maxWait)..hold = !inUse.value;
    _inUse.addListener(_onInUse);
    // The re-broadcast stream, so an account switch or a socket rebuild is
    // invisible here - as for [userDataUpdatesProvider].
    _subscription = messages.listen(_onMessage);
  }

  final ValueListenable<bool> _inUse;
  late final LibraryChangeBatcher _batcher;
  StreamSubscription<Map<String, dynamic>>? _subscription;

  void _onMessage(Map<String, dynamic> message) {
    if (message['MessageType'] != 'LibraryChanged') return;
    final change = LibraryChange.fromMessageData(message['Data']);
    if (change == null) return;
    _batcher.add(change);
  }

  void _onInUse() => _batcher.hold = !_inUse.value;

  void _send(LibraryChange batch) {
    if (!mounted) return;
    log('LibraryChanged: $batch');
    state = batch;
  }

  @override
  void dispose() {
    _inUse.removeListener(_onInUse);
    _subscription?.cancel();
    _batcher.dispose();
    super.dispose();
  }
}

/// How far the server's scan of each library has got, 0 to 100, by library
/// id; a library is left out once its scan is done. Only an administrator's
/// sessions are told.
///
/// The server says so at most once a second per library, so this is cheap to
/// watch - and only the control panel's library page does.
final libraryScanProgressProvider = StateNotifierProvider<LibraryScanProgressNotifier, Map<String, double>>((ref) {
  final socket = ref.read(jellyfinWebSocketControllerProvider.notifier);
  return LibraryScanProgressNotifier(socket.messages, connectionStates: socket.connectionState);
});

/// How long a scan may go without a word before it is taken for over: the
/// server reports a running scan every second, so this is a missed end.
const kScanProgressStale = Duration(minutes: 2);

class LibraryScanProgressNotifier extends StateNotifier<Map<String, double>> {
  LibraryScanProgressNotifier(
    Stream<Map<String, dynamic>> messages, {
    Stream<WebSocketConnectionState>? connectionStates,
  }) : super(const {}) {
    _subscription = messages.listen(_onMessage);
    // A new connection: the end of a scan may have been missed in between,
    // and a scan still running says so again within a second.
    _states = connectionStates?.listen((connection) {
      if (connection == WebSocketConnectionState.connected) _forgetAll();
    });
  }

  StreamSubscription<Map<String, dynamic>>? _subscription;
  StreamSubscription<WebSocketConnectionState>? _states;
  final _heardAt = <String, DateTime>{};
  Timer? _sweep;

  void _onMessage(Map<String, dynamic> message) {
    if (message['MessageType'] != 'RefreshProgress') return;
    final data = message['Data'];
    if (data is! Map) return;
    final id = data['ItemId'];
    final progress = double.tryParse('${data['Progress']}');
    if (id is! String || progress == null) return;
    final key = LibraryChange.normaliseId(id);
    if (progress >= 100) {
      _heardAt.remove(key);
      if (state.containsKey(key)) state = {...state}..remove(key);
    } else {
      _heardAt[key] = clock.now();
      if (state[key] != progress) state = {...state, key: progress};
    }
    _keepSweeping();
  }

  /// Checks now and then, while any scan shows, for scans gone quiet.
  void _keepSweeping() {
    if (_heardAt.isEmpty) {
      _sweep?.cancel();
      _sweep = null;
    } else {
      _sweep ??= Timer.periodic(kScanProgressStale ~/ 4, (_) => _dropQuiet());
    }
  }

  void _dropQuiet() {
    final now = clock.now();
    final quiet = [
      for (final entry in _heardAt.entries)
        if (now.difference(entry.value) >= kScanProgressStale) entry.key,
    ];
    if (quiet.isNotEmpty) {
      quiet.forEach(_heardAt.remove);
      state = {...state}..removeWhere((key, _) => quiet.contains(key));
    }
    _keepSweeping();
  }

  void _forgetAll() {
    _heardAt.clear();
    _keepSweeping();
    if (state.isNotEmpty) state = const {};
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _states?.cancel();
    _sweep?.cancel();
    super.dispose();
  }
}
