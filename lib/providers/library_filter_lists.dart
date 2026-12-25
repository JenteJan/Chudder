import 'package:chopper/chopper.dart' show Response;
import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/library_changes_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/recent_cache.dart';

/// The genres, studios, years and tags the filter chips of a library offer,
/// kept between visits: the server sends every one of them as an item of its
/// own, and a large film library has thousands of studios.
///
/// Until something in the libraries changes, another account is signed in or
/// [keptFor] has passed.
final libraryFilterListsProvider = Provider<LibraryFilterLists>((ref) {
  ref.watch(userProvider.select((user) => (user?.id, user?.credentials.serverId)));
  final lists = LibraryFilterLists(ref);
  ref.listen(libraryChangesProvider, (_, next) {
    if (next != null) lists.forget();
  });
  return lists;
});

class LibraryFilterLists {
  LibraryFilterLists(this._ref);

  final Ref _ref;

  /// For a change the server's message about was missed.
  static const keptFor = Duration(minutes: 15);

  /// Four lists of each of eight libraries.
  final RecentCache<(String list, String libraryId), ({DateTime at, Object value})> _kept = RecentCache(32);

  /// Moved on by [forget], so an answer asked for before it is not kept.
  int _changes = 0;

  /// [list] of [libraryId] as kept, or as [ask] has it and [read] reads it.
  /// Only what the server did answer is kept.
  Future<T> get<T extends Object, B>(
    String list,
    String libraryId, {
    required Future<Response<B>> Function() ask,
    required T Function(B? body) read,
  }) async {
    final offline = _ref.read(offlineStateProvider);
    final kept = _kept.get((list, libraryId));
    if (!offline && kept != null && clock.now().difference(kept.at) < keptFor) return kept.value as T;
    final changes = _changes;
    final response = await ask();
    final value = read(response.body);
    if (!offline && response.isSuccessful && response.body != null && changes == _changes) {
      _kept[(list, libraryId)] = (at: clock.now(), value: value);
    }
    return value;
  }

  void forget() {
    _changes++;
    _kept.clear();
  }
}
