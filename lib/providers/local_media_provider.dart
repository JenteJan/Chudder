import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/local_media/local_media_entry.dart';
import 'package:chudder/models/local_media/local_media_matcher.dart';
import 'package:chudder/models/local_media/local_media_name_parser.dart';
import 'package:chudder/models/local_media/local_media_scanner.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/local_file_access.dart';

final _log = Logger('LocalMedia');

/// Where the local library is kept: this device's shared preferences, under a
/// key settings transfer and settings sync do not carry (see
/// `SettingsSection`) - the paths mean nothing on another device.
const localMediaLibraryKey = 'localMediaLibrary';

/// Where files were left since the library was last written, by entry id: the
/// few played, not the hundreds listed. Read over the library at the start,
/// and gone once the library is written again.
const localMediaResumeKey = 'localMediaResume';

class LocalMediaState {
  const LocalMediaState({
    this.entries = const [],
    this.folders = const [],
    this.folderBookmarks = const {},
    this.folderProblems = const {},
    this.noAccess = const {},
    this.matching = const {},
    this.scanning = false,
  });

  /// In the order they were added; the screen sorts them.
  final List<LocalMediaEntry> entries;

  /// Folders added as a whole, scanned again on a refresh.
  final List<String> folders;

  /// The bookmark of each added folder, by folder, where the platform keeps
  /// them (see LocalFileAccess): a later launch reads the folder through it.
  final Map<String, String> folderBookmarks;

  /// Added folders that could not be read when last looked at, and why. Their
  /// files stay listed as they were: a folder that cannot be read is never
  /// taken for an empty one.
  final Map<String, LocalReadFailure> folderProblems;

  /// Files added on their own that the app may not read: picked in an earlier
  /// launch on a sandboxed Mac with no bookmark kept. Picking them again lets
  /// the app back in.
  final Set<String> noAccess;

  /// Entries being matched right now, by id.
  final Set<String> matching;
  final bool scanning;

  LocalMediaEntry? byId(String id) => entries.firstWhereOrNull((entry) => entry.id == id);

  /// Whether [entry] can only be played once its file, or the folder it came
  /// with, is picked again.
  bool needsAccess(LocalMediaEntry entry) =>
      noAccess.contains(entry.id) ||
      (entry.folder != null && folderProblems[entry.folder] == LocalReadFailure.noAccess);

  LocalMediaState copyWith({
    List<LocalMediaEntry>? entries,
    List<String>? folders,
    Map<String, String>? folderBookmarks,
    Map<String, LocalReadFailure>? folderProblems,
    Set<String>? noAccess,
    Set<String>? matching,
    bool? scanning,
  }) =>
      LocalMediaState(
        entries: entries ?? this.entries,
        folders: folders ?? this.folders,
        folderBookmarks: folderBookmarks ?? this.folderBookmarks,
        folderProblems: folderProblems ?? this.folderProblems,
        noAccess: noAccess ?? this.noAccess,
        matching: matching ?? this.matching,
        scanning: scanning ?? this.scanning,
      );
}

/// The matcher's questions, put to the signed-in server.
final localMatchApiProvider = Provider<LocalMatchApi>((ref) => JellyfinLocalMatchApi(ref));

final localMediaProvider = NotifierProvider<LocalMediaNotifier, LocalMediaState>(LocalMediaNotifier.new);

/// The files and folders added from this device, and what each was matched to.
class LocalMediaNotifier extends Notifier<LocalMediaState> {
  /// Files matched at once; each match is two or three small requests.
  static const _matchConcurrency = 3;

  /// How often matching writes its progress: the library is stored whole,
  /// and written after every match a big one made the app crawl.
  static const _matchSaveInterval = Duration(seconds: 5);

  Timer? _pendingSave;

  @override
  LocalMediaState build() {
    final prefs = ref.read(sharedPreferencesProvider);
    ref.onDispose(() {
      // The library as it was last set: state and ref are gone by now.
      final pending = _pendingSave?.isActive ?? false;
      _pendingSave?.cancel();
      _pendingSave = null;
      if (pending && _lastSet != null) _write(prefs, _lastSet!);
    });
    final stored = _lastSet = _read();
    // Only where bookmarks are kept: a library from before them may hold
    // files and folders this launch cannot read. Nothing is looked at
    // anywhere else, so a slow or sleeping disk costs no start time.
    if (_access.supported && stored.entries.isNotEmpty) Future.microtask(checkAccess);
    return stored;
  }

  /// What [localMediaResumeKey] holds.
  Map<String, LocalResume> _resumes = {};

  LocalMediaState? _lastSet;

  @override
  set state(LocalMediaState value) {
    _lastSet = value;
    super.state = value;
  }

  String? get _userId => ref.read(userProvider)?.id;

  LocalMediaState _read() {
    try {
      final stored = ref.read(sharedPreferencesProvider).getString(localMediaLibraryKey);
      if (stored == null) return const LocalMediaState();
      final json = jsonDecode(stored);
      if (json is! Map) return const LocalMediaState();
      final entries = json['entries'];
      final folders = json['folders'];
      final folderBookmarks = json['folderBookmarks'];
      _resumes = _readResumes();
      return LocalMediaState(
        entries: entries is List
            ? entries.map(LocalMediaEntry.fromJson).nonNulls.map(_withLaterResume).toList()
            : const [],
        folders: folders is List ? folders.whereType<String>().toList() : const [],
        folderBookmarks: folderBookmarks is Map
            ? {
                for (final entry in folderBookmarks.entries)
                  if (entry.value is String) entry.key.toString(): entry.value as String,
              }
            : const {},
      );
    } catch (error) {
      _log.warning('The local library could not be read: $error');
      return const LocalMediaState();
    }
  }

  Map<String, LocalResume> _readResumes() {
    try {
      final stored = ref.read(sharedPreferencesProvider).getString(localMediaResumeKey);
      final json = stored == null ? null : jsonDecode(stored);
      if (json is! Map) return {};
      return {for (final entry in json.entries) entry.key.toString(): LocalResume.fromJson(entry.value)};
    } catch (error) {
      _log.warning('Where local files were left could not be read: $error');
      return {};
    }
  }

  /// [entry] where it was left since the library was written. An older
  /// version of the app keeps its places in the library only: one played
  /// later there stands.
  LocalMediaEntry _withLaterResume(LocalMediaEntry entry) {
    final resume = _resumes[entry.id];
    if (resume == null) return entry;
    final inLibrary = entry.resume.lastPlayed;
    final since = resume.lastPlayed;
    if (inLibrary != null && since != null && inLibrary.isAfter(since)) return entry;
    return entry.copyWith(resume: resume);
  }

  /// Writes the library now; a save matching held back is written with it.
  void _save() {
    _pendingSave?.cancel();
    _pendingSave = null;
    _resumes = {};
    _write(ref.read(sharedPreferencesProvider), state);
  }

  static void _write(SharedPreferences prefs, LocalMediaState library) {
    try {
      prefs.setString(
        localMediaLibraryKey,
        jsonEncode({
          'folders': library.folders,
          if (library.folderBookmarks.isNotEmpty) 'folderBookmarks': library.folderBookmarks,
          'entries': library.entries.map((entry) => entry.toJson()).toList(),
        }),
      );
      // The entries carry where they were left themselves.
      if (prefs.containsKey(localMediaResumeKey)) prefs.remove(localMediaResumeKey);
    } catch (error) {
      _log.warning('The local library could not be saved: $error');
    }
  }

  /// Writes the library within [_matchSaveInterval], once for every change
  /// made until then.
  void _saveSoon() => _pendingSave ??= Timer(_matchSaveInterval, _save);

  void _setEntries(List<LocalMediaEntry> entries, {List<String>? folders, bool soon = false}) {
    state = state.copyWith(entries: entries, folders: folders);
    soon ? _saveSoon() : _save();
  }

  LocalFileAccess get _access => ref.read(localFileAccessProvider);

  /// Adds single files, just picked: each with a bookmark where the platform
  /// keeps them, made while the picker's grant holds. A file already listed
  /// takes the new bookmark (picked again to be readable again). Returns how
  /// many were new.
  Future<int> addFiles(Iterable<String> paths) async {
    final known = {for (final entry in state.entries) entry.id};
    final added = <LocalMediaEntry>[];
    final folderOf = _folderReader();
    for (final path in paths) {
      if (!isLocalVideoFile(path)) continue;
      final bookmark = await _access.bookmark(path);
      final id = localMediaIdFor(path);
      if (known.contains(id)) {
        // Picked again, as a file the app could no longer read asks: the
        // entry, its progress and its match stay, and it is readable again.
        if (bookmark != null) _update(id, (entry) => entry.copyWith(bookmark: () => bookmark));
        if (state.noAccess.contains(id)) state = state.copyWith(noAccess: {...state.noAccess}..remove(id));
        continue;
      }
      final video = await describeLocalVideo(path, folder: await folderOf(path));
      added.add(LocalMediaEntry(
        path: path,
        addedAt: DateTime.now(),
        size: video.size,
        subtitles: video.subtitles,
        bookmark: bookmark,
      ));
      known.add(localMediaIdFor(path));
    }
    if (added.isEmpty) return 0;
    _setEntries([...state.entries, ...added]);
    unawaited(matchAll(ids: added.map((entry) => entry.id).toSet()));
    return added.length;
  }

  /// Reads the folder a video is in, each folder once for as long as the
  /// reader is kept: files picked together mostly come from one. A folder
  /// that could not be listed is asked again, since the grant that opens the
  /// next file may open its folder too.
  Future<LocalVideoFolder> Function(String path) _folderReader() {
    final read = <String, LocalVideoFolder>{};
    return (path) async {
      final directory = p.dirname(path);
      final known = read[directory];
      if (known != null) return known;
      final folder = await readLocalVideoFolder(Directory(directory));
      if (folder.listed) read[directory] = folder;
      return folder;
    };
  }

  /// The entry for a file handed to the app from outside it ("Open with
  /// Chudder"; see ExternalOpenHost): added like a picked file - on a Mac
  /// with a bookmark, made while the system's grant for this launch holds -
  /// so it is listed with the rest and resumes where it was left next time.
  /// A content address another app lent for this launch only is not added:
  /// it plays as it is, by [displayName]. Null for a file that is no video.
  Future<LocalMediaEntry?> entryForOpenedFile(String location, {String? displayName}) async {
    if (isContentUriLocation(location)) {
      return LocalMediaEntry(path: location, addedAt: DateTime.now(), displayName: displayName);
    }
    await addFiles([location]);
    final id = localMediaIdFor(location);
    return state.entries.firstWhereOrNull((entry) => entry.id == id);
  }

  /// Adds a folder and every video under it. Returns how many were new.
  Future<int> addFolder(String folder) async {
    final folders = state.folders.contains(folder) ? state.folders : [...state.folders, folder];
    final bookmark = await _access.bookmark(folder);
    state = state.copyWith(
      folders: folders,
      folderBookmarks: bookmark == null ? null : {...state.folderBookmarks, folder: bookmark},
      scanning: true,
    );
    try {
      final added = await _scanFolder(folder);
      _save();
      unawaited(matchAll(ids: added));
      return added.length;
    } finally {
      state = state.copyWith(scanning: false);
    }
  }

  /// Every added folder scanned again: new files come in, files that are gone
  /// go, and the subtitles next to each are listed afresh. A file added on its
  /// own stays listed, shown as missing, until it is removed.
  Future<void> rescan() async {
    if (state.scanning) return;
    state = state.copyWith(scanning: true);
    final added = <String>{};
    try {
      for (final folder in state.folders) {
        final grant = await _openFolder(folder);
        try {
          added.addAll(await _scanFolder(folder));
        } finally {
          await grant.release();
        }
      }
      final folderOf = _folderReader();
      final singles = <LocalMediaEntry>[];
      final noAccess = <String>{};
      for (final entry in state.entries) {
        if (entry.folder != null) {
          singles.add(entry);
          continue;
        }
        final grant = await _openFile(entry);
        try {
          final refreshed = grant.refreshedBookmark;
          final kept = refreshed == null ? entry : entry.copyWith(bookmark: () => refreshed);
          // Missing or out of reach: kept as it was, shown as such.
          final failure = await _access.probeFile(grant.path);
          if (failure != null) {
            if (_where(failure) == LocalReadFailure.noAccess) noAccess.add(entry.id);
            singles.add(kept);
            continue;
          }
          final video = await describeLocalVideo(grant.path, folder: await folderOf(grant.path));
          singles.add(kept.copyWith(
            size: video.size,
            // A file readable where its folder is not: its subtitles as before.
            subtitles: video.listed ? video.subtitles : null,
          ));
        } finally {
          await grant.release();
        }
      }
      state = state.copyWith(noAccess: noAccess);
      _setEntries(singles);
    } finally {
      state = state.copyWith(scanning: false);
    }
    unawaited(matchAll(ids: added));
  }

  /// Scans [folder] into the list; returns the ids that are new. A folder
  /// that cannot be read leaves the list as it was and is noted in
  /// [LocalMediaState.folderProblems]: no access is not "empty".
  Future<Set<String>> _scanFolder(String folder) async {
    final scan = await scanLocalFolder(folder, list: _access.list);
    final failure = _where(scan.failureOf(folder));
    if (failure != null) {
      _log.warning('The folder $folder could not be read (${failure.name}); its files are kept');
      state = state.copyWith(folderProblems: {...state.folderProblems, folder: failure});
      return const {};
    }
    if (state.folderProblems.containsKey(folder)) {
      state = state.copyWith(folderProblems: {...state.folderProblems}..remove(folder));
    }
    if (scan.unread.isNotEmpty) {
      _log.warning('Folders under $folder could not be read; their files are kept: ${scan.unread.keys.join(', ')}');
    }
    final videos = scan.videos;
    final found = {for (final video in videos) localMediaIdFor(video.path): video};
    final existing = {for (final entry in state.entries) entry.id: entry};
    final added = <String>{};
    final entries = <LocalMediaEntry>[];
    for (final entry in state.entries) {
      if (entry.folder == folder) {
        final video = found[entry.id];
        // Gone from the folder: gone from the list, unless it was in a folder
        // under it that could not be listed.
        if (video == null) {
          if (scan.unseen(entry.path)) entries.add(entry);
          continue;
        }
        entries.add(entry.copyWith(size: video.size, subtitles: video.subtitles));
      } else {
        entries.add(entry);
      }
    }
    for (final video in videos) {
      final id = localMediaIdFor(video.path);
      if (existing.containsKey(id)) {
        // Added on its own before, now under this folder as well.
        final index = entries.indexWhere((entry) => entry.id == id);
        if (index >= 0 && entries[index].folder == null) {
          entries[index] = entries[index].copyWith(folder: () => folder, subtitles: video.subtitles);
        }
        continue;
      }
      entries.add(LocalMediaEntry(
        path: video.path,
        addedAt: DateTime.now(),
        folder: folder,
        size: video.size,
        subtitles: video.subtitles,
      ));
      added.add(id);
    }
    // Read through the folder now: a file that was out of reach on its own is
    // not any more.
    final readable = state.noAccess.difference(found.keys.toSet());
    state = state.copyWith(entries: entries, noAccess: readable.length == state.noAccess.length ? null : readable);
    return added;
  }

  void remove(String id) => _setEntries(state.entries.where((entry) => entry.id != id).toList());

  /// Takes a folder out with every file that came with it.
  void removeFolder(String folder) {
    state = state.copyWith(
      folderBookmarks: {...state.folderBookmarks}..remove(folder),
      folderProblems: {...state.folderProblems}..remove(folder),
    );
    _setEntries(
      state.entries.where((entry) => entry.folder != folder).toList(),
      folders: state.folders.where((value) => value != folder).toList(),
    );
  }

  /// [failure] as this platform can act on it: "no access" only where
  /// picking again grants it (bookmarks); elsewhere it is a read error.
  LocalReadFailure? _where(LocalReadFailure? failure) =>
      failure == LocalReadFailure.noAccess && !_access.supported ? LocalReadFailure.failed : failure;

  /// Picked again to let the app back in: [picked] is the folder chosen for
  /// [folder]. The same folder takes a bookmark and is read again; every file
  /// it had keeps its progress and match. Returns false for another folder,
  /// which is left alone.
  Future<bool> regrantFolder(String folder, String picked) async {
    if (!p.equals(p.normalize(folder), p.normalize(picked))) return false;
    await addFolder(folder);
    return true;
  }

  /// Looks for what this launch cannot read: folders and single files kept
  /// without a bookmark (added before bookmarks were kept). They are only
  /// marked; nothing is dropped.
  Future<void> checkAccess() async {
    if (!ref.mounted) return;
    final folders = <String>[];
    for (final folder in state.folders) {
      if (state.folderBookmarks.containsKey(folder)) continue;
      final failure = await _access.probeFolder(folder);
      if (!ref.mounted) return;
      if (failure == LocalReadFailure.noAccess) folders.add(folder);
    }
    final files = <String>[];
    for (final entry in state.entries) {
      if (entry.folder != null || entry.bookmark != null) continue;
      final failure = await _access.probeFile(entry.path);
      if (!ref.mounted) return;
      if (failure == LocalReadFailure.noAccess) files.add(entry.id);
    }
    // Picked again or scanned while this looked: what was fixed meanwhile
    // stays fixed.
    if (state.scanning) return;
    final stillFolders = folders.where((folder) => state.folders.contains(folder) && !state.folderBookmarks.containsKey(folder));
    final stillFiles = files.where((id) {
      final entry = state.byId(id);
      return entry != null && entry.bookmark == null && entry.folder == null;
    });
    if (stillFolders.isEmpty && stillFiles.isEmpty) return;
    state = state.copyWith(
      folderProblems: {...state.folderProblems, for (final folder in stillFolders) folder: LocalReadFailure.noAccess},
      noAccess: {...state.noAccess, ...stillFiles},
    );
  }

  /// Opens [entry] for reading - through its own bookmark, or its folder's -
  /// until the grant is released; a bookmark that had gone stale is kept
  /// afresh. Where there are no bookmarks the grant is the path itself.
  Future<LocalFileGrant> openForReading(LocalMediaEntry entry) async {
    final folder = entry.folder;
    if (entry.bookmark == null && folder != null && state.folderBookmarks.containsKey(folder)) {
      final grant = await _openFolder(folder);
      // Where the folder is now, should it have moved.
      return grant.at(p.join(grant.path, p.relative(entry.path, from: folder)));
    }
    return _openFile(entry);
  }

  Future<LocalFileGrant> _openFile(LocalMediaEntry entry) async {
    final grant = await _access.open(entry.path, entry.bookmark);
    final refreshed = grant.refreshedBookmark;
    if (refreshed != null) _update(entry.id, (current) => current.copyWith(bookmark: () => refreshed));
    return grant;
  }

  Future<LocalFileGrant> _openFolder(String folder) async {
    final grant = await _access.open(folder, state.folderBookmarks[folder]);
    final refreshed = grant.refreshedBookmark;
    if (refreshed != null) {
      state = state.copyWith(folderBookmarks: {...state.folderBookmarks, folder: refreshed});
      _save();
    }
    return grant;
  }

  /// The match the user picked: kept, and left alone by later matching.
  void setMatch(String id, LocalMediaMatch match) {
    final userId = _userId;
    if (userId == null) return;
    _update(id, (entry) => entry.withMatch(userId, match.copyWith(pinned: true)));
  }

  /// Where [id] was left, written at once but apart from the library: a
  /// playing film calls this every ten seconds, and writing hundreds of
  /// entries each time held up the picture.
  void updateResume(String id, LocalResume resume) {
    final entries = _changed(id, (entry) => entry.copyWith(resume: resume));
    if (entries == null) return;
    state = state.copyWith(entries: entries);
    _resumes[id] = resume;
    try {
      ref.read(sharedPreferencesProvider).setString(
            localMediaResumeKey,
            jsonEncode({for (final entry in _resumes.entries) entry.key: entry.value.toJson()}),
          );
    } catch (error) {
      _log.warning('Where a local file was left could not be saved: $error');
    }
  }

  void _update(String id, LocalMediaEntry Function(LocalMediaEntry entry) change, {bool soon = false}) {
    final entries = _changed(id, change);
    if (entries != null) _setEntries(entries, soon: soon);
  }

  /// The entries with [change] made to the one called [id]; null without it.
  List<LocalMediaEntry>? _changed(String id, LocalMediaEntry Function(LocalMediaEntry entry) change) {
    final index = state.entries.indexWhere((entry) => entry.id == id);
    if (index < 0) return null;
    final entries = [...state.entries];
    entries[index] = change(entries[index]);
    return entries;
  }

  /// Matches the files that have no match for the signed-in account yet -
  /// [ids] only, when given. With [again], the ones matched automatically
  /// before are looked up afresh; a match the user picked is never touched.
  Future<void> matchAll({Set<String>? ids, bool again = false}) async {
    final userId = _userId;
    if (userId == null) return;
    final todo = state.entries.where((entry) {
      if (ids != null && !ids.contains(entry.id)) return false;
      if (state.matching.contains(entry.id)) return false;
      final match = entry.matchFor(userId);
      if (match == null) return true;
      return again && !match.pinned;
    }).toList();
    if (todo.isEmpty) return;
    state = state.copyWith(matching: {...state.matching, ...todo.map((entry) => entry.id)});
    final matcher = LocalMediaMatcher(ref.read(localMatchApiProvider));
    final queue = [...todo];
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        final entry = queue.removeAt(0);
        LocalMediaMatch? match;
        try {
          match = await matcher.match(entry.parsed);
        } catch (error) {
          _log.warning('Matching ${entry.fileName} failed: $error');
        }
        if (!ref.mounted) return;
        state = state.copyWith(matching: {...state.matching}..remove(entry.id));
        if (match != null && _userId == userId) {
          _update(entry.id, (current) {
            // Picked by hand while this was on its way: that stands.
            if (current.matchFor(userId)?.pinned == true) return current;
            return current.withMatch(userId, match);
          }, soon: true);
        }
      }
    }

    await Future.wait(List.generate(_matchConcurrency, (_) => worker()));
    if (ref.mounted && _pendingSave != null) _save();
  }
}

/// [LocalMatchApi] against the signed-in Jellyfin server.
class JellyfinLocalMatchApi implements LocalMatchApi {
  JellyfinLocalMatchApi(this.ref);

  final Ref ref;

  /// Set once the server refused a metadata search, for the rest of the run.
  static bool _remoteRefused = false;

  @override
  bool get canSearchRemote => !_remoteRefused;

  @override
  Future<List<LocalMatchCandidate>> searchLibrary(String query, {required bool series}) async {
    final response = await ref.read(jellyApiProvider).itemsGet(
          searchTerm: query,
          recursive: true,
          includeItemTypes: [series ? BaseItemKind.series : BaseItemKind.movie],
          fields: [ItemFields.overview, ItemFields.providerids],
          enableUserData: true,
          limit: 20,
        );
    final items = response.body?.items ?? const <ItemBaseModel>[];
    return items
        .map((item) => LocalMatchCandidate(
              source: LocalMatchSource.library,
              id: item.id,
              name: item.name,
              isSeries: series,
              year: item.overview.productionYear ?? item.overview.yearAired,
              overview: item.overview.summary.isEmpty ? null : item.overview.summary,
              imageUrl: item.images?.primary?.path,
              backdropUrl: item.images?.backDrop?.firstOrNull?.path,
            ))
        .toList();
  }

  @override
  Future<List<LocalEpisodeCandidate>> libraryEpisodes(String seriesId, {int? season}) async {
    final response = await ref.read(jellyApiProvider).showsSeriesIdEpisodesGet(
          seriesId: seriesId,
          season: season,
          fields: [ItemFields.overview],
          enableUserData: true,
        );
    return (response.body?.items ?? const <BaseItemDto>[])
        .where((dto) => dto.id != null)
        .map((dto) => LocalEpisodeCandidate(
              id: dto.id!,
              name: dto.name ?? '',
              season: dto.parentIndexNumber,
              episode: dto.indexNumber,
              episodeEnd: dto.indexNumberEnd,
              overview: dto.overview,
            ))
        .toList();
  }

  @override
  Future<List<LocalMatchCandidate>> searchRemote(String query, {int? year, required bool series}) async {
    if (_remoteRefused) return const [];
    final api = ref.read(jellyApiProvider);
    final response = series
        ? await api.itemsRemoteSearchSeriesPost(
            body: SeriesInfoRemoteSearchQuery(
              searchInfo: SeriesInfo(name: query, year: year),
              includeDisabledProviders: false,
            ),
          )
        : await api.itemsRemoteSearchMoviePost(
            body: MovieInfoRemoteSearchQuery(
              searchInfo: MovieInfo(name: query, year: year),
              includeDisabledProviders: false,
            ),
          );
    if (response.statusCode == 401 || response.statusCode == 403) {
      _log.info('The server does not let this account search its metadata providers');
      _remoteRefused = true;
      return const [];
    }
    return (response.body ?? const <RemoteSearchResult>[])
        .where((result) => (result.name ?? '').isNotEmpty)
        .map((result) => LocalMatchCandidate(
              source: LocalMatchSource.remote,
              name: result.name!,
              isSeries: series,
              year: result.productionYear ?? result.premiereDate?.year,
              overview: result.overview,
              imageUrl: smallerRemoteImage(result.imageUrl),
              providerIds: {
                for (final entry in (result.providerIds ?? const <String, dynamic>{}).entries)
                  if (entry.value != null) entry.key: entry.value.toString(),
              },
              providerName: result.searchProviderName,
            ))
        .toList();
  }
}

/// TheMovieDb hands out the original upload, often several megabytes for a
/// poster: the 500 pixel one is asked for instead.
String? smallerRemoteImage(String? url) {
  if (url == null || url.isEmpty) return null;
  return url.replaceFirst('image.tmdb.org/t/p/original/', 'image.tmdb.org/t/p/w500/');
}

/// Reads [path] the way the matcher does, for the screen.
ParsedMediaName parsedLocalName(String path) => parseMediaPath(path);
