import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/user_provider.dart';

final _log = Logger('Playback');

@visibleForTesting
const unsentProgressKey = 'unsentProgress';

/// How far an item was watched when the server could not be told.
typedef UnsentPosition = ({String userId, String itemId, int ticks, DateTime at});

/// What to do with a position kept, given what the server has by now.
enum UnsentVerdict { save, markPlayed, drop }

/// [lastPlayed] and [runtimeTicks] are the server's for the item. Something
/// played after this position was kept - on another device, or here since -
/// is newer and stays. A minute's slack, as the two clocks are not the same.
UnsentVerdict judgeUnsent(UnsentPosition kept, {required DateTime? lastPlayed, required int? runtimeTicks}) {
  if (lastPlayed != null && lastPlayed.isAfter(kept.at.add(const Duration(minutes: 1)))) return UnsentVerdict.drop;
  // A live channel, or an item without a length: nothing to resume.
  if (runtimeTicks == null || runtimeTicks <= 0) return UnsentVerdict.drop;
  final played = UserData.isPlayed(
    Duration(microseconds: kept.ticks ~/ 10),
    Duration(microseconds: runtimeTicks ~/ 10),
  );
  return switch (played) {
    true => UnsentVerdict.markPlayed,
    // No place is kept in something this short (the server's own line): a song.
    false => runtimeTicks < const Duration(minutes: 5).inMicroseconds * 10 ? UnsentVerdict.drop : UnsentVerdict.save,
    // Barely begun, which the server would not keep either.
    null => UnsentVerdict.drop,
  };
}

final unsentProgressProvider = Provider<UnsentProgress>(UnsentProgress.new);

/// The playback positions the server did not get - it was down, or the
/// network was gone - kept on this device until it can be told. Kept on every
/// failed report rather than at the end, so the place also survives the app
/// being closed or crashing before the connection is back.
class UnsentProgress {
  UnsentProgress(this._ref);

  final Ref _ref;

  static const _maxKept = 50;

  bool _sending = false;
  bool _started = false;

  /// Sends what an earlier run left, and from here on whatever is kept each
  /// time the connection comes back.
  void start() {
    if (_started) return;
    _started = true;
    _ref.listen(connectivityStatusProvider, (previous, next) {
      if (next != ConnectionState.offline) unawaited(send());
    });
    _ref.listen(userProvider.select((user) => user?.id), (previous, next) {
      if (next != null) unawaited(send());
    });
    unawaited(send());
  }

  /// A report for [itemId] at [ticks] did not reach the server. [at] is when
  /// it got there: a film paused hours ago is no newer for being closed now.
  void keep(String? itemId, int? ticks, {DateTime? at}) {
    final userId = _ref.read(userProvider)?.id;
    if (userId == null || itemId == null || ticks == null || ticks <= 0) return;
    final kept = _read()..removeWhere((entry) => entry.userId == userId && entry.itemId == itemId);
    kept.add((userId: userId, itemId: itemId, ticks: ticks, at: at ?? clock.now().toUtc()));
    _write(kept.length > _maxKept ? kept.sublist(kept.length - _maxKept) : kept);
  }

  /// A report for [itemId] did reach it, which is newer than what was kept.
  /// The server answers again, so the others can go too.
  void reached(String? itemId) {
    final kept = _read();
    if (kept.isEmpty) return;
    final userId = _ref.read(userProvider)?.id;
    final left = kept.where((entry) => entry.userId != userId || entry.itemId != itemId).toList();
    if (left.length != kept.length) _write(left);
    unawaited(send());
  }

  /// Tells the server what was kept for the account signed in. Stops at the
  /// first that fails; the rest waits for the next time.
  Future<void> send() async {
    if (_sending) return;
    _sending = true;
    try {
      final userId = _ref.read(userProvider)?.id;
      for (final entry in _read().where((entry) => entry.userId == userId)) {
        if (!await _sendOne(entry)) return;
        // Not when it was replaced by a newer one in the meantime.
        _write(_read()..remove(entry));
      }
    } catch (error) {
      _log.info('Kept progress stays kept: $error');
    } finally {
      _sending = false;
    }
  }

  Future<bool> _sendOne(UnsentPosition entry) async {
    final service = _ref.read(jellyApiProvider);
    // Not the service's own lookup, which answers from the downloads when the
    // server does not.
    final found = await service.api.itemsItemIdGet(userId: entry.userId, itemId: entry.itemId);
    if (found.statusCode == 404) return true;
    final item = found.body;
    if (!found.isSuccessful || item == null || _ref.read(userProvider)?.id != entry.userId) return false;

    final verdict = judgeUnsent(entry, lastPlayed: item.userData?.lastPlayedDate, runtimeTicks: item.runTimeTicks);
    if (verdict == UnsentVerdict.drop) return true;
    // Reported by a playback of it since the question was asked.
    if (!_read().contains(entry)) return true;
    final told = verdict == UnsentVerdict.markPlayed
        ? await service.api.userPlayedItemsItemIdPost(userId: entry.userId, itemId: entry.itemId, datePlayed: entry.at)
        : await service.api.userItemsItemIdUserDataPost(
            userId: entry.userId,
            itemId: entry.itemId,
            body: UpdateUserItemDataDto(
              playbackPositionTicks: entry.ticks,
              lastPlayedDate: entry.at,
              itemId: entry.itemId,
            ),
          );
    if (!told.isSuccessful) return false;
    _log.info(
      'Kept progress for ${entry.itemId} sent: ${verdict.name} '
      'at ${Duration(microseconds: entry.ticks ~/ 10)}, from ${entry.at}',
    );
    final data = told.body;
    if (data != null) _ref.read(userDataUpdatesProvider.notifier).note(entry.itemId, UserData.fromDto(data));
    return true;
  }

  List<UnsentPosition> _read() {
    try {
      final stored = _ref.read(sharedPreferencesProvider).getString(unsentProgressKey);
      if (stored == null) return [];
      return (jsonDecode(stored) as List)
          .map((entry) {
            final at = DateTime.tryParse(entry['at']?.toString() ?? '');
            if (entry case {
              'user': final String userId,
              'item': final String itemId,
              'ticks': final int ticks,
            } when at != null) {
              return (userId: userId, itemId: itemId, ticks: ticks, at: at);
            }
            return null;
          })
          .nonNulls
          .toList();
    } catch (_) {
      return [];
    }
  }

  void _write(List<UnsentPosition> kept) {
    try {
      final preferences = _ref.read(sharedPreferencesProvider);
      if (kept.isEmpty) {
        unawaited(preferences.remove(unsentProgressKey));
        return;
      }
      unawaited(
        preferences.setString(
          unsentProgressKey,
          jsonEncode([
            for (final entry in kept)
              {'user': entry.userId, 'item': entry.itemId, 'ticks': entry.ticks, 'at': entry.at.toIso8601String()},
          ]),
        ),
      );
    } catch (_) {}
  }

  /// What is kept for [itemId], for tests.
  @visibleForTesting
  UnsentPosition? keptFor(String itemId) => _read().firstWhereOrNull((entry) => entry.itemId == itemId);
}
