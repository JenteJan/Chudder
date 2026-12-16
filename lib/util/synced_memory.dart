import 'package:collection/collection.dart';

/// One thing the app remembers for a person that travels with their
/// account's memories (settings sync): a show hidden from Next up, a
/// subtitle file's timing. Each is kept per [key], the latest [at] winning
/// wherever it was changed - so a change is kept too when it undoes
/// something (put back, correction undone), or the others' copies would
/// bring the old one back.
abstract class SyncedMemoryEntry {
  /// What it is about, the account's id first: one entry per key.
  String get key;

  /// When it was last changed, anywhere.
  DateTime get at;

  Map<String, Object?> toMap();
}

/// Both lists together, per key the latest; at most [keep], the latest.
List<T> mergeLatest<T extends SyncedMemoryEntry>(Iterable<T> a, Iterable<T> b, {int keep = 500}) {
  final merged = <String, T>{for (final entry in a) entry.key: entry};
  for (final entry in b) {
    final mine = merged[entry.key];
    if (mine == null || entry.at.isAfter(mine.at)) merged[entry.key] = entry;
  }
  final sorted = merged.values.sorted((x, y) => x.at.compareTo(y.at));
  return sorted.length > keep ? sorted.sublist(sorted.length - keep) : sorted;
}
