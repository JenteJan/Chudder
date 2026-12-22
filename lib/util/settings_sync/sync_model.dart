import 'dart:convert';
import 'dart:math' as math;

import 'package:collection/collection.dart';

import 'package:chudder/models/subtitles/subtitle_timing_memory.dart';
import 'package:chudder/util/hidden_series.dart';
import 'package:chudder/util/saved_library_filter.dart';
import 'package:chudder/util/synced_memory.dart';
import 'package:chudder/util/settings_transfer.dart';

/// Settings sync, the shape of it.
///
/// An account keeps one record of profiles: named sets of settings ("TV",
/// "Phone"), each section with when it was last changed and on which device.
/// A device follows one profile, section by section or keeping some of its
/// own, and pushes its changes to it. What the app remembers rather than what
/// someone set - languages remembered per show, collection queues, the
/// languages watched in - belongs to the person, not a profile, and is merged
/// across every device rather than replaced.

/// The kind of device a profile was made on, to suggest it to its own kind.
enum DeviceKind {
  phone,
  tablet,
  desktop,
  tv,
  web;

  static DeviceKind fromName(String? name) =>
      DeviceKind.values.firstWhereOrNull((kind) => kind.name == name) ?? desktop;
}

/// The sections that are settings, newest wins. The languages section is
/// one, for its rules - what it remembers per show travels as a memory.
const syncedSettingSections = [
  SettingsSection.app,
  SettingsSection.home,
  SettingsSection.player,
  SettingsSection.subtitles,
  SettingsSection.languages,
  SettingsSection.syncPlay,
  SettingsSection.books,
  SettingsSection.photos,
];

/// What version 0.16.0 syncs, per section: the fields it knows how to read
/// and write back. It drops any other from its settings, takes that for a
/// change made on its device just then and sends the whole section - over a
/// change just made elsewhere, and round again with every sync for as long as
/// a newer version put the field back.
///
/// So this list is closed. A field that is not on it travels beside the value
/// (see [SyncedSection.toJson]), where that version does not see it. This one
/// and later ones hand on what they do not know themselves.
const _knownToOldVersions = <SettingsSection, Set<String>>{
  SettingsSection.app: {
    'transcodeDownloadModel',
    'transcodeMusicDownloadModel',
    'timeOut',
    'nextUpDateCutoff',
    'updateNotificationsInterval',
    'themeMode',
    'themeColor',
    'singleColorTheme',
    'deriveColorsFromItem',
    'amoledBlack',
    'buttonLook',
    'imageKeepTime',
    'screensaverStyle',
    'blurUpcomingEpisodes',
    'selectedLocale',
    'enableMediaKeys',
    'askDownloadQuality',
    'expandSideBar',
    'showAllCollectionTypes',
    'maxConcurrentDownloads',
    'schemeVariant',
    'checkForUpdates',
    'shortcuts',
    'episodeFavoritePrefersShow',
    'hiddenBackdropTags',
  },
  SettingsSection.home: {'homeBanner', 'carouselSettings', 'nextUp', 'continueEpisodes', 'continueArt', 'cardPreviews'},
  SettingsSection.player: {
    'videoFit',
    'fillScreen',
    'nextVideoType',
    'recommendNextItem',
    'stillWatchingPrompt',
    'stillWatchingEpisodes',
    'segmentSkipSettings',
    'hotKeys',
    'screensaver',
    'enableSpeedBoost',
    'speedBoostRate',
    'enableDoubleTapSeek',
    'enableEdgeGestures',
    'enableReplayGain',
    'replayGainVolumeLevel',
    'enablePlayPauseFade',
    'minimizedVideoAsWindow',
    'subtitleDelayStepMs',
    'matchFilmLoudness',
  },
  SettingsSection.subtitles: {'fontWeight', 'color', 'outlineColor', 'outlineSize', 'backGroundColor', 'shadow'},
  SettingsSection.languages: {'askToRemember', 'rules'},
  SettingsSection.books: {'readDirection', 'initZoomState', 'cachePageZoom', 'keepPageZoom', 'disableScrollOnZoom'},
  SettingsSection.photos: {'repeat', 'mute', 'autoPlay', 'theaterMode', 'timer'},
};

/// One section in a profile: its stored value (decoded JSON, device-only
/// fields left out), when it was changed and where.
class SyncedSection {
  const SyncedSection({
    required this.value,
    required this.at,
    required this.by,
    this.byId = '',
    this.inPlainView = const {},
  });

  final Object? value;
  final DateTime at;

  /// The device that changed it, by name.
  final String by;

  /// The same device by its id: names repeat - two computers are both
  /// "Windows" - and a device must know its own changes when they come back
  /// to it. Empty in what older versions wrote.
  final String byId;

  /// The fields the record held in the value itself. One of them that is not
  /// [_knownToOldVersions] was put there by a version between the two, which
  /// looks for it there: it stays, or that one would put it back every time.
  final Set<String> inPlainView;

  /// As it is written for [section]: `v` is the value as old versions know
  /// it, `x` the fields they do not.
  Map<String, Object?> toJson(SettingsSection section) {
    final value = this.value;
    final known = _knownToOldVersions[section];
    final beside = <String, Object?>{
      if (value is Map && known != null)
        for (final entry in value.entries)
          if (!known.contains('${entry.key}'.split('@').first) && !inPlainView.contains(entry.key))
            '${entry.key}': entry.value,
    };
    return {
      'v': beside.isEmpty
          ? value
          : {
              for (final entry in (value as Map).entries)
                if (!beside.containsKey(entry.key)) '${entry.key}': entry.value,
            },
      if (beside.isNotEmpty) 'x': beside,
      'at': at.toUtc().toIso8601String(),
      'by': by,
      if (byId.isNotEmpty) 'id': byId,
    };
  }

  static SyncedSection? fromJson(Object? json) {
    if (json is! Map) return null;
    final at = DateTime.tryParse('${json['at']}');
    if (at == null) return null;
    final value = json['v'];
    final beside = json['x'];
    return SyncedSection(
      value: value is Map && beside is Map ? {...value, ...beside} : value,
      at: at,
      by: '${json['by'] ?? ''}',
      byId: '${json['id'] ?? ''}',
      inPlainView: value is Map ? {for (final key in value.keys) '$key'} : const {},
    );
  }
}

/// A named set of settings on the account.
class SyncProfile {
  const SyncProfile({
    required this.id,
    required this.name,
    required this.kind,
    this.sections = const {},
    required this.updatedAt,
    this.updatedBy = '',
  });

  final String id;
  final String name;
  final DeviceKind kind;
  final Map<SettingsSection, SyncedSection> sections;
  final DateTime updatedAt;
  final String updatedBy;

  SyncProfile copyWith({
    String? name,
    DeviceKind? kind,
    Map<SettingsSection, SyncedSection>? sections,
    DateTime? updatedAt,
    String? updatedBy,
  }) =>
      SyncProfile(
        id: id,
        name: name ?? this.name,
        kind: kind ?? this.kind,
        sections: sections ?? this.sections,
        updatedAt: updatedAt ?? this.updatedAt,
        updatedBy: updatedBy ?? this.updatedBy,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'kind': kind.name,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'updatedBy': updatedBy,
        'sections': {for (final entry in sections.entries) entry.key.name: entry.value.toJson(entry.key)},
      };

  static SyncProfile? fromJson(Object? json) {
    if (json is! Map || json['id'] is! String) return null;
    final sections = <SettingsSection, SyncedSection>{};
    final raw = json['sections'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        final section = SettingsSection.values.firstWhereOrNull((s) => s.name == entry.key);
        final value = SyncedSection.fromJson(entry.value);
        if (section != null && value != null) sections[section] = value;
      }
    }
    return SyncProfile(
      id: json['id'] as String,
      name: '${json['name'] ?? ''}',
      kind: DeviceKind.fromName('${json['kind']}'),
      sections: sections,
      updatedAt: DateTime.tryParse('${json['updatedAt']}') ?? DateTime.fromMillisecondsSinceEpoch(0),
      updatedBy: '${json['updatedBy'] ?? ''}',
    );
  }
}

/// A profile as it was before a change, to go back to.
class ProfileVersion {
  const ProfileVersion({required this.profile, required this.replacedAt, required this.replacedBy});

  final SyncProfile profile;
  final DateTime replacedAt;
  final String replacedBy;

  Map<String, Object?> toJson() => {
        'profile': profile.toJson(),
        'replacedAt': replacedAt.toUtc().toIso8601String(),
        'replacedBy': replacedBy,
      };

  static ProfileVersion? fromJson(Object? json) {
    if (json is! Map) return null;
    final profile = SyncProfile.fromJson(json['profile']);
    final at = DateTime.tryParse('${json['replacedAt']}');
    if (profile == null || at == null) return null;
    return ProfileVersion(profile: profile, replacedAt: at, replacedBy: '${json['replacedBy'] ?? ''}');
  }
}

/// The memories kept as a list of [SyncedMemoryEntry]s, merged per entry with
/// the latest change winning. One line here is all a new one needs to travel:
/// the record, the merge, the accounts kept apart and the engine go over
/// these. The record keeps each under its name, so a name never changes.
enum MemoryList {
  /// Shows hidden from Next up and Continue watching, and put back.
  hidden(SettingsSection.hiddenSeries, HiddenSeries.fromMap),

  /// What is known of subtitle files' timing, and the corrections chosen.
  subtitleTimings(SettingsSection.subtitleTimings, SubtitleTimingMemory.fromMap, keep: 2000),

  /// Library filters saved under a name, and those removed.
  savedFilters(SettingsSection.savedFilters, SavedLibraryFilter.fromMap);

  const MemoryList(this.section, this.read, {this.keep = 500});

  /// Where this device keeps it.
  final SettingsSection section;

  /// One stored entry, or null for one that cannot be read.
  final SyncedMemoryEntry? Function(Object? map) read;

  /// At most this many are kept, the latest.
  final int keep;
}

/// What the app remembers for the person, merged across devices.
class SyncMemories {
  const SyncMemories({
    this.remembered = const {},
    this.queues = const [],
    this.watched = const {},
    this.lists = const {},
    this.updatedAt,
  });

  /// Language choices per show, collection or playlist, by their key, as the
  /// language preferences store them (each with its `savedAt`).
  final Map<String, Map<String, Object?>> remembered;

  /// Collection queues as stored (each with its scope id and `savedAt`).
  final List<Map<String, Object?>> queues;

  /// Languages watched in: code to [score, day].
  final Map<String, List<num>> watched;

  /// The entries of each [MemoryList] as stored, each with its `savedAt`.
  final Map<MemoryList, List<Map<String, Object?>>> lists;

  List<Map<String, Object?>> list(MemoryList which) => lists[which] ?? const [];

  final DateTime? updatedAt;

  bool get isEmpty =>
      remembered.isEmpty && queues.isEmpty && watched.isEmpty && lists.values.every((entries) => entries.isEmpty);

  Map<String, Object?> toJson() => {
        'remembered': remembered,
        'queues': queues,
        'watched': watched,
        for (final which in MemoryList.values) which.name: list(which),
        'updatedAt': updatedAt?.toUtc().toIso8601String(),
      };

  static SyncMemories fromJson(Object? json) {
    if (json is! Map) return const SyncMemories();
    final remembered = <String, Map<String, Object?>>{};
    final rawRemembered = json['remembered'];
    if (rawRemembered is Map) {
      for (final entry in rawRemembered.entries) {
        if (entry.value is Map) remembered['${entry.key}'] = Map<String, Object?>.from(entry.value as Map);
      }
    }
    final queues = <Map<String, Object?>>[
      for (final queue in (json['queues'] is List ? json['queues'] as List : const []))
        if (queue is Map) Map<String, Object?>.from(queue),
    ];
    final watched = <String, List<num>>{};
    final rawWatched = json['watched'];
    if (rawWatched is Map) {
      for (final entry in rawWatched.entries) {
        final value = entry.value;
        if (value is List && value.length == 2 && value.every((n) => n is num)) {
          watched['${entry.key}'] = [value[0] as num, value[1] as num];
        }
      }
    }
    return SyncMemories(
      remembered: remembered,
      queues: queues,
      watched: watched,
      lists: {
        for (final which in MemoryList.values)
          which: [
            for (final entry in (json[which.name] is List ? json[which.name] as List : const []))
              if (which.read(entry) != null) Map<String, Object?>.from(entry as Map),
          ],
      },
      updatedAt: DateTime.tryParse('${json['updatedAt']}'),
    );
  }

  static DateTime _savedAt(Map<String, Object?> entry) =>
      DateTime.tryParse('${entry['savedAt']}') ?? DateTime.fromMillisecondsSinceEpoch(0);

  /// Both sides together: each remembered choice and each collection queue
  /// as most recently saved anywhere; each watched language counted as much
  /// as the side that counted it most (adding them up would count a play
  /// again every time two devices met).
  static SyncMemories merge(SyncMemories a, SyncMemories b) {
    final remembered = <String, Map<String, Object?>>{...a.remembered};
    b.remembered.forEach((key, entry) {
      final mine = remembered[key];
      if (mine == null || _savedAt(entry).isAfter(_savedAt(mine))) remembered[key] = entry;
    });

    String queueKey(Map<String, Object?> queue) => '${queue['userId']}:${queue['id']}';
    final queues = <String, Map<String, Object?>>{for (final queue in a.queues) queueKey(queue): queue};
    for (final queue in b.queues) {
      final mine = queues[queueKey(queue)];
      if (mine == null || _savedAt(queue).isAfter(_savedAt(mine))) queues[queueKey(queue)] = queue;
    }
    // At most as many as one device keeps, the latest.
    final sortedQueues = queues.values.sorted((x, y) => _savedAt(x).compareTo(_savedAt(y)));
    final keptQueues = sortedQueues.length > 20 ? sortedQueues.sublist(sortedQueues.length - 20) : sortedQueues;

    final today = DateTime.now().millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
    double now(List<num> entry) => entry[0] * math.pow(0.5, (today - entry[1]) / 60).toDouble();
    final watched = <String, List<num>>{...a.watched};
    b.watched.forEach((code, entry) {
      final mine = watched[code];
      if (mine == null || now(entry) > now(mine)) watched[code] = entry;
    });

    final latest = [a.updatedAt, b.updatedAt].nonNulls.maxOrNull;
    return SyncMemories(
      remembered: remembered,
      queues: keptQueues,
      watched: watched,
      // Per entry the latest: a show hidden or put back, a filter saved or
      // removed.
      lists: {
        for (final which in MemoryList.values)
          which: mergeLatest(
            a.list(which).map(which.read).nonNulls,
            b.list(which).map(which.read).nonNulls,
            keep: which.keep,
          ).map((entry) => entry.toMap()).toList(),
      },
      updatedAt: latest,
    );
  }

  /// The same memories, changed at [at].
  SyncMemories stampedAt(DateTime at) => SyncMemories(
        remembered: remembered,
        queues: queues,
        watched: watched,
        lists: lists,
        updatedAt: at,
      );

  /// Only what belongs to the account [userId]: what another account on the
  /// same device remembers stays on the device, out of this account's
  /// record. An entry without an account (none are written so) counts as
  /// this one's. The watched languages are the device's, kept as they are.
  SyncMemories forUser(String userId) => _where((owner) => owner.isEmpty || owner == userId);

  /// What belongs to accounts other than [userId]; see [forUser].
  SyncMemories otherUsers(String userId) =>
      _where((owner) => owner.isNotEmpty && owner != userId, watched: const {});

  /// These memories with [other]'s added, for lists that share no entry.
  SyncMemories plus(SyncMemories other) => SyncMemories(
        remembered: {...other.remembered, ...remembered},
        queues: [...queues, ...other.queues],
        watched: {...other.watched, ...watched},
        lists: {
          for (final which in MemoryList.values) which: [...list(which), ...other.list(which)],
        },
        updatedAt: updatedAt,
      );

  SyncMemories _where(bool Function(String owner) keep, {Map<String, List<num>>? watched}) {
    bool mine(Map<String, Object?> entry) => keep(entry['userId']?.toString() ?? '');
    return SyncMemories(
      remembered: {
        for (final entry in remembered.entries)
          if (mine(entry.value)) entry.key: entry.value,
      },
      queues: queues.where(mine).toList(),
      watched: watched ?? this.watched,
      lists: {for (final which in MemoryList.values) which: list(which).where(mine).toList()},
      updatedAt: updatedAt,
    );
  }

  /// The same memories, whatever order they were put together in.
  bool sameAs(SyncMemories other) => _canonical(toJson()) == _canonical(other.toJson());

  static String _canonical(Map<String, Object?> json) {
    final copy = Map.of(json)..remove('updatedAt');
    for (final key in ['queues', for (final which in MemoryList.values) which.name]) {
      copy[key] = (copy[key] as List).cast<Map<String, Object?>>().map(canonicalJson).toList()..sort();
    }
    return canonicalJson(copy);
  }
}

/// JSON with its maps' keys in order, to compare two values by content.
String canonicalJson(Object? value) {
  Object? sort(Object? v) {
    if (v is Map) {
      final keys = v.keys.map((k) => '$k').toList()..sort();
      return {for (final key in keys) key: sort(v[key])};
    }
    if (v is List) return v.map(sort).toList();
    return v;
  }

  return jsonEncode(sort(value));
}

/// Everything the account keeps for sync: its profiles, each one's earlier
/// versions, and the memories.
/// A device that syncs, as the account lists it: so a profile can say which
/// devices are on it, and an old one can be taken off the list.
class SyncDevice {
  const SyncDevice({
    required this.id,
    required this.name,
    required this.kind,
    this.profileId,
    required this.lastSeen,
  });

  final String id;
  final String name;
  final DeviceKind kind;
  final String? profileId;
  final DateTime lastSeen;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'kind': kind.name,
        'profileId': profileId,
        'lastSeen': lastSeen.toUtc().toIso8601String(),
      };

  static SyncDevice? fromJson(Object? json) {
    if (json is! Map || json['id'] is! String) return null;
    return SyncDevice(
      id: json['id'] as String,
      name: '${json['name'] ?? ''}',
      kind: DeviceKind.fromName('${json['kind']}'),
      profileId: json['profileId'] as String?,
      lastSeen: DateTime.tryParse('${json['lastSeen']}') ?? DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

/// One change to a profile, as the recent changes list it: the parts one
/// device changed in one sitting, with what they were before - to undo.
class ProfileChange {
  const ProfileChange({required this.at, required this.by, required this.before});

  final DateTime at;
  final String by;

  /// The parts changed, each with its value before the change (null: the
  /// part did not exist yet).
  final Map<SettingsSection, Object?> before;
}

/// Everything the account keeps for sync: its profiles, each one's earlier
/// versions, the devices, and the memories.
class SyncRecord {
  const SyncRecord({
    this.profiles = const [],
    this.history = const {},
    this.memories = const SyncMemories(),
    this.devices = const {},
  });

  final List<SyncProfile> profiles;
  final Map<String, List<ProfileVersion>> history;
  final SyncMemories memories;
  final Map<String, SyncDevice> devices;

  /// Versions kept per profile.
  static const maxHistory = 20;

  static const format = 'chudder-sync';
  static const version = 1;

  SyncProfile? profile(String? id) => profiles.firstWhereOrNull((profile) => profile.id == id);

  SyncRecord copyWith({
    List<SyncProfile>? profiles,
    Map<String, List<ProfileVersion>>? history,
    SyncMemories? memories,
    Map<String, SyncDevice>? devices,
  }) =>
      SyncRecord(
        profiles: profiles ?? this.profiles,
        history: history ?? this.history,
        memories: memories ?? this.memories,
        devices: devices ?? this.devices,
      );

  /// [profile] in place of the one with its id (or added), the one it
  /// replaces kept as a version to go back to - unless it was changed by the
  /// same device within [coalesce], which would only fill the history with
  /// every step of one sitting.
  SyncRecord withProfile(
    SyncProfile profile, {
    required DateTime now,
    required String device,
    Duration coalesce = const Duration(minutes: 10),
  }) {
    final before = this.profile(profile.id);
    final versions = [...?history[profile.id]];
    if (before != null) {
      final last = versions.lastOrNull;
      final sameSitting = last != null && last.replacedBy == device && now.difference(last.replacedAt) < coalesce;
      if (!sameSitting && canonicalJson(before.toJson()['sections']) != canonicalJson(profile.toJson()['sections'])) {
        versions.add(ProfileVersion(profile: before, replacedAt: now, replacedBy: device));
      }
    }
    return copyWith(
      profiles: [
        for (final existing in profiles) existing.id == profile.id ? profile : existing,
        if (before == null) profile,
      ],
      history: {
        ...history,
        profile.id: versions.length > maxHistory ? versions.sublist(versions.length - maxHistory) : versions,
      },
    );
  }

  SyncRecord withoutProfile(String id) => copyWith(
        profiles: profiles.where((profile) => profile.id != id).toList(),
        history: Map.of(history)..remove(id),
      );

  SyncRecord withMemories(SyncMemories memories) => copyWith(memories: memories);

  SyncRecord withDevice(SyncDevice device) => copyWith(devices: {...devices, device.id: device});

  SyncRecord withoutDevice(String id) => copyWith(devices: Map.of(devices)..remove(id));

  /// Without the devices last seen before [cutoff], apart from [keep]. Only
  /// the list: the profiles and their settings stay, and a device that comes
  /// back puts itself on it again.
  SyncRecord withoutDevicesSeenBefore(DateTime cutoff, {required String keep}) => copyWith(devices: {
        for (final entry in devices.entries)
          if (entry.key == keep || !entry.value.lastSeen.isBefore(cutoff)) entry.key: entry.value,
      });

  /// The devices on [profileId], the latest seen first.
  List<SyncDevice> devicesOn(String profileId) => devices.values
      .where((device) => device.profileId == profileId)
      .sorted((a, b) => b.lastSeen.compareTo(a.lastSeen));

  /// [profileId]'s changes, the latest first: each kept version against the
  /// one after it (or the profile as it is now).
  List<ProfileChange> changesOf(String profileId) {
    final current = profile(profileId);
    final versions = history[profileId] ?? const <ProfileVersion>[];
    final changes = <ProfileChange>[];
    for (var i = 0; i < versions.length; i++) {
      final before = versions[i].profile;
      final after = i + 1 < versions.length ? versions[i + 1].profile : current;
      if (after == null) continue;
      final changed = <SettingsSection, Object?>{
        for (final section in {...before.sections.keys, ...after.sections.keys})
          if (canonicalJson(before.sections[section]?.value) != canonicalJson(after.sections[section]?.value))
            section: before.sections[section]?.value,
      };
      if (changed.isEmpty) continue;
      changes.add(ProfileChange(at: versions[i].replacedAt, by: versions[i].replacedBy, before: changed));
    }
    return changes.reversed.toList();
  }

  /// The record as the display preferences hold it: a few keys of text.
  Map<String, String> toPrefs() => {
        'format': format,
        'version': '$version',
        'profiles': jsonEncode(profiles.map((profile) => profile.toJson()).toList()),
        'history': jsonEncode(history.map((id, versions) => MapEntry(id, versions.map((v) => v.toJson()).toList()))),
        'memories': jsonEncode(memories.toJson()),
        'devices': jsonEncode(devices.values.map((device) => device.toJson()).toList()),
      };

  static SyncRecord fromPrefs(Map<String, Object?>? prefs) {
    if (prefs == null || prefs['format'] != format) return const SyncRecord();
    Object? decode(String key) {
      final raw = prefs[key];
      if (raw is! String || raw.isEmpty) return null;
      try {
        return jsonDecode(raw);
      } catch (_) {
        return null;
      }
    }

    final profiles = decode('profiles');
    final history = decode('history');
    final devices = decode('devices');
    return SyncRecord(
      profiles: (profiles is List ? profiles : const []).map(SyncProfile.fromJson).nonNulls.toList(),
      history: {
        if (history is Map)
          for (final entry in history.entries)
            '${entry.key}':
                (entry.value is List ? entry.value as List : const []).map(ProfileVersion.fromJson).nonNulls.toList(),
      },
      memories: SyncMemories.fromJson(decode('memories')),
      devices: {
        for (final device in (devices is List ? devices : const []).map(SyncDevice.fromJson).nonNulls)
          device.id: device,
      },
    );
  }
}

/// What a device knows of a section it follows: what it last held, when that
/// changed here, and which profile version it last matched.
class LocalSection {
  const LocalSection({required this.hash, required this.changedAt, this.syncedAt});

  /// [canonicalJson] of the value held here.
  final String hash;

  /// When this device last saw the value change here.
  final DateTime changedAt;

  /// The profile's time for this section when this device last matched it -
  /// pushed or pulled. Null: never.
  final DateTime? syncedAt;

  bool get changedSinceSync => syncedAt == null || changedAt.isAfter(syncedAt!);

  LocalSection copyWith({String? hash, DateTime? changedAt, DateTime? syncedAt}) => LocalSection(
        hash: hash ?? this.hash,
        changedAt: changedAt ?? this.changedAt,
        syncedAt: syncedAt ?? this.syncedAt,
      );

  Map<String, Object?> toJson() => {
        'hash': hash,
        'changedAt': changedAt.toUtc().toIso8601String(),
        'syncedAt': syncedAt?.toUtc().toIso8601String(),
      };

  static LocalSection? fromJson(Object? json) {
    if (json is! Map) return null;
    final changedAt = DateTime.tryParse('${json['changedAt']}');
    if (changedAt == null) return null;
    return LocalSection(
      hash: '${json['hash'] ?? ''}',
      changedAt: changedAt,
      syncedAt: DateTime.tryParse('${json['syncedAt']}'),
    );
  }
}

/// What to do with one section when this device and its profile meet.
enum SectionAction { none, pull, push }

/// The rule for one section: whichever side changed since the two last
/// matched goes to the other; when both did, the later change wins.
///
/// [same] says whether the two hold the same for this device; without it
/// the values are compared whole, by [localHash].
SectionAction decideSection({
  required LocalSection? local,
  required SyncedSection? remote,
  required String localHash,
  bool? same,
}) {
  if (remote == null) return SectionAction.push;
  if (same ?? canonicalJson(remote.value) == localHash) return SectionAction.none;
  if (local == null) {
    // Never synced here: the profile is what this device signed up to follow.
    return SectionAction.pull;
  }
  final remoteChanged = local.syncedAt == null || remote.at.isAfter(local.syncedAt!);
  final localChanged = local.changedSinceSync;
  if (remoteChanged && localChanged) {
    return remote.at.isAfter(local.changedAt) ? SectionAction.pull : SectionAction.push;
  }
  if (remoteChanged) return SectionAction.pull;
  if (localChanged) return SectionAction.push;
  // Neither changed, yet they differ: the profile's is the one followed.
  return SectionAction.pull;
}
