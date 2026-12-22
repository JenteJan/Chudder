import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/settings_sync_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/synced_memory.dart';

/// A list of [SyncedMemoryEntry]s kept under [storageKey] in this device's
/// preferences - one list for every account here, each entry with its
/// account - that travels with the account's memories (settings sync) and
/// in a settings export. What the hidden shows, the subtitle timings
/// and the saved library filters share: reading, merging a change in, saving, and telling the sync.
abstract class SyncedMemoryList<T extends SyncedMemoryEntry> extends Notifier<List<T>> {
  /// The preferences key, which is also the settings section's.
  String get storageKey;

  /// At most this many are kept, the latest.
  int get keep => 500;

  /// One stored entry, or null for one that cannot be read.
  T? decode(Object? map);

  @override
  List<T> build() => read();

  List<T> read() {
    try {
      final stored = ref.read(sharedPreferencesProvider).getString(storageKey);
      if (stored == null || stored.isEmpty) return const [];
      final decoded = jsonDecode(stored);
      return decoded is List ? decoded.map(decode).nonNulls.toList() : const [];
    } catch (_) {
      return const [];
    }
  }

  /// Read again after the stored list was replaced - by a sync, an import.
  void reload() => state = read();

  String? get userId => ref.read(userProvider)?.id;

  /// Keeps [entry], over the one with its key, here and - soon, not at the
  /// next launch - on the account's other devices.
  void put(T entry) {
    // Changed here, now: it replaces what this device had, even stamped in
    // the same clock tick as that.
    state = mergeLatest(state.where((known) => known.key != entry.key), [entry], keep: keep);
    store(state);
    try {
      ref.read(settingsSyncProvider.notifier).memoriesChangedHere();
    } catch (_) {}
  }

  /// Keeps [entries] in this device's preferences.
  void store(List<T> entries) {
    try {
      ref
          .read(sharedPreferencesProvider)
          .setString(storageKey, jsonEncode(entries.map((entry) => entry.toMap()).toList()));
    } catch (_) {}
  }
}
