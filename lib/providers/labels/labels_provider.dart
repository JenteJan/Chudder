import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/labels/label_book.dart';
import 'package:chudder/models/labels/label_rule.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/home_snapshot_provider.dart' show homeSnapshotOwner;
import 'package:chudder/providers/labels/label_matches_provider.dart';
import 'package:chudder/providers/labels/labels_storage.dart';
import 'package:chudder/providers/user_provider.dart';

final _log = Logger('Labels');

/// The labels of the account signed in, and what is in them.
///
/// A change is here the moment it is made and on this device right after; the
/// server hears of it in its own time. Nothing waits for the server, and
/// nothing is lost without it: see [LabelsNotifier.sync].
final labelsProvider = NotifierProvider<LabelsNotifier, LabelBook>(LabelsNotifier.new);

/// Whether this device's own copy has been read: until then no labels says
/// nothing.
final labelsReadyProvider = NotifierProvider<LabelsReady, bool>(LabelsReady.new);

class LabelsReady extends Notifier<bool> {
  @override
  bool build() {
    ref.watch(labelsOwnerProvider);
    return false;
  }

  void _set() => state = true;
}

/// Whose labels these are; null with nobody signed in.
final labelsOwnerProvider = Provider<String?>((ref) => ref.watch(userProvider.select(homeSnapshotOwner)));

/// The labels one title has, put in by hand or let in by their filters: for
/// its page and its menu.
final labelsOfItemProvider = Provider.autoDispose.family<List<MediaLabel>, String>((ref, item) {
  final book = ref.watch(labelsProvider);
  final filtered = ref.watch(labelsByRuleProvider(item)).value ?? const <String>{};
  final ids = {
    ...book.labelsOf(item),
    for (final label in filtered)
      if (book.mark(label, item) == null) label,
  };
  return ids.isEmpty ? const [] : book.labels.where((label) => ids.contains(label.id)).toList();
});

class LabelsNotifier extends Notifier<LabelBook> {
  /// How long after a change it goes to the server: a run of them goes at once.
  static const pushDelay = Duration(seconds: 2);

  /// How long after a write is looked whether it is still there. Two devices
  /// that write in the same moment each replace the whole record; the one that
  /// lost finds out here and adds its own again.
  static const _lookAgain = Duration(milliseconds: 300);

  static const _attempts = 6;
  static const _firstRetry = Duration(seconds: 30);
  static const _lastRetry = Duration(minutes: 10);

  String? _owner;

  /// Nothing is written while a copy of a later version of the app is there.
  bool _newer = false;

  Future<void> _loaded = Future.value();
  Future<void>? _syncing;
  bool _syncAgain = false;
  Timer? _push;
  Duration _retry = _firstRetry;

  /// Taken out of the account: what is under way for it stops.
  bool _current(String owner) => ref.mounted && _owner == owner;

  @override
  LabelBook build() {
    final owner = ref.watch(labelsOwnerProvider);
    _owner = owner;
    _newer = false;
    _syncing = null;
    _syncAgain = false;
    _retry = _firstRetry;
    _written = null;
    _writing = null;
    _known = null;
    _confirmed = null;
    _unread = false;
    _writtenUnsent = false;
    ref.onDispose(() => _push?.cancel());
    _loaded = owner == null ? Future.value() : _load(owner);
    return LabelBook.empty;
  }

  /// The device's copy could not be reached. It is left as it is: what is in
  /// it that the server has not heard is there at the next start.
  bool _unread = false;

  /// Kept with the labels while the server has not heard all of them.
  static const _unsentKey = 'unsent';
  bool _writtenUnsent = false;

  /// Past this many characters they are read away from the screen's thread.
  static const _large = 64 * 1024;

  static Future<LabelBook> _decode(Map<String, Object?> stored) {
    final size = stored.values.fold(0, (length, text) => length + (text is String ? text.length : 0));
    return size > _large ? compute(LabelBook.decode, stored) : Future.sync(() => LabelBook.decode(stored));
  }

  /// A file can be out of reach for a moment - a virus scanner, a backup.
  Future<Map<String, Object?>?> _read(String owner) async {
    for (var attempt = 1; ; attempt++) {
      try {
        return await ref.read(labelsStorageProvider).read(owner);
      } on FormatException {
        rethrow;
      } catch (_) {
        if (attempt == 3) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (!_current(owner)) return null;
      }
    }
  }

  Future<void> _load(String owner) async {
    try {
      final stored = await _read(owner);
      if (!_current(owner)) return;
      final kept = stored == null ? LabelBook.empty : await _decode(stored);
      if (!_current(owner)) return;
      final book = kept.pruned(clock.now());
      _writtenUnsent = stored?[_unsentKey] != null;
      // Together with what was already tapped while it was being read.
      final both = book.merge(state);
      _written = identical(both, book) ? book : null;
      state = both;
      if (_written == null) _keep();
    } on LaterLabelsException catch (error) {
      _newer = true;
      _log.warning('the labels kept here are left alone: $error');
    } on FormatException catch (error) {
      _log.warning('the labels kept here are damaged and put aside: $error');
      try {
        await ref.read(labelsStorageProvider).setAside(owner);
      } catch (_) {
        _unread = true;
      }
    } catch (error) {
      _unread = true;
      _log.warning('the labels kept here could not be read: $error');
    } finally {
      if (_current(owner)) ref.read(labelsReadyProvider.notifier)._set();
    }
  }

  /// Once the labels kept on this device are there.
  Future<void> get loaded => _loaded;

  // ---- Changing ----

  /// Puts [items] in [label], or takes them out. [seen] are those already
  /// watched: put in on purpose, they stay in view until watched again. Taken
  /// out, [cleared] are those the label's filters do not let in: nothing has
  /// to keep them out.
  ///
  /// Returns what undoes it.
  void Function() setItems(
    String label,
    Iterable<String> items, {
    required bool inside,
    Set<String> seen = const {},
    Set<String> cleared = const {},
    Map<String, LabelTitle> titles = const {},
  }) {
    final before = {for (final item in items) item: state.mark(label, item)?.state ?? LabelMark.cleared};
    final states = {
      for (final item in before.keys)
        item: !inside
            ? (cleared.contains(item) ? LabelMark.cleared : LabelMark.removed)
            : seen.contains(item)
            ? LabelMark.insideAgain
            : LabelMark.inside,
    };
    _change((book) => book.withTitles(titles).withMarks(label, states, clock.now()));
    return () => _change((book) => book.withMarks(label, before, clock.now()));
  }

  /// Makes a label and returns its id.
  String create(
    String name, {
    String icon = 'tag',
    bool onHome = true,
    LabelWatched watched = LabelWatched.keep,
    LabelSort sort = LabelSort.added,
    LabelRule? rule,
  }) {
    final id = _newId();
    final now = clock.now();
    _change(
      (book) => book.withFields(id, {
        LabelFields.name: cleanLabelName(name),
        LabelFields.icon: icon,
        LabelFields.created: now.millisecondsSinceEpoch,
        if (!onHome) LabelFields.onHome: false,
        if (watched != LabelWatched.keep) LabelFields.watched: watched.name,
        if (sort != LabelSort.added) LabelFields.sort: sort.name,
        if (rule != null && !rule.isEmpty) LabelFields.rule: rule.json,
      }, now),
    );
    return id;
  }

  /// Leaves [items] to the filters of [label] again.
  void leaveToFilters(String label, Iterable<String> items) =>
      _change((book) => book.withMarks(label, {for (final item in items) item: LabelMark.cleared}, clock.now()));

  /// Another label like [id], with all that is in it and what was taken out,
  /// and off Home until it is put there.
  String copy(String id, String name) {
    final from = state.label(id);
    final made = create(
      name,
      icon: from?.icon ?? 'tag',
      onHome: false,
      watched: from?.watched ?? LabelWatched.keep,
      sort: from?.sort ?? LabelSort.added,
      rule: from?.rule,
    );
    if (from?.rowSort case final sort?) setHomeSort(made, sort);
    if (from?.keptRule case final rule?) _set(made, {LabelFields.keptRule: rule.json});
    _change(
      (book) => book.withMarks(made, {
        for (final entry in book.contents(id)) entry.key: entry.value.state,
        for (final item in book.takenOut(id)) item: LabelMark.removed,
      }, clock.now()),
    );
    return made;
  }

  void rename(String id, String name) => _set(id, {LabelFields.name: cleanLabelName(name)});
  void setIcon(String id, String icon) => _set(id, {LabelFields.icon: icon});
  void setOnHome(String id, bool onHome) => _set(id, {LabelFields.onHome: onHome});
  void setWatched(String id, LabelWatched watched) => _set(id, {LabelFields.watched: watched.name});
  void setHomeSort(String id, LabelSort sort) => _set(id, {LabelFields.homeSort: sort.name});
  void setSort(String id, LabelSort sort) => _set(id, {LabelFields.sort: sort.name});

  /// The filters [id] fills itself by. Without any, what is in it is what was
  /// put there by hand.
  void setRule(String id, LabelRule? rule) {
    if (id == kWatchLaterId) return;
    if (rule == null || rule.isEmpty) return _set(id, {LabelFields.rule: null});
    if (state.label(id)?.rule != null) return _set(id, {LabelFields.rule: rule.json});
    _change((book) => book.filling(id, rule, clock.now()));
  }

  /// Stops [id] filling itself by [rule]: [titles], all that let in with the
  /// newest first, stay in it, and the filters are remembered.
  void stopFilling(String id, LabelRule rule, Iterable<String> titles) =>
      _change((book) => book.filled(id, rule, titles, clock.now()));

  /// Takes everything out of [id] and returns what puts it back. Filters it
  /// is given later may let any of it in again.
  void Function() empty(String id) {
    final items = {for (final entry in state.contents(id)) entry.key};
    return setItems(id, items, inside: false, cleared: items);
  }

  /// Deletes a label; [restore] puts it back, with everything in it.
  void delete(String id) {
    if (id == kWatchLaterId) return;
    _set(id, {LabelFields.deleted: clock.now().millisecondsSinceEpoch});
  }

  void restore(String id) =>
      _change((book) => book.withFields(id, {LabelFields.deleted: null}, clock.now()).withoutDoubles(clock.now()));

  /// Everything in [from] goes to [into], and [from] is gone.
  void merge(String from, String into) {
    if (from == kWatchLaterId || from == into) return;
    _change((book) => book.merging(from, into, clock.now()));
  }

  /// [from] came back on the server as [to]: a film whose file was replaced.
  void replaceItem(String from, String to) => _change((book) => book.replacing(from, to, clock.now()));

  /// What the server says labelled titles are, to know them again by.
  void learnTitles(Map<String, LabelTitle> titles) => _change((book) => book.withTitles(titles));

  void _set(String id, Map<String, Object?> fields) => _change((book) => book.withFields(id, fields, clock.now()));

  void _change(LabelBook Function(LabelBook book) change) {
    final next = change(state);
    if (_owner == null || identical(next, state)) return;
    state = next;
    _keep();
    _pushSoon(pushDelay);
  }

  static final _random = math.Random.secure();
  static const _letters = '0123456789abcdefghijklmnopqrstuvwxyz';
  static String _newId() => [for (var i = 0; i < 10; i++) _letters[_random.nextInt(_letters.length)]].join();

  // ---- On this device ----

  static const _drawn = Duration(milliseconds: 40);

  LabelBook? _written;
  Future<void>? _writing;

  /// Writes the book down here, one write at a time and always the latest.
  void _keep() {
    final owner = _owner;
    if (owner == null || _newer || _unread || _writing != null) return;
    // Not before the copy that is here has been read: it would be lost.
    _writing = _loaded
        .then((_) async {
          bool behind() => !identical(_written, state) || _writtenUnsent != waiting;
          while (_current(owner) && !_newer && !_unread && behind()) {
            // What was tapped is drawn first.
            await Future<void>.delayed(_drawn);
            if (!_current(owner)) return;
            final book = state, unsent = waiting;
            final text = await book.encodeSlowly();
            if (!_current(owner)) return;
            await ref.read(labelsStorageProvider).write(owner, {...text, if (unsent) _unsentKey: '1'});
            if (!_current(owner)) return;
            _written = book;
            _writtenUnsent = unsent;
          }
        })
        .catchError((Object error) {
          _log.warning('the labels could not be kept here: $error');
        })
        .whenComplete(() {
          if (_current(owner)) _writing = null;
        });
  }

  /// Once everything is on this device.
  Future<void> settled() async {
    await _loaded;
    await _writing;
  }

  // ---- On the server ----

  void _pushSoon(Duration delay) {
    _push?.cancel();
    _push = Timer(delay, sync);
  }

  /// The book the server is known to have.
  LabelBook? _confirmed;

  /// Whether there is something the server has not heard.
  bool get waiting => !identical(_confirmed, state) && (_confirmed != null || !identical(state, LabelBook.empty));

  /// Brings this device and the server together: what the server has is taken
  /// in, and only when this device knows more is anything written. Every
  /// change carries when it was made, so it does not matter who asks first.
  Future<void> sync() {
    final under = _syncing;
    if (under != null) {
      _syncAgain = true;
      return under;
    }
    _push?.cancel();
    final owner = _owner;
    if (owner == null || ref.read(offlineStateProvider)) return Future.value();
    final run = _sync(owner).whenComplete(() {
      if (!_current(owner)) return;
      _syncing = null;
      if (_syncAgain) {
        _syncAgain = false;
        _pushSoon(pushDelay);
      }
    });
    return _syncing = run;
  }

  /// The server's record as it was last read or written, and the book it left:
  /// the same record again has nothing new in it.
  ({Map<String, Object?> stored, LabelBook book})? _known;

  Future<void> _sync(String owner) async {
    await _loaded;
    if (!_current(owner) || _newer) return;
    final remote = ref.read(labelsRemoteProvider);
    try {
      for (var attempt = 0; attempt < _attempts; attempt++) {
        final stored = await remote.read();
        if (!_current(owner)) return;
        if (stored == null) return _tryLater();

        final known = _known;
        final LabelBook theirs;
        if (known != null && _same(known.stored, stored)) {
          theirs = known.book;
        } else {
          theirs = (await _decode(stored)).pruned(clock.now());
          if (!_current(owner)) return;
          _known = (stored: stored, book: theirs);
        }
        final now = clock.now();
        final both = state.merge(theirs).withoutDoubles(now).pruned(now);
        final ahead = both.aheadOf(theirs);
        if (!ahead) _confirmed = both;
        if (!identical(both, state)) state = both;
        _keep();
        if (!ahead) {
          _retry = _firstRetry;
          return;
        }

        final sent = await both.encodeSlowly();
        if (!_current(owner)) return;
        final written = await remote.write({
          for (final entry in stored.entries)
            if (!isLabelBookKey(entry.key) && entry.value != null) entry.key: '${entry.value}',
          ...sent,
        });
        if (!_current(owner)) return;
        if (!written) return _tryLater();
        await Future<void>.delayed(_lookAgain * (1 + math.Random().nextDouble()));
        if (!_current(owner)) return;
      }
      _tryLater();
    } on FormatException catch (error) {
      // From a later version of the app, or damaged: left as it is.
      _log.warning('the labels on the server could not be read: $error');
    } catch (error) {
      _log.warning('the labels could not be synced: $error');
      if (_current(owner)) _tryLater();
    }
  }

  void _tryLater() {
    _pushSoon(_retry);
    _retry = _retry * 2 > _lastRetry ? _lastRetry : _retry * 2;
  }

  static bool _same(Map<String, Object?> a, Map<String, Object?> b) {
    if (a.keys.where(isLabelBookKey).length != b.keys.where(isLabelBookKey).length) return false;
    return a.entries.every((entry) => !isLabelBookKey(entry.key) || b[entry.key] == entry.value);
  }

  /// [account] leaves this device, and its labels with it. What the server
  /// has not heard yet goes there first, and stays here when it cannot.
  Future<void> forget(AccountModel? account) async {
    final owner = homeSnapshotOwner(account);
    if (owner == null) return;
    try {
      if (owner == _owner) {
        if (waiting) await sync().timeout(const Duration(seconds: 4), onTimeout: () {});
        if (waiting) return;
        // A write under way would put it back.
        await settled();
      } else if (owner != _owner && (await ref.read(labelsStorageProvider).read(owner))?[_unsentKey] != null) {
        // Made without a connection, before another account was signed in.
        return;
      }
      await ref.read(labelsStorageProvider).delete(owner);
    } catch (error) {
      _log.warning('the labels kept here could not be removed: $error');
    }
  }
}
