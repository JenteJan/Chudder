import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/playback_loading_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/subtitle_track_selection.dart';

final _log = Logger('LanguageIndex');

/// The languages of one film, episode or show: the one it was made in (its
/// first audio track, as the language preferences read it), and every audio
/// and subtitle language it has.
class LanguageEntry {
  const LanguageEntry({this.original = '', this.audio = const {}, this.subtitles = const {}});

  final String original;
  final Set<String> audio;
  final Set<String> subtitles;

  List<Object> toJson() => [original, audio.toList(), subtitles.toList()];

  static LanguageEntry fromJson(Object? json) {
    if (json is! List || json.length < 3) return const LanguageEntry();
    Set<String> codes(Object? list) => list is List ? list.map((code) => '$code').toSet() : const {};
    return LanguageEntry(original: '${json[0]}', audio: codes(json[1]), subtitles: codes(json[2]));
  }

  static LanguageEntry fromStreams(List<MediaStream> streams) {
    String code(String? language) {
      final normalized = normalizeLanguage(language ?? '');
      return normalized == 'und' || normalized == 'mul' ? '' : normalized;
    }

    final audio = streams.where((stream) => stream.type == MediaStreamType.audio).toList();
    final subtitles = streams.where((stream) => stream.type == MediaStreamType.subtitle);
    final first = audio.firstWhereOrNull((stream) => stream.isExternal != true) ?? audio.firstOrNull;
    return LanguageEntry(
      original: code(first?.language),
      audio: audio.map((stream) => code(stream.language)).where((code) => code.isNotEmpty).toSet(),
      subtitles: subtitles.map((stream) => code(stream.language)).where((code) => code.isNotEmpty).toSet(),
    );
  }
}

/// Which languages to keep: each a set of codes, any of which will do; an
/// empty set asks nothing. All three must hold.
class LanguageQuery {
  const LanguageQuery({this.original = const {}, this.audio = const {}, this.subtitles = const {}});

  final Set<String> original;
  final Set<String> audio;
  final Set<String> subtitles;

  bool get isEmpty => original.isEmpty && audio.isEmpty && subtitles.isEmpty;

  bool matches(LanguageEntry? entry) {
    if (isEmpty) return true;
    if (entry == null) return false;
    if (original.isNotEmpty && !original.contains(entry.original)) return false;
    if (audio.isNotEmpty && !audio.any(entry.audio.contains)) return false;
    if (subtitles.isNotEmpty && !subtitles.any(entry.subtitles.contains)) return false;
    return true;
  }
}

/// A title the filters need languages for: a show's are sampled from an
/// episode, anything else is read itself.
typedef LanguageWanted = ({String id, bool series});

/// The languages of what the library's language filters have needed so far:
/// the server has no way to ask for them, so they are read once and kept.
///
/// Only what a library on screen asks for is read, never the whole server:
/// films by id, a hundred to a request, and a show from one of its episodes
/// (the first), read as it was made. Episodes the server says changed later
/// add their languages to their show, so a show grows more complete as its
/// episodes come and go.
class LanguageIndex {
  LanguageIndex({this.items = const {}, this.episodes = const {}, this.series = const {}, this.builtAt})
    : _workedOut = _WorkedOut();

  LanguageIndex._sameTitles(LanguageIndex other, this.builtAt)
    : items = other.items,
      episodes = other.episodes,
      series = other.series,
      _workedOut = other._workedOut;

  /// Films, videos and episodes, by id. A title without languages has an
  /// empty entry, so it is not asked for again.
  final Map<String, LanguageEntry> items;

  /// Each episode's show, to put a show together from its episodes.
  final Map<String, String> episodes;

  /// The shows looked at, including any without an episode to read.
  final Set<String> series;

  /// From when changes are asked for; null until anything was read.
  final DateTime? builtAt;

  /// What was put together from the titles, kept until they change.
  final _WorkedOut _workedOut;

  static final empty = LanguageIndex();

  bool knows(LanguageWanted wanted) => wanted.series ? series.contains(wanted.id) : items.containsKey(wanted.id);

  /// What is known of [id]; null when it was never read.
  LanguageEntry? entryFor(String id) =>
      items[id] ?? _series[id] ?? (series.contains(id) ? const LanguageEntry() : null);

  /// The same titles, with nothing changed on the server up to [builtAt].
  LanguageIndex checkedAt(DateTime builtAt) => LanguageIndex._sameTitles(this, builtAt);

  Map<String, LanguageEntry> get _series => _workedOut.series ??= _seriesOfEpisodes();

  Map<String, LanguageEntry> _seriesOfEpisodes() {
    final byShow = <String, List<LanguageEntry>>{};
    episodes.forEach((episodeId, seriesId) {
      final entry = items[episodeId];
      if (entry != null) (byShow[seriesId] ??= []).add(entry);
    });
    return byShow.map((seriesId, list) {
      final originals = <String, int>{};
      for (final entry in list) {
        if (entry.original.isNotEmpty) originals[entry.original] = (originals[entry.original] ?? 0) + 1;
      }
      final original = originals.entries.sorted((a, b) => b.value.compareTo(a.value)).firstOrNull?.key ?? '';
      return MapEntry(
        seriesId,
        LanguageEntry(
          original: original,
          audio: {for (final entry in list) ...entry.audio},
          subtitles: {for (final entry in list) ...entry.subtitles},
        ),
      );
    });
  }

  /// How many of [ids] - films and shows, the titles a library lists - have
  /// each language, for the filters' lists.
  ///
  /// Kept for the list last asked about: the filter chips ask in every build,
  /// and it is every title of the library.
  LanguageCounts countsFor(Iterable<String> ids) {
    final last = _workedOut.counted;
    if (last != null && identical(last.ids, ids)) return last.counts;
    final counts = _count(ids);
    _workedOut.counted = (ids: ids, counts: counts);
    return counts;
  }

  LanguageCounts _count(Iterable<String> ids) {
    final original = <String, int>{}, audio = <String, int>{}, subtitles = <String, int>{};
    for (final id in ids) {
      final entry = entryFor(id);
      if (entry == null) continue;
      if (entry.original.isNotEmpty) original[entry.original] = (original[entry.original] ?? 0) + 1;
      for (final code in entry.audio) {
        audio[code] = (audio[code] ?? 0) + 1;
      }
      for (final code in entry.subtitles) {
        subtitles[code] = (subtitles[code] ?? 0) + 1;
      }
    }
    return (original: original, audio: audio, subtitles: subtitles);
  }

  LanguageIndex copyWith({
    Map<String, LanguageEntry>? items,
    Map<String, String>? episodes,
    Set<String>? series,
    DateTime? builtAt,
  }) =>
      LanguageIndex(
        items: items ?? this.items,
        episodes: episodes ?? this.episodes,
        series: series ?? this.series,
        builtAt: builtAt ?? this.builtAt,
      );

  String encode() => jsonEncode({
        'v': 2,
        'builtAt': builtAt?.toIso8601String(),
        'items': {for (final entry in items.entries) entry.key: entry.value.toJson()},
        'episodes': episodes,
        'series': series.toList(),
      });

  static LanguageIndex decode(String source) {
    try {
      final map = jsonDecode(source) as Map;
      if (map['v'] != 2) return empty;
      return LanguageIndex(
        builtAt: DateTime.tryParse('${map['builtAt']}'),
        items: {
          for (final entry in (map['items'] as Map).entries) '${entry.key}': LanguageEntry.fromJson(entry.value),
        },
        episodes: {for (final entry in (map['episodes'] as Map).entries) '${entry.key}': '${entry.value}'},
        series: {for (final id in map['series'] as List) '$id'},
      );
    } catch (_) {
      return empty;
    }
  }
}

/// How many titles have each language, by where they have it.
typedef LanguageCounts = ({Map<String, int> original, Map<String, int> audio, Map<String, int> subtitles});

class _WorkedOut {
  Map<String, LanguageEntry>? series;
  ({Iterable<String> ids, LanguageCounts counts})? counted;
}

/// How many titles are worth the trip to an isolate to read or write.
const _worthAnIsolate = 500;

/// About what that many titles take in the file.
const _worthAnIsolateBytes = 40 * 1024;

String _encodeIndex(LanguageIndex index) => index.encode();

final languageIndexProvider = StateNotifierProvider<LanguageIndexNotifier, LanguageIndex>((ref) {
  return LanguageIndexNotifier(ref);
});

/// Runs [work] over [items], at most [width] at a time.
Future<void> _pooled<T>(List<T> items, int width, Future<void> Function(T item) work) async {
  var next = 0;
  Future<void> lane() async {
    while (next < items.length) {
      await work(items[next++]);
    }
  }

  await Future.wait([for (var i = 0; i < width && i < items.length; i++) lane()]);
}

class LanguageIndexNotifier extends StateNotifier<LanguageIndex> {
  LanguageIndexNotifier(this.ref) : super(LanguageIndex.empty);

  final Ref ref;

  /// Films per request, asked for by id: a film's streams run to a few
  /// kilobytes, more with many subtitles.
  static const batchSize = 100;

  /// Requests in flight at once. Enough to hide the round trips, few enough
  /// that a small server (a Raspberry Pi, a NAS) keeps serving playback.
  static const width = 4;

  /// Changes are not asked for more often than this.
  static const minInterval = Duration(minutes: 5);

  /// How often a long read is written while it goes on: a large library takes
  /// minutes on a slow connection, and the app closed meanwhile had to start
  /// it over.
  static const _keepEvery = Duration(seconds: 15);

  /// How often the shows read since are put in the index. Each time every
  /// title of the library on screen is counted again.
  static const _showsEvery = Duration(seconds: 1);

  /// Changed films and episodes per request.
  static const changesPageSize = 200;

  Future<void>? _loading;
  Future<void>? _changes;
  Future<void> _reads = Future.value();
  String? _loadedFor;
  DateTime? _askedChanges;

  Future<File?> _file(String userId) async {
    if (kIsWeb) return null;
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}language_index_$userId.json');
  }

  /// When the server was last asked for changes and had none, beside the
  /// index: writing that one date is no reason to write every title again.
  Future<File?> _checkedFile(String userId) async {
    final file = await _file(userId);
    return file == null ? null : File('${file.path}.checked');
  }

  Future<LanguageIndex?> _read(String userId) async {
    final file = await _file(userId);
    if (file == null || !await file.exists()) return null;
    final source = await file.readAsString();
    final index = source.length < _worthAnIsolateBytes
        ? LanguageIndex.decode(source)
        : await compute(LanguageIndex.decode, source, debugLabel: 'read language index');
    final builtAt = index.builtAt;
    final checkedFile = await _checkedFile(userId);
    if (builtAt == null || checkedFile == null || !await checkedFile.exists()) return index;
    final checked = DateTime.tryParse(await checkedFile.readAsString());
    return checked != null && checked.isAfter(builtAt) ? index.checkedAt(checked) : index;
  }

  /// What this device kept from before, read once per account.
  Future<String?> _load() async {
    final userId = ref.read(userProvider)?.id;
    if (userId == null) return null;
    if (_loadedFor != userId) {
      await (_loading ??= () async {
        final stored = await _read(userId);
        if (mounted) state = stored ?? LanguageIndex.empty;
        _loadedFor = userId;
        if (stored != null) _noteKept(stored);
      }()
          .whenComplete(() => _loading = null));
    }
    return userId;
  }

  /// The titles as the device has them. Only while those are the ones held
  /// now may the date of the last check move on by itself: past titles that
  /// were not written, the next session would never hear of their change.
  ({Map<String, LanguageEntry> items, Set<String> series})? _kept;

  bool get _titlesKept => identical(_kept?.items, state.items) && identical(_kept?.series, state.series);

  void _noteKept(LanguageIndex index) => _kept = (items: index.items, series: index.series);

  /// Writes the titles, off the UI thread when there are many.
  Future<void> _keep(String userId) async {
    try {
      final index = state;
      // A copy without what was worked out from the titles, which would be
      // copied to the isolate for nothing.
      final source = index.items.length < _worthAnIsolate
          ? index.encode()
          : await compute(_encodeIndex, index.copyWith(), debugLabel: 'write language index');
      await (await _file(userId))?.writeAsString(source);
      _noteKept(index);
    } catch (error) {
      _log.info('language index: not kept: $error');
    }
  }

  /// Writes only when the server was last asked: nothing had changed.
  Future<void> _keepChecked(String userId, DateTime checkedAt) async {
    if (!_titlesKept) return _keep(userId);
    try {
      await (await _checkedFile(userId))?.writeAsString(checkedAt.toIso8601String());
    } catch (error) {
      _log.info('language index: check not kept: $error');
    }
  }

  /// Reads the languages of whatever of [wanted] is not known yet, then
  /// what changed on the server since the last look. Reads queue behind one
  /// another, so asking twice for the same library reads it once.
  Future<void> ensure(Iterable<LanguageWanted> wanted) {
    final list = wanted.toList();
    return _reads = _reads.then((_) => _ensure(list)).catchError((Object error) {
      _log.info('language index: read stopped: $error');
    });
  }

  Future<void> _ensure(List<LanguageWanted> wanted) async {
    final userId = await _load();
    if (userId == null || !mounted) return;
    final startedAt = DateTime.now().toUtc();
    final missing = wanted.where((item) => !state.knows(item)).toList();
    if (missing.isNotEmpty) {
      final watch = Stopwatch()..start();
      final films = missing.where((item) => !item.series).map((item) => item.id).toList();
      final shows = missing.where((item) => item.series).map((item) => item.id).toList();
      final batches = [for (var i = 0; i < films.length; i += batchSize) films.skip(i).take(batchSize).toList()];
      // Every batch and show is a lane's next job: films and shows share the
      // four lanes, and the filters fill as they land.
      final jobs = <Future<void> Function()>[
        for (final batch in batches) () => _readFilms(batch),
        for (final show in shows) () => _readShow(show),
      ];
      // Changes from before the read began are in what it reads.
      if (state.builtAt == null) state = state.checkedAt(startedAt);
      bool wanted() => mounted && ref.read(userProvider)?.id == userId;
      Object? failure;
      Future<void>? keeping;
      final sinceKept = Stopwatch()..start();
      await _pooled(jobs, width, (job) async {
        if (failure != null || !wanted()) return;
        await afterPlaybackStart(ref, wanted: wanted);
        if (failure != null || !wanted()) return;
        try {
          await job();
        } catch (error) {
          failure = error;
          return;
        }
        if (keeping != null || sinceKept.elapsed < _keepEvery || !wanted()) return;
        _takeShows();
        keeping = _keep(userId).whenComplete(() {
          keeping = null;
          sinceKept.reset();
        });
      });
      await keeping;
      if (!wanted()) {
        _showsRead.clear();
        return;
      }
      _takeShows();
      _log.info('language index: read ${films.length} titles and ${shows.length} shows '
          'in ${watch.elapsedMilliseconds}ms${failure == null ? '' : ', stopped: $failure'}');
      await _keep(userId);
      if (failure != null) return;
    }
    await refresh();
  }

  Future<void> _readFilms(List<String> ids) async {
    final response = await ref.read(jellyApiProvider).api.usersUserIdItemsGet(
          userId: ref.read(userProvider)?.id,
          ids: ids,
          fields: const [ItemFields.mediastreams],
          enableImages: false,
          enableUserData: false,
          enableTotalRecordCount: false,
        );
    if (!response.isSuccessful || !mounted) return;
    final items = Map<String, LanguageEntry>.of(state.items);
    // Asked for and not returned (a folder, gone since): known to have none.
    for (final id in ids) {
      items[id] = const LanguageEntry();
    }
    for (final item in response.body?.items ?? const <BaseItemDto>[]) {
      final id = item.id;
      if (id != null) items[id] = LanguageEntry.fromStreams(item.mediaStreams ?? const []);
    }
    state = state.copyWith(items: items);
  }

  /// A show from its first episode with a file.
  Future<void> _readShow(String seriesId) async {
    final response = await ref.read(jellyApiProvider).api.usersUserIdItemsGet(
          userId: ref.read(userProvider)?.id,
          parentId: seriesId,
          recursive: true,
          includeItemTypes: const [BaseItemKind.episode],
          isMissing: false,
          sortBy: const [ItemSortBy.parentindexnumber, ItemSortBy.indexnumber],
          limit: 1,
          fields: const [ItemFields.mediastreams],
          enableImages: false,
          enableUserData: false,
          enableTotalRecordCount: false,
        );
    if (!response.isSuccessful || !mounted) return;
    _showsRead[seriesId] = response.body?.items?.firstOrNull;
    final taken = _showsTaken;
    if (taken == null || taken.elapsed >= _showsEvery) _takeShows();
  }

  /// The shows read and not in the index yet, with the episode each was read
  /// from.
  final Map<String, BaseItemDto?> _showsRead = {};
  Stopwatch? _showsTaken;

  void _takeShows() {
    if (_showsRead.isEmpty) return;
    final items = Map<String, LanguageEntry>.of(state.items);
    final episodes = Map<String, String>.of(state.episodes);
    _showsRead.forEach((seriesId, episode) {
      final id = episode?.id;
      if (id == null) return;
      items[id] = LanguageEntry.fromStreams(episode?.mediaStreams ?? const []);
      episodes[id] = seriesId;
    });
    state = state.copyWith(items: items, episodes: episodes, series: {...state.series, ..._showsRead.keys});
    _showsRead.clear();
    _showsTaken = Stopwatch()..start();
  }

  /// Takes in what changed on the server since the last look - only for
  /// titles already read and shows already looked at; anything else is read
  /// when a library asks for it. Not more often than [minInterval].
  Future<void> refresh({bool force = false}) => _changes ??= _refresh(force: force).whenComplete(() => _changes = null);

  Future<void> _refresh({required bool force}) async {
    final userId = await _load();
    final since = state.builtAt;
    if (userId == null || since == null || !mounted) return;
    final asked = _askedChanges;
    if (!force && asked != null && DateTime.now().difference(asked) < minInterval) return;
    _askedChanges = DateTime.now();
    final startedAt = DateTime.now().toUtc();
    var changed = 0;
    try {
      for (var start = 0;; start += changesPageSize) {
        final response = await ref.read(jellyApiProvider).api.usersUserIdItemsGet(
              userId: userId,
              recursive: true,
              includeItemTypes: const [
                BaseItemKind.movie,
                BaseItemKind.episode,
                BaseItemKind.video,
                BaseItemKind.musicvideo,
              ],
              fields: const [ItemFields.mediastreams],
              minDateLastSaved: since,
              enableImages: false,
              enableUserData: false,
              enableTotalRecordCount: false,
              startIndex: start,
              limit: changesPageSize,
            );
        if (!response.isSuccessful || !mounted) return;
        final page = response.body?.items ?? const <BaseItemDto>[];
        final before = changed;
        final items = Map<String, LanguageEntry>.of(state.items);
        final episodes = Map<String, String>.of(state.episodes);
        for (final item in page) {
          final id = item.id;
          final seriesId = item.seriesId;
          if (id == null) continue;
          final ofKnownShow = item.type == BaseItemKind.episode && seriesId != null && state.series.contains(seriesId);
          if (!ofKnownShow && !items.containsKey(id)) continue;
          items[id] = LanguageEntry.fromStreams(item.mediaStreams ?? const []);
          if (ofKnownShow) episodes[id] = seriesId;
          changed++;
        }
        if (changed > before) state = state.copyWith(items: items, episodes: episodes);
        if (page.length < changesPageSize) break;
      }
    } catch (error) {
      _log.info('language index: changes not read: $error');
      return;
    }
    if (!mounted) return;
    state = state.checkedAt(startedAt);
    if (changed == 0) return _keepChecked(userId, startedAt);
    _log.info('language index: $changed changed since $since');
    await _keep(userId);
  }
}
