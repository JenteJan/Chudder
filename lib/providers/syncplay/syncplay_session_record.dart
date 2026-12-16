import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_group_gone.dart';
import 'package:chudder/providers/user_provider.dart';

/// The SyncPlay group this copy of the app was last in, kept on disk while it
/// is in one, so that after a crash or a restart - or a connection drop that
/// ended the group - the person can be offered to go back to it, or to start
/// the same thing again.
///
/// Written on joining and then at most every [SyncPlaySessionRecord.refreshEvery]
/// while in the group; taken away when the person leaves the group themselves.
@immutable
class SyncPlaySessionRecord {
  const SyncPlaySessionRecord({
    required this.userId,
    required this.groupId,
    required this.savedAt,
    this.groupName,
    this.itemId,
    this.itemName,
    this.positionTicks = 0,
    this.runtimeTicks,
  });

  final String userId;
  final String groupId;
  final String? groupName;

  /// What the group was playing, if anything.
  final String? itemId;
  final String? itemName;
  final int positionTicks;
  final int? runtimeTicks;

  /// When the app last wrote this: about when it was last alive in the group.
  final DateTime savedAt;

  /// How long after the app closed the offer still stands.
  static const maxAge = Duration(minutes: 5);

  /// How often the record is brought up to date while nothing about the
  /// group changes, which is how close [savedAt] is to the moment it closed.
  static const refreshEvery = Duration(seconds: 30);

  /// Less than this left of the item, and starting it again is not offered.
  static const minTimeLeft = Duration(minutes: 1);

  Duration get position => Duration(microseconds: positionTicks ~/ 10);

  /// How much of the item is left from [position], when its length is known.
  Duration? get timeLeft => runtimeTicks == null ? null : Duration(microseconds: (runtimeTicks! - positionTicks) ~/ 10);

  bool isFresh(DateTime now) {
    final age = now.toUtc().difference(savedAt);
    // A clock set back would make anything look new; a minute of slack.
    return age < maxAge && age > const Duration(minutes: -1);
  }

  /// Whether there is something to start again: an item, with time left in it.
  bool get canStartAgain {
    if (itemId == null) return false;
    final left = timeLeft;
    return left == null || left >= minTimeLeft;
  }

  /// The same group, item and position, without the time it was written.
  bool sameAs(SyncPlaySessionRecord other) =>
      other.userId == userId &&
      other.groupId == groupId &&
      other.groupName == groupName &&
      other.itemId == itemId &&
      other.itemName == itemName;

  Map<String, dynamic> toJson() => {
    'userId': userId,
    'groupId': groupId,
    'groupName': groupName,
    'itemId': itemId,
    'itemName': itemName,
    'positionTicks': positionTicks,
    'runtimeTicks': runtimeTicks,
    'savedAt': savedAt.toUtc().toIso8601String(),
  };

  static SyncPlaySessionRecord? fromJson(Object? json) {
    if (json is! Map) return null;
    final userId = json['userId'];
    final groupId = json['groupId'];
    final savedAt = DateTime.tryParse(json['savedAt'] as String? ?? '');
    if (userId is! String || groupId is! String || savedAt == null) return null;
    return SyncPlaySessionRecord(
      userId: userId,
      groupId: groupId,
      savedAt: savedAt.toUtc(),
      groupName: json['groupName'] as String?,
      itemId: json['itemId'] as String?,
      itemName: json['itemName'] as String?,
      positionTicks: (json['positionTicks'] as num?)?.toInt() ?? 0,
      runtimeTicks: (json['runtimeTicks'] as num?)?.toInt(),
    );
  }

  static SyncPlaySessionRecord? decode(String? source) {
    if (source == null || source.isEmpty) return null;
    try {
      return fromJson(jsonDecode(source));
    } catch (_) {
      return null;
    }
  }

  String encode() => jsonEncode(toJson());
}

/// Where this copy of the app keeps its [SyncPlaySessionRecord]. One per
/// device id, so two windows on one computer - each with a device id of its
/// own (see `deviceIdForThisInstance`) - each keep their own.
abstract class SyncPlaySessionStore {
  Future<SyncPlaySessionRecord?> read();
  Future<void> write(SyncPlaySessionRecord record);
  Future<void> clear();
}

/// In shared preferences, for a phone, a television or the web: one copy of
/// the app at a time.
class PrefsSyncPlaySessionStore implements SyncPlaySessionStore {
  PrefsSyncPlaySessionStore(this.prefs, this.key);

  final SharedPreferences prefs;
  final String key;

  @override
  Future<SyncPlaySessionRecord?> read() async => SyncPlaySessionRecord.decode(prefs.getString(key));

  @override
  Future<void> write(SyncPlaySessionRecord record) => prefs.setString(key, record.encode());

  @override
  Future<void> clear() => prefs.remove(key);
}

/// In a file of its own, on a computer. Shared preferences there are one
/// file that every copy of the app rewrites whole from what it read at
/// start, so two windows in groups wrote each other's record away.
class FileSyncPlaySessionStore implements SyncPlaySessionStore {
  FileSyncPlaySessionStore(this.fileName, {Future<Directory> Function()? directory})
    : _directory = directory ?? getApplicationSupportDirectory;

  final String fileName;
  final Future<Directory> Function() _directory;

  Future<File> get _file async => File('${(await _directory()).path}${Platform.pathSeparator}$fileName');

  @override
  Future<SyncPlaySessionRecord?> read() async {
    try {
      final file = await _file;
      if (!await file.exists()) return null;
      return SyncPlaySessionRecord.decode(await file.readAsString());
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(SyncPlaySessionRecord record) async {
    try {
      await (await _file).writeAsString(record.encode(), flush: true);
    } catch (_) {
      // Only an offer is lost.
    }
  }

  @override
  Future<void> clear() async {
    try {
      final file = await _file;
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}

/// Kept in memory only: for the tests, and for no signed-in user.
class MemorySyncPlaySessionStore implements SyncPlaySessionStore {
  SyncPlaySessionRecord? record;

  @override
  Future<SyncPlaySessionRecord?> read() async => record;

  @override
  Future<void> write(SyncPlaySessionRecord record) async => this.record = record;

  @override
  Future<void> clear() async => record = null;
}

final syncPlaySessionStoreProvider = Provider<SyncPlaySessionStore>((ref) {
  final deviceId = ref.watch(userProvider.select((user) => user?.credentials.serverDeviceId));
  if (deviceId == null || deviceId.isEmpty) return MemorySyncPlaySessionStore();
  final safe = deviceId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    return FileSyncPlaySessionStore('syncplay-session-$safe.json');
  }
  return PrefsSyncPlaySessionStore(ref.watch(sharedPreferencesProvider), 'syncPlaySession.$safe');
});

/// What the person can be offered about a SyncPlay group they were in.
enum SyncPlaySessionOfferKind {
  /// The group is still there: go back into it.
  rejoin,

  /// The group is gone; its item is known: start a new group with it.
  startAgain,
}

@immutable
class SyncPlaySessionOffer {
  const SyncPlaySessionOffer({required this.kind, required this.record, this.reason});

  final SyncPlaySessionOfferKind kind;
  final SyncPlaySessionRecord record;

  /// Why the group was lost, when that is known (it is not after a restart).
  final SyncPlayGroupGone? reason;
}

/// What to offer for [record], given the groups the server has now ([groups],
/// null when it could not be asked). Nothing for a record that is not this
/// user's, is older than [SyncPlaySessionRecord.maxAge], or when the server
/// could not be asked.
SyncPlaySessionOffer? syncPlaySessionOfferFor(
  SyncPlaySessionRecord? record, {
  required String? userId,
  required List<GroupInfoDto>? groups,
  DateTime? now,
  SyncPlayGroupGone? reason,
}) {
  if (record == null || record.userId != userId || !record.isFresh(now ?? clock.now())) return null;
  if (groups == null) return null;
  if (groups.any((group) => group.groupId == record.groupId)) {
    return SyncPlaySessionOffer(kind: SyncPlaySessionOfferKind.rejoin, record: record, reason: reason);
  }
  if (!record.canStartAgain) return null;
  return SyncPlaySessionOffer(kind: SyncPlaySessionOfferKind.startAgain, record: record, reason: reason);
}

/// The offer waiting to be put to the person; the app's home shows it (see
/// `SyncPlaySessionOfferHost`).
final syncPlaySessionOfferProvider = StateProvider<SyncPlaySessionOffer?>((ref) => null);
