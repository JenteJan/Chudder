import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/home_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/recommended_model.dart';
import 'package:chudder/models/views_model.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/dashboard_provider.dart';
import 'package:chudder/providers/labels/label_items_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/library_cache/library_cache.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/views_provider.dart';

/// The shape of a snapshot file. A file of any other version is ignored.
const kHomeSnapshotSchema = 1;

/// How many things a snapshot holds at most, over every row together. Rows
/// are filled from the top of the page down, so what goes when there are
/// more is the browse rows at the bottom.
const kHomeSnapshotMaxItems = 400;

/// How many things of one row are kept: more than a wide screen shows, and
/// the rest come with the server's answer.
const kHomeSnapshotRowItems = 24;

/// The same for the browse rows at the bottom of the page, which are only
/// reached by scrolling and are dealt again by the server anyway.
const kHomeSnapshotBrowseRowItems = 12;

/// A file larger than this is not read: something other than this wrote it.
const kHomeSnapshotMaxBytes = 4 * 1024 * 1024;

/// How long after the last fresh answer the snapshot is written. Home's parts
/// arrive one after another, and they are written once, together.
const _writeDelay = Duration(seconds: 2);

/// What a thing's server answer is kept without: everything a card, the
/// banner and a library tile do not draw. The streams were most of the bytes,
/// and the paths are where the server keeps its files.
const _leftOut = {
  'MediaSources',
  'MediaStreams',
  'People',
  'Chapters',
  'Trickplay',
  'ExternalUrls',
  'RemoteTrailers',
  'ProviderIds',
  'Path',
  'Tags',
  'GenreItems',
  'LockedFields',
  'SpecialFeatureCount',
};

/// Where the snapshots are kept: a folder of the app's cache, or null where
/// there is none to use - on the web, and under the tests, which hand one in.
final homeSnapshotDirectoryProvider = Provider<Future<Directory?>>(
  (ref) => _cacheFolder(),
);

Future<Directory?> _cacheFolder() async {
  if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) return null;
  try {
    return Directory(
      p.join((await getApplicationCacheDirectory()).path, 'home_snapshot'),
    );
  } catch (_) {
    return null;
  }
}

final homeSnapshotProvider = Provider<HomeSnapshotStore>((ref) {
  final store = HomeSnapshotStore(ref)..resolveFolder();
  ref.onDispose(store.dispose);
  return store;
});

/// Whose snapshot [user]'s is: the server and the account on it. Null with
/// nobody signed in.
String? homeSnapshotOwner(AccountModel? user) {
  if (user == null || user.id.isEmpty) return null;
  final server = user.credentials.serverId;
  // An account kept from before servers had ids to go by: the address, as a
  // number, so the file name does not carry it.
  return '${server.isNotEmpty ? server : _fnv(user.credentials.url)}.${user.id}';
}

String _fnv(String text) {
  var hash = 0x811c9dc5;
  for (final unit in text.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16);
}

/// Home as it was last time: which things each row held, and what the server
/// said about each of them. What [HomeSnapshotStore.restore] hands back.
class HomeSnapshot with SnapshotItems {
  HomeSnapshot({
    required this.owner,
    required this.items,
    required this.rawItems,
    required this.home,
    required this.bannerSource,
    required this.genres,
    required this.suggestions,
    required this.views,
    required this.dashboardViews,
    required this.latest,
    this.labelRows = const {},
  });

  final String owner;

  @override
  final Map<String, BaseItemDto> items;

  /// The same, as it was stored, so a thing that is still on Home when the
  /// next snapshot is written does not have to be written out again.
  final Map<String, String> rawItems;

  /// The rows of things to carry on with and the banner's own, by name - see
  /// [HomeSnapshotStore] for the names.
  final Map<String, List<String>> home;
  final String? bannerSource;
  final List<HomeSnapshotRow> genres;
  final List<HomeSnapshotRow> suggestions;

  /// The libraries, in the side bar's order and in Home's.
  final List<String> views;
  final List<String> dashboardViews;

  /// Each library's Latest row.
  final Map<String, List<String>> latest;

  /// The rows of the labels that fill themselves by filters, by label.
  final Map<String, List<String>> labelRows;

  static HomeSnapshot? decode(String text, {String? owner}) {
    try {
      final root = jsonDecode(text);
      if (root is! Map<String, dynamic> ||
          root['schema'] != kHomeSnapshotSchema) {
        return null;
      }
      final storedOwner = root['owner'];
      if (storedOwner is! String || (owner != null && storedOwner != owner)) {
        return null;
      }
      final layout = root['layout'];
      final stored = root['items'];
      if (layout is! Map<String, dynamic> || stored is! Map<String, dynamic>) {
        return null;
      }

      final items = <String, BaseItemDto>{};
      final raw = <String, String>{};
      stored.forEach((id, value) {
        if (value is! Map<String, dynamic>) return;
        try {
          items[id] = BaseItemDto.fromJson(value);
          raw[id] = jsonEncode(value);
        } catch (_) {
          // One thing the snapshot cannot read is one card fewer.
        }
      });

      // Nothing it can draw: no snapshot at all, rather than an empty page
      // passing for an answer.
      if (items.isEmpty) return null;

      final home = _map(layout['home']);
      final views = _map(layout['views']);
      final latest = _map(views['latest']);
      return HomeSnapshot(
        owner: storedOwner,
        items: items,
        rawItems: raw,
        home: {for (final row in _homeRows) row: _ids(home[row])},
        bannerSource: home['bannerSource'] is String
            ? home['bannerSource'] as String
            : null,
        genres: _rows(home['genres']),
        suggestions: _rows(home['suggestions']),
        views: _ids(views['all']),
        dashboardViews: _ids(views['dashboard']),
        latest: {
          for (final entry in latest.entries) entry.key: _ids(entry.value),
        },
        labelRows: {
          for (final entry in _map(home['labelRows']).entries)
            entry.key: _ids(entry.value),
        },
      );
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic> _map(Object? value) =>
      value is Map<String, dynamic> ? value : const {};

  static List<String> _ids(Object? value) =>
      value is List ? value.whereType<String>().toList() : const [];

  static List<HomeSnapshotRow> _rows(Object? value) =>
      HomeSnapshotRow.decodeAll(value);
}

/// The things a snapshot keeps, by id, and the models made of them.
mixin SnapshotItems {
  /// What the server said about each thing, by id.
  Map<String, BaseItemDto> get items;

  /// The models of the things [ids] names, made once each however many rows
  /// share them, and leaving out any the snapshot has nothing for.
  List<ItemBaseModel> models(
    Iterable<String> ids,
    Map<String, ItemBaseModel> made,
    Ref ref,
  ) => [
    for (final id in ids)
      if (items[id] case final dto?)
        made[id] ??= ItemBaseModel.fromBaseDto(dto, ref),
  ];
}

/// A row of things as a snapshot keeps it: which row it is - one of its own
/// name, a browse row, or Continue, Next up or Latest - what kind of
/// suggestion it is, and what it held. Home's browse rows and the Library
/// tab's rows alike.
class HomeSnapshotRow {
  const HomeSnapshotRow({
    required this.name,
    required this.ids,
    this.type,
    this.kind = _otherRow,
  });

  /// The row as it is on screen, cut to [limit] things that [known] has
  /// something to write for. Null when none are left.
  static HomeSnapshotRow? of(
    RecommendedModel row, {
    required int limit,
    required bool Function(String id) known,
  }) {
    final ids = <String>[];
    for (final poster in row.posters) {
      if (ids.length >= limit) break;
      if (known(poster.id)) ids.add(poster.id);
    }
    if (ids.isEmpty) return null;
    final (kind, name) = switch (row.name) {
      Continue() => ('continue', ''),
      NextUp() => ('nextUp', ''),
      Latest() => ('latest', ''),
      RecentlyPlayed() => ('recentlyPlayed', ''),
      HighlyRated() => ('highlyRated', ''),
      Other(:final customLabel) => (_otherRow, customLabel),
    };
    return HomeSnapshotRow(
      name: name,
      ids: ids,
      type: row.type?.value,
      kind: kind,
    );
  }

  static const _otherRow = 'other';

  final String name;
  final String? type;
  final List<String> ids;

  /// Which row: 'continue', 'nextUp', 'latest', or 'other' for one with a
  /// [name] of its own.
  final String kind;

  Map<String, Object?> toJson() => {
    'name': name,
    'type': type,
    if (kind != _otherRow) 'kind': kind,
    'ids': ids,
  };

  static List<HomeSnapshotRow> decodeAll(Object? value) => [
    if (value is List)
      for (final row in value.whereType<Map<String, dynamic>>())
        if (row['name'] is String)
          HomeSnapshotRow(
            name: row['name'] as String,
            type: row['type'] is String ? row['type'] as String : null,
            kind: row['kind'] is String ? row['kind'] as String : _otherRow,
            ids: HomeSnapshot._ids(row['ids']),
          ),
  ];

  /// The row again, of the things [models] has for its ids. Null when it has
  /// none of them, or the row is of a kind this version does not know.
  RecommendedModel? toModel(
    List<ItemBaseModel> Function(Iterable<String> ids) models,
  ) {
    final NameSwitch? label = switch (kind) {
      'continue' => const Continue(),
      'nextUp' => const NextUp(),
      'latest' => const Latest(),
      'recentlyPlayed' => const RecentlyPlayed(),
      'highlyRated' => const HighlyRated(),
      _otherRow => Other(name),
      _ => null,
    };
    if (label == null) return null;
    final posters = models(ids);
    if (posters.isEmpty) return null;
    return RecommendedModel(
      name: label,
      posters: posters,
      type: RecommendationType.values.firstWhereOrNull(
        (kind) => kind.value != null && kind.value == type,
      ),
    );
  }
}

/// The rows of [HomeModel] a snapshot keeps, under these names.
const _homeRows = [
  'resumeVideo',
  'resumeAudio',
  'resumeBooks',
  'nextUp',
  'continueWatching',
  'banner',
  'labels',
];

/// Reads and decodes a snapshot file, away from the screen's thread.
HomeSnapshot? _readSnapshot((String path, String owner) request) {
  try {
    final file = File(request.$1);
    if (!file.existsSync() || file.lengthSync() > kHomeSnapshotMaxBytes) {
      return null;
    }
    return HomeSnapshot.decode(file.readAsStringSync(), owner: request.$2);
  } catch (_) {
    return null;
  }
}

/// Makes [ids]' stored forms with [encode], a few at a time between frames:
/// a launch's worth is a few hundred, and written in one go that was a
/// dropped frame on a television. False when [stillWanted] says to stop.
Future<bool> encodeSnapshotItemsBetweenFrames(
  Iterable<String> ids,
  void Function(String id) encode, {
  required bool Function() stillWanted,
}) async {
  final pending = ids.toList();
  for (var start = 0; start < pending.length; start += 25) {
    final chunk = pending.sublist(start, math.min(start + 25, pending.length));
    await SchedulerBinding.instance.scheduleTask(() {
      chunk.forEach(encode);
    }, Priority.animation);
    if (!stillWanted()) return false;
  }
  return true;
}

/// Writes a snapshot [file] whole: beside it and then over it, so a second
/// copy of the app reading it meanwhile never sees half a file. Never fails:
/// a snapshot not written is a page that waits for the server, as it always
/// did.
Future<bool> writeSnapshotFile(File file, String content) async {
  try {
    await file.parent.create(recursive: true);
    final partial = File('${file.path}.$pid.part');
    await partial.writeAsString(content, flush: true);
    await partial.rename(file.path);
    return true;
  } catch (_) {
    return false;
  }
}

/// [name] as a part of a file name: nothing but letters, digits and `_.-`.
String snapshotFileName(String name) =>
    name.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');

/// Home's rows as they were the last time the server answered, kept on disk
/// per account so a launch can show them at once and refresh behind them.
///
/// The rows' things are kept as the server described them - the same answer
/// the models are made from, less what the cards do not draw - so what comes
/// back is made exactly as the fresh rows are, pictures and all: their keys
/// are the ones in the image cache, and the posters come off the disk. No
/// addresses and no tokens: those come from the account signed in when it is
/// read.
///
/// The providers that fetch the rows hand over what the server said
/// ([remember]) and ask for a write once they have a fresh answer
/// ([scheduleWrite]); one write follows a moment after the last of them.
class HomeSnapshotStore {
  HomeSnapshotStore(this.ref);

  final Ref ref;

  /// What the server said since the last write, by id.
  final Map<String, BaseItemDto> _fresh = {};

  /// What was written last time or read at launch, by id, as written.
  final Map<String, String> _encoded = {};

  Timer? _debounce;

  /// Moved on by [reset]: what is under way for another account stops.
  int _epoch = 0;

  /// The content of the last write, so the same rows are not written again.
  int? _lastContent;

  bool _disposed = false;

  /// Where the snapshots go, once that is known; see [resolveFolder].
  Directory? _folder;
  bool _folderKnown = false;

  /// Finds out where the snapshots go. Where they go nowhere - the web, the
  /// tests - nothing is kept or written at all.
  Future<Directory?> resolveFolder() async {
    if (_folderKnown) return _folder;
    final folder = await ref.read(homeSnapshotDirectoryProvider);
    _folder = folder;
    _folderKnown = true;
    if (folder == null) _fresh.clear();
    return folder;
  }

  bool get _nowhere => kIsWeb || _disposed || (_folderKnown && _folder == null);

  String? get _owner => homeSnapshotOwner(ref.read(userProvider));

  Future<File?> _fileFor(String owner) async {
    final folder = await resolveFolder();
    if (folder == null) return null;
    return File(p.join(folder.path, 'home-${snapshotFileName(owner)}.json'));
  }

  /// What the label rows show, row by row.
  Map<String, List<ItemBaseModel>> _labelled() => {
    for (final id in ref.read(homeLabelsProvider).ids)
      id: ?ref.read(labelContentsProvider((id: id, row: true)))?.items,
  };

  /// The labels among [rows] that fill themselves by filters. Those come from
  /// the libraries on the device: what is written of each title does as well.
  Set<String> _filtered(
    Map<String, List<ItemBaseModel>> rows,
    Map<String, BaseItemDto> fresh,
  ) {
    final book = ref.read(labelsProvider);
    final filtered = {
      for (final id in rows.keys)
        if (book.label(id)?.rule != null) id,
    };
    for (final id in filtered) {
      for (final item in rows[id]!) {
        if (fresh.containsKey(item.id) || _encoded.containsKey(item.id)) {
          continue;
        }
        if (ref.read(libraryCacheProvider).entryFor(item.id) case (
          final list,
          _,
        )) {
          fresh[item.id] = list.dtosOf([item.id]).first;
        }
      }
    }
    return filtered;
  }

  /// What the server said about things that may be on Home.
  void remember(Iterable<BaseItemDto>? items) {
    if (items == null || _nowhere) return;
    for (final item in items) {
      final id = item.id;
      if (id != null && id.isNotEmpty) _fresh[id] = item;
    }
  }

  /// A part of Home has had a fresh answer: write the snapshot once the rest
  /// have had theirs.
  void scheduleWrite() {
    if (_nowhere) return;
    _debounce?.cancel();
    final epoch = _epoch;
    _debounce = Timer(_writeDelay, () => _write(epoch));
  }

  /// The signed-in account's snapshot, or null when there is none it can use.
  ///
  /// Never fails: a file that is damaged, from another version or another
  /// account is no snapshot.
  Future<HomeSnapshot?> restore() async {
    final owner = _owner;
    if (kIsWeb || owner == null) return null;
    final epoch = _epoch;
    try {
      final file = await _fileFor(owner);
      if (file == null) return null;
      final snapshot = await compute(_readSnapshot, (file.path, owner));
      if (snapshot == null || epoch != _epoch || _owner != owner) return null;
      // Still on Home at the next write, these are written as they are.
      for (final entry in snapshot.rawItems.entries) {
        _encoded.putIfAbsent(entry.key, () => entry.value);
      }
      return snapshot;
    } catch (_) {
      return null;
    }
  }

  /// Another account is signing in, or none: drops what this one had and
  /// stops a write under way.
  void reset() {
    _debounce?.cancel();
    _debounce = null;
    _fresh.clear();
    _encoded.clear();
    _lastContent = null;
    _epoch++;
  }

  /// Deletes [user]'s snapshot: signing out leaves nothing of the account's
  /// Home behind.
  Future<void> forget(AccountModel? user) async {
    final owner = homeSnapshotOwner(user);
    if (owner == null || kIsWeb) return;
    if (owner == _owner) reset();
    try {
      final file = await _fileFor(owner);
      if (file != null && await file.exists()) await file.delete();
    } catch (_) {}
  }

  void dispose() {
    _disposed = true;
    _debounce?.cancel();
  }

  Future<void> _write(int epoch) async {
    final fresh = Map.of(_fresh);
    _fresh.clear();
    final owner = _owner;
    // Offline the rows are the downloads, which are not the server's Home.
    if (owner == null ||
        _disposed ||
        epoch != _epoch ||
        ref.read(offlineStateProvider)) {
      return;
    }
    final home = ref.read(dashboardProvider);
    final views = ref.read(viewsProvider);
    // Nothing the server has said since the snapshot was read.
    if (home.fromSnapshot && views.fromSnapshot) return;
    final file = await _fileFor(owner);
    if (file == null || _disposed || epoch != _epoch) return;

    final layout = _Layout(
      (id) => fresh.containsKey(id) || _encoded.containsKey(id),
    );
    final labelled = _labelled();
    final described = layout.describe(
      home,
      views,
      labelled,
      _filtered(labelled, fresh),
    );

    final encoded = await encodeSnapshotItemsBetweenFrames(
      layout.used.where(fresh.containsKey),
      (id) => _encoded[id] = encodeItem(fresh[id]!),
      stillWanted: () => !_disposed && epoch == _epoch,
    );
    if (!encoded) return;
    _encoded.removeWhere((id, _) => !layout.used.contains(id));

    final body = StringBuffer()
      ..write(
        '{"schema":$kHomeSnapshotSchema,"owner":${jsonEncode(owner)},"layout":${jsonEncode(described)},',
      )
      ..write('"items":{');
    var first = true;
    for (final id in layout.used) {
      final text = _encoded[id];
      if (text == null) continue;
      if (!first) body.write(',');
      first = false;
      body
        ..write(jsonEncode(id))
        ..write(':')
        ..write(text);
    }
    body.write('}');
    final content = body.toString();
    final hash = Object.hash(content.length, content.hashCode);
    if (hash == _lastContent) return;

    if (_disposed || epoch != _epoch || _owner != owner) return;
    if (await writeSnapshotFile(
      file,
      '$content,"savedAt":"${DateTime.now().toUtc().toIso8601String()}"}',
    )) {
      _lastContent = hash;
    }
  }

  /// A thing as the snapshot keeps it: the server's answer, less what Home
  /// does not draw.
  static String encodeItem(BaseItemDto item) => jsonEncode({
    for (final entry in item.toJson().entries)
      if (!_leftOut.contains(entry.key)) entry.key: entry.value,
  });
}

/// Which things go in a snapshot: row by row from the top of the page, each
/// row cut to [kHomeSnapshotRowItems], until [kHomeSnapshotMaxItems] are in.
class _Layout {
  _Layout(this._known);

  /// Whether there is something to write for an id.
  final bool Function(String id) _known;

  final Set<String> used = {};

  List<String> _take(
    Iterable<ItemBaseModel> items, [
    int limit = kHomeSnapshotRowItems,
  ]) {
    final ids = <String>[];
    for (final item in items) {
      if (ids.length >= limit) break;
      if (!_known(item.id)) continue;
      if (!used.contains(item.id)) {
        if (used.length >= kHomeSnapshotMaxItems) break;
        used.add(item.id);
      }
      ids.add(item.id);
    }
    return ids;
  }

  List<Map<String, Object?>> _rows(List<RecommendedModel> rows) => [
    for (final row in rows)
      if (row.name is Other)
        if (_take(row.posters, kHomeSnapshotBrowseRowItems) case final ids
            when ids.isNotEmpty)
          HomeSnapshotRow(
            name: (row.name as Other).customLabel,
            type: row.type?.value,
            ids: ids,
          ).toJson(),
  ];

  Map<String, Object?> describe(
    HomeModel home,
    ViewsModel views,
    Map<String, List<ItemBaseModel>> labelled,
    Set<String> filtered,
  ) {
    // The libraries themselves first: without them there are no Latest rows
    // to put anything in. They do not count towards the things.
    final libraries = [
      for (final view in views.views)
        if (_known(view.id)) view.id,
    ];
    final allLibraries = libraries.length == views.views.length;
    if (allLibraries) used.addAll(libraries);

    final described = <String, Object?>{
      'home': {
        // The banner's own things first, then down the page.
        'banner': _take(home.bannerItems),
        'bannerSource': home.bannerItems.isEmpty
            ? null
            : home.bannerSource?.name,
        'continueWatching': _take(home.continueWatching),
        'resumeVideo': _take(home.resumeVideo),
        'resumeAudio': _take(home.resumeAudio),
        'resumeBooks': _take(home.resumeBooks),
        'nextUp': _take(home.nextUp),
      },
      'views': allLibraries
          ? {
              'all': libraries,
              'dashboard': [for (final view in views.dashboardViews) view.id],
              'latest': {
                for (final view in views.dashboardViews)
                  view.id: _take(view.recentlyAdded),
              },
            }
          : const <String, Object?>{},
    };
    // Last, as they are last on the page.
    final homePart = described['home'] as Map<String, Object?>;
    homePart['suggestions'] = _rows(home.suggestions);
    homePart['genres'] = _rows(home.genres);
    // The label rows as one: which title is in which is the label's to say.
    // Only of those with filters it is kept, as working that out takes a
    // while.
    final titles = labelled.values.expand((row) => row).toList();
    homePart['labels'] = _take(titles, titles.length);
    homePart['labelRows'] = {
      for (final id in filtered) id: _take(labelled[id]!, labelled[id]!.length),
    };
    return described;
  }
}
