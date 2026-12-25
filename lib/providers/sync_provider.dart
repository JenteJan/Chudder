import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide ConnectionState;

import 'package:background_downloader/background_downloader.dart';
import 'package:chopper/chopper.dart' show ChopperHttpException;
import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/api_result.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/album_model.dart';
import 'package:chudder/models/items/artist_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/playlist_model.dart';
import 'package:chudder/models/items/season_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/models/items/specific_parent.dart';
import 'package:chudder/models/syncing/database_item.dart';
import 'package:chudder/models/syncing/download_stream.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/models/syncing/sync_settings_model.dart';
import 'package:chudder/models/syncing/transcode_download_model.dart';
import 'package:chudder/models/syncing/transcode_music_download_model.dart';
import 'package:chudder/models/video_stream_model.dart';
import 'package:chudder/profiles/default_profile.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/settings/widgets/transcode_music_settings_popup.dart';
import 'package:chudder/screens/settings/widgets/transcode_settings_popup.dart';
import 'package:chudder/providers/sync/background_download_provider.dart';
import 'package:chudder/providers/sync/download_hold_provider.dart';
import 'package:chudder/providers/sync/fetch_queue.dart';
import 'package:chudder/providers/sync/sync_provider_media.dart';
import 'package:chudder/providers/sync/item_activity_provider.dart';
import 'package:chudder/providers/sync/sync_refresh.dart';
import 'package:chudder/providers/sync/sync_removal_plan.dart';
import 'package:chudder/providers/sync/sync_provider_overlay.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/services/notification_service.dart';
import 'package:chudder/util/duration_extensions.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/pick_folder.dart';
import 'package:chudder/util/recyclable_http_client.dart';
import 'package:chudder/util/string_extensions.dart';
import 'package:chudder/util/synced_artwork.dart';
import 'package:chudder/util/write_whole.dart';

final syncProvider = StateNotifierProvider<SyncNotifier, SyncSettingsModel>((ref) => throw UnimplementedError());

/// The quality a download was asked for at: null for whichever the saved
/// default is.
typedef DownloadQualityChoice = ({TranscodeDownloadModel? video, TranscodeMusicDownloadModel? music});

final downloadTasksProvider = StateProvider.family<DownloadStream, String?>((ref, id) => DownloadStream.empty());

final activeDownloadTasksProvider = StateProvider<List<DownloadTask>>((ref) {
  return [];
});

/// Every download that has not finished, by item id: running, waiting,
/// paused and failed alike. Restored from the downloader's records at launch,
/// so a download that failed while the app was away still says so.
final downloadQueueProvider = StateProvider<Map<String, DownloadStream>>((ref) => const {});

int _sizeOfDirectory(String path) {
  var size = 0;
  for (final entity in Directory(path).listSync(recursive: true, followLinks: false)) {
    if (entity is File) size += entity.lengthSync();
  }
  return size;
}

/// How often the server may fail to hand over what comes with a download
/// before that is left alone. Not being reached does not count.
const _extrasTries = 5;

/// How long watch progress the server refused is left before it is offered
/// again.
const _refusedProgressRest = Duration(minutes: 5);

/// Every field the server gives for a single item, for asking for many at
/// once: data.json is what the offline pages read, so a track fetched with
/// the rest of its album has to hold as much as one fetched alone. Without
/// the two a single item does not come with either.
final _everyField = ItemFields.values
    .where((field) => !const [
          ItemFields.swaggerGeneratedUnknown,
          ItemFields.seasonuserdata,
          ItemFields.refreshstate,
        ].contains(field))
    .toList();

class SyncNotifier extends StateNotifier<SyncSettingsModel> {
  SyncNotifier(
    this.ref,
    this.mobileDirectory, {
    @visibleForTesting AppDatabase? database,
    @visibleForTesting RecyclableHttpClient? filesClient,
  })  : _db = database ?? AppDatabase(ref),
        filesClient = filesClient ?? RecyclableHttpClient(),
        super(SyncSettingsModel()) {
    _init();
  }

  final Ref ref;
  final AppDatabase _db;
  final Directory mobileDirectory;
  final String subPath = "Synced";

  bool updatingSyncStatus = false;

  /// Watch progress the server answered with an error - most often for a title
  /// it no longer has - and when. It stays marked as not sent.
  final Map<String, DateTime> _refusedProgress = {};

  /// Items being removed, and everything under them. A removal takes a while
  /// (tasks to cancel, folders to delete), and in that time a second press of
  /// Remove, or a download that is still fetching its metadata, would put the
  /// rows straight back or run the same removal twice.
  final Set<String> _deleting = {};

  /// Whether [id] is on its way out; downloads that would recreate it stand
  /// down.
  bool isBeingRemoved(String id) => _deleting.contains(id);

  StreamSubscription<List<SyncedItem>>? _subscription;
  StreamSubscription<void>? _artworkSubscription;

  /// The connections for what comes with a download, kept between files. Not
  /// the API's own, so the screens' requests do not queue behind them.
  final RecyclableHttpClient filesClient;

  /// Subtitles, trick play, chapter pictures, segments and lyrics.
  late final FetchQueue _extras = FetchQueue(fetch: _fetchExtras, allowed: () => _mayFetchFiles);

  /// Posters, stills and backdrops. Of their own, so a film's subtitles do not
  /// hold up the pictures of the rest.
  late final FetchQueue _artwork = FetchQueue(fetch: _fetchArtwork, allowed: () => _mayFetchFiles, atOnce: 4);

  /// Pictures the server would not hand over; not asked again this launch.
  final Set<String> _refusedPictures = {};

  /// Pictures that came in and are not in the database yet, by item.
  final Map<String, ({SyncedItem row, ImagesData images})> _artworkToWrite = {};
  Timer? _artworkWrite;

  /// Downloads whose address is still to be asked of the server, by item.
  final Map<String, Future<bool?> Function()> _toStart = {};
  int _starting = 0;

  /// Shows whose other seasons are being listed behind the download.
  final Set<String> _listingBehind = {};

  /// Lists being made now. Their file says cut short as well, and is not to be
  /// taken at its word.
  final Set<String> _listingNow = {};

  /// Lists that were cut short, to be finished when there is a connection.
  final Set<String> _unfinishedLists = {};

  Timer? _cleanupTimer;
  Timer? _unfinishedTimer;

  /// Whether the files that come with a download may be fetched now. The
  /// Wi-Fi setting holds the videos back on a phone only (the downloader does
  /// not look at it on a desktop), so the same goes for these.
  bool get _mayFetchFiles {
    if (kIsWeb || !mounted) return false;
    final connection = ref.read(connectivityStatusProvider);
    if (connection == ConnectionState.offline) return false;
    final isPhone = defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;
    return !isPhone ||
        connection.homeInternet ||
        !ref.read(clientSettingsProvider.select((value) => value.requireWifi));
  }

  @override
  set state(SyncSettingsModel value) {
    super.state = value;
    updateSyncStates();
  }

  Future<void> updateSyncStates() async {
    // Taken before the query rather than after it: at launch this is asked
    // three times in a row, and each call used to run the query before the
    // first of them had marked itself as under way.
    if (updatingSyncStatus) return;
    updatingSyncStatus = true;
    try {
      // Coming back online asks again.
      if (ref.read(connectivityStatusProvider) == ConnectionState.offline) return;
      final lastState = (await _db.getUnsyncedItems.get()).where((item) => item.userData != null).toList();
      for (final item in lastState) {
        // Sent as whoever is signed in by now.
        if (!mounted || item.userId != ref.read(userProvider)?.id) break;
        final refused = _refusedProgress[item.id];
        if (refused != null && clock.now().difference(refused) < _refusedProgressRest) continue;
        try {
          await ref.read(jellyApiProvider).userItemsItemIdUserDataPost(itemId: item.id, body: item.userData);
        } on ChopperHttpException {
          // An answer, so the rest can still go.
          _refusedProgress[item.id] = clock.now();
          continue;
        }
        _refusedProgress.remove(item.id);
        await _db.markSent(item);
      }
    } catch (e) {
      // Not reached: the rest would fail the same way.
      // log('Error updating sync states: $e');
    } finally {
      updatingSyncStatus = false;
    }
  }

  void _init() {
    // Later, and off the launch: it walks the system temp directory, which on
    // a desktop holds thousands of entries, and nothing depends on it. The
    // browser has no such directory, and asking path_provider for one there
    // throws an unhandled MissingPluginException into the console.
    if (!kIsWeb) {
      _cleanupTimer = Timer(const Duration(seconds: 15), () {
        cleanupTemporaryFiles();
        _findMissingArtwork();
      });
    }
    ref.listen(
      userProvider,
      (previous, next) {
        if (previous?.id != next?.id) {
          if (next?.id != null) {
            _initializeQueryStream(id: next!.id);
          }
        }
      },
    );

    ref.listen(connectivityStatusProvider, (_, next) {
      // What is under way is on the network that was: it would hang, or, off
      // Wi-Fi, go on over mobile data.
      _extras.wake(newConnection: true);
      _artwork.wake(newConnection: true);
      filesClient.recycle();
      if (next != ConnectionState.offline) {
        _refusedProgress.clear();
        updateSyncStates();
        _finishLists();
      }
    });
    ref.listen(clientSettingsProvider.select((value) => value.requireWifi), (_, _) {
      _extras.wake();
      _artwork.wake();
    });
    _initializeQueryStream();
  }

  void _initializeQueryStream({String? id}) async {
    final userId = id ?? ref.read(userProvider)?.id;
    _subscription?.cancel();
    state = state.copyWith(items: []);

    // All of it is about the rows of the account that was.
    _toStart.clear();
    _refusedProgress.clear();
    _unfinishedLists.clear();
    _artworkToWrite.clear();
    _extras.clear().ignore();
    _artwork.clear().ignore();
    _unfinishedTimer?.cancel();

    if (userId == null) return;
    if (!kIsWeb) _unfinishedTimer = Timer(const Duration(seconds: 3), _findUnfinished);

    // Only the roots, and only from the one query. This used to read every
    // row - the series, each season and each episode of every sync - convert
    // each one, which is a file read and a JSON decode on this isolate, and
    // then keep the handful with no parent; and it did that twice, once to
    // seed the state and once more for the watch's first emission.
    _subscription = _db.getParentItems.watch().listen((items) {
      state = state.copyWith(items: items);
    });

    _artworkSubscription?.cancel();
    _artworkSubscription = _db.getArtwork.watch().listen(SyncedArtwork.replaceAll);
  }

  /// Picks up what the last run did not get to: extras of downloads still to
  /// come, and lists cut short.
  Future<void> _findUnfinished() async {
    try {
      final rows = await _db.getFolders.get();
      final sizes = await fileSizesOf([
        for (final row in rows) ...[
          path.join(row.path ?? '', SyncedItem.extrasFileName),
          path.join(row.path ?? '', SyncedItem.listingFileName),
        ],
      ]);
      if (!mounted) return;
      final extras = <String>[];
      for (final (index, row) in rows.indexed) {
        if (row.path?.isNotEmpty != true) continue;
        if (sizes[index * 2] != null) extras.add(row.id);
        if (sizes[index * 2 + 1] != null) _unfinishedLists.add(row.id);
      }
      _extras.add(extras);
      await _finishLists();
    } catch (e) {
      log('Looking for unfinished downloads failed: $e');
    }
  }

  /// Lists what the server has under the shows, albums, artists and playlists
  /// whose list was cut short. Nothing is downloaded: what was not started
  /// shows as not on the device.
  Future<void> _finishLists() async {
    for (final id in _unfinishedLists.toList()) {
      if (!mounted || ref.read(connectivityStatusProvider) == ConnectionState.offline) return;
      if (_listingNow.contains(id) || !_unfinishedLists.remove(id)) continue;
      try {
        final root = await getSyncedItem(id);
        if (root != null) await _listAgain(root);
      } catch (e) {
        // It is back in the set, for the next connection.
        log('Finishing the list of $id failed: $e');
      }
    }
  }

  static bool _isOnServer(ImageData? image) => image?.path.startsWith('http') ?? false;

  static Iterable<ImageData> _picturesOf(ImagesData images) =>
      [images.primary, images.thumb, images.logo, ...?images.backDrop].nonNulls;

  static bool _missesPictures(ImagesData? images) => images != null && _picturesOf(images).any(_isOnServer);

  /// Finds the pictures that have not come down: of new downloads, of those
  /// made before thumbs were saved, and any the server did not hand over at
  /// the time. That a row still has the server's address is all there is to
  /// know it by, so it holds over a restart.
  Future<void> _findMissingArtwork() async {
    try {
      final rows = (await _db.getArtworkRows.get())
          .where((row) => row.path?.isNotEmpty == true && _missesPictures(row.images))
          .toList();
      // A show before its episodes: their folders are inside its own.
      rows.sort((a, b) => a.path!.length.compareTo(b.path!.length));
      if (mounted) _artwork.add(rows.map((row) => row.id));
    } catch (e) {
      log('Looking for missing download artwork failed: $e');
    }
  }

  /// Fetches the pictures of one item that still have the server's address.
  Future<bool> _fetchArtwork(String id, FetchRun run) async {
    final row = await getSyncedItem(id);
    final images = row?.fImages;
    if (row == null || images == null || isBeingRemoved(id) || !await row.directory.exists()) return true;

    // A track shows its album's pictures, from the album's folder.
    final album = row.itemModel is AudioModel ? await getSyncedItem(row.parentId) : null;
    var changed = false;
    var reached = true;

    Future<ImageData?> save(ImageData? image, String fileName) async {
      if (image == null || !_isOnServer(image) || _refusedPictures.contains(image.path)) return image;
      final shared = _pictureWithKey(album?.fImages, image.key);
      if (album != null && shared != null) {
        // Not there yet: the album hands it down once it is.
        if (_isOnServer(shared)) return image;
        changed = true;
        return _picturesFrom(album.directory, row.directory, shared);
      }
      final outcome = await fetchToFile(
        filesClient,
        currentServerUrl(image.path),
        File(path.join(row.directory.path, fileName)),
        run: run,
      );
      switch (outcome) {
        case FetchOutcome.saved:
          changed = true;
          return image.copyWith(path: fileName);
        case FetchOutcome.unreachable:
          reached = false;
        case FetchOutcome.absent || FetchOutcome.refused:
          _refusedPictures.add(image.path);
      }
      return image;
    }

    final primary = await save(images.primary, primaryFileName);
    final thumb = await save(images.thumb, thumbFileName);
    final logo = await save(images.logo, logoFileName);
    final backdrops = <ImageData>[];
    for (final backdrop in images.backDrop ?? const <ImageData>[]) {
      backdrops.add(await save(backdrop, backdropFileName(backdrop)) ?? backdrop);
    }
    // A turn that was stopped may be of a row that is on its way out, or of
    // another account.
    if (run.isStopped || !mounted) return false;
    if (changed) {
      _writeArtworkSoon(
        row,
        images.copyWith(
          primary: () => primary,
          thumb: () => thumb,
          logo: () => logo,
          backDrop: () => images.backDrop == null ? null : backdrops,
        ),
      );
    }
    return reached;
  }

  static ImageData? _pictureWithKey(ImagesData? images, String key) =>
      images == null || key.isEmpty ? null : _picturesOf(images).firstWhereOrNull((image) => image.key == key);

  /// [image], a file in [owner], as seen from the folder [from].
  static ImageData _picturesFrom(Directory owner, Directory from, ImageData image) =>
      image.copyWith(path: path.relative(path.join(owner.path, image.path), from: from.path));

  /// Together with what else comes in within the second: a write makes every
  /// card on screen read its row again, and a long show is hundreds of stills.
  void _writeArtworkSoon(SyncedItem row, ImagesData images) {
    _artworkToWrite[row.id] = (row: row, images: images);
    _artworkWrite ??= Timer(const Duration(seconds: 1), _writeArtwork);
  }

  Future<void> _writeArtwork() async {
    _artworkWrite = null;
    if (!mounted) return;
    final changes = _artworkToWrite.values.toList();
    _artworkToWrite.clear();
    try {
      await _db.updateImages(changes);
      // The tracks of an album that got its pictures just now.
      final tracks = <({SyncedItem row, ImagesData images})>[];
      for (final (:row, :images) in changes) {
        if (row.itemModel is! AlbumModel) continue;
        for (final track in await getChildren(row.id)) {
          final own = track.fImages;
          if (own == null || !_missesPictures(own)) continue;
          ImageData? hand(ImageData? image) {
            final shared = _isOnServer(image) ? _pictureWithKey(images, image!.key) : null;
            if (shared == null || _isOnServer(shared)) return image;
            return _picturesFrom(row.directory, track.directory, shared);
          }

          tracks.add((
            row: track,
            images: own.copyWith(
              primary: () => hand(own.primary),
              thumb: () => hand(own.thumb),
              logo: () => hand(own.logo),
              backDrop: () => own.backDrop?.map(hand).nonNulls.toList(),
            ),
          ));
        }
      }
      if (tracks.isNotEmpty) await _db.updateImages(tracks);
    } catch (e) {
      log('Writing download artwork failed: $e');
    }
  }

  /// Fetches what comes with one download besides the video. True when all of
  /// it is in, or there is no more to be had.
  Future<bool> _fetchExtras(String id, FetchRun run) async {
    final row = await getSyncedItem(id);
    final model = row?.itemModel;
    if (row == null || model == null || isBeingRemoved(id)) return true;
    if (!await row.extrasFile.exists()) return true;
    final refusals = await _refusalsIn(row.extrasFile);
    final lastTry = refusals + 1 >= _extrasTries;

    var worst = FetchOutcome.saved;
    var current = row;
    Future<void> write(SyncedItem Function(SyncedItem current) change) async {
      if (run.isStopped || !mounted) return;
      current = change(current);
      await _db.updateDownload(current);
    }

    Future<void> subtitles() async {
      if (model is AudioModel) return;
      final outcome = await fetchSubtitles(
        row,
        run,
        (subtitles) => write((current) => current.copyWith(subtitles: subtitles)),
      );
      worst = worst.worst(outcome);
    }

    Future<void> others() async {
      final chapters = await fetchChapterImages(row, run);
      worst = worst.worst(chapters.outcome);
      if (model is AudioModel) {
        final lyrics = await _saveSyncedLyrics(row);
        worst = worst.worst(lyrics);
        await write((current) => current.copyWith(fChapters: chapters.chapters));
        return;
      }

      final segments = row.mediaSegments == null && !run.isStopped ? await api.mediaSegmentsGet(id: id) : null;
      if (row.mediaSegments == null) {
        // Null for an error of any kind, so not asked for ever.
        worst = worst.worst(segments == null ? FetchOutcome.refused : FetchOutcome.ofStatus(segments.statusCode));
      }

      var trickPlay = row.fTrickPlayModel;
      if (trickPlay == null && !run.isStopped) {
        final fetched = await fetchTrickPlay(row, model, run);
        worst = worst.worst(fetched.outcome);
        // Not a part of the tiles while the rest may still come.
        final settled = switch (fetched.outcome) {
          FetchOutcome.saved || FetchOutcome.absent => true,
          FetchOutcome.refused => lastTry,
          FetchOutcome.unreachable => false,
        };
        if (settled) trickPlay = fetched.trickPlay;
      }
      await write((current) => current.copyWith(
            fChapters: chapters.chapters,
            mediaSegments: segments?.isSuccessful == true ? segments?.body : current.mediaSegments,
            fTrickPlayModel: trickPlay,
          ));
    }

    // Side by side: the subtitles can wait on the server for minutes.
    await Future.wait([subtitles(), others()]);
    if (run.isStopped || !mounted || worst == FetchOutcome.unreachable) return false;
    if (worst == FetchOutcome.refused) {
      if (!lastTry) {
        await row.extrasFile.writeAsString(jsonEncode({'refusals': refusals + 1}));
        return false;
      }
      log('The server did not hand over all that comes with $id after $_extrasTries tries');
    }
    if (await row.extrasFile.exists()) await row.extrasFile.delete();
    return true;
  }

  static Future<int> _refusalsIn(File file) async {
    try {
      return (jsonDecode(await file.readAsString()) as Map<String, dynamic>)['refusals'] as int? ?? 0;
    } catch (_) {
      return 0;
    }
  }

  Future<void> cleanupTemporaryFiles() async {
    final activeDownloads = ref.read(activeDownloadTasksProvider);
    if (activeDownloads.isNotEmpty) return;
    // The in-memory list is empty after every launch, including one where
    // downloads are still going in the background or are paused with their
    // partial files kept for resuming - those files are what this sweeps.
    if (await ref.read(backgroundDownloaderProvider.notifier).hasUnfinishedTasks()) return;

    // List of directories to check
    final directories = [
      //Desktop directory
      await getTemporaryDirectory(),
      //Mobile directory
      await getApplicationSupportDirectory(),
    ];

    for (final dir in directories) {
      // Streamed, and judged by name before anything is asked of the file:
      // listing synchronously blocked the app for the whole directory, and
      // every entry in it used to be stat'd to find the few that are ours.
      await for (final file in dir.list()) {
        if (file is File) {
          final fileName = file.path.split(Platform.pathSeparator).last;
          if (!fileName.startsWith('com.bbflight.background_downloader')) continue;
          try {
            final fileSize = await file.length();
            if (fileSize != 0) {
              try {
                await file.delete();
                log('Deleted temporary file: $fileName from ${dir.path}');
              } catch (e) {
                log('Failed to delete file $fileName: $e');
              }
            }
          } on PathAccessException {
            // Skip files that are inaccessible
            continue;
          }
        }
      }
    }
  }

  Future<List<String>> getTempFiles() async {
    final tempFiles = <String>[];

    // List of directories to check
    final directories = [
      //Desktop directory
      await getTemporaryDirectory(),
      //Mobile directory
      await getApplicationSupportDirectory(),
    ];

    for (final dir in directories) {
      final List<FileSystemEntity> files = dir.listSync();

      for (var file in files) {
        if (file is File) {
          final fileName = file.path.split(Platform.pathSeparator).last;
          final fileSize = await file.length();
          if (fileName.startsWith('com.bbflight.background_downloader') && fileSize != 0) {
            tempFiles.add(file.path);
          }
        }
      }
    }

    return tempFiles;
  }

  late final JellyService api = ref.read(jellyApiProvider);

  String? get _savePath => !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)
      ? ref.read(clientSettingsProvider.select((value) => value.syncPath))
      : mobileDirectory.path;

  String? get savePath => _savePath;

  Directory get mainDirectory => Directory(path.joinAll([_savePath ?? "", subPath]));

  Directory? get saveDirectory {
    try {
      if (kIsWeb) return null;
      final directory = _savePath != null
          ? Directory(path.joinAll([_savePath ?? "", subPath, ref.read(userProvider)?.id ?? "UnknownUser"]))
          : null;
      directory?.createSync(recursive: true);
      if (directory?.existsSync() == true) {
        final noMedia = File(path.joinAll([directory?.path ?? "", ".nomedia"]));
        noMedia.writeAsString('');
        noMedia.createSync();
      }
      return directory;
    } catch (e) {
      log('Error accessing save directory: ${e.toString()}');
      return null;
    }
  }

  String? get syncPath => saveDirectory?.path;

  Future<int>? _directorySize;
  DateTime? _directorySizeAt;

  /// Off the UI isolate, and kept for a while: this walks every downloaded
  /// file, and the settings page asked for it anew on every rebuild.
  Future<int> get directorySize {
    final path = saveDirectory?.path;
    if (path == null) return Future.value(0);
    final cached = _directorySize;
    final at = _directorySizeAt;
    if (cached != null && at != null && DateTime.now().difference(at) < const Duration(seconds: 30)) {
      return cached;
    }
    _directorySizeAt = DateTime.now();
    return _directorySize = compute(_sizeOfDirectory, path);
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _artworkSubscription?.cancel();
    _cleanupTimer?.cancel();
    _unfinishedTimer?.cancel();
    _artworkWrite?.cancel();
    _toStart.clear();
    _extras.close();
    _artwork.close();
    filesClient.close();
    super.dispose();
  }

  /// The roots again, as [_initializeQueryStream] has them.
  Future<void> refresh() async => state = state.copyWith(items: await _db.getParentItems.get());

  /// Everything under each of [roots], in their order, with the files behind
  /// it read off the screen's thread first.
  Future<List<List<SyncedItem>>> getNestedChildrenOf(List<SyncedItem> roots) async {
    await _db.decodeAhead();
    return [for (final root in roots) await getNestedChildren(root)];
  }

  Future<List<SyncedItem>> getNestedChildren(SyncedItem? item) async {
    if (item == null) return [];
    if (item.itemModel?.type == FladderItemType.playlist) {
      return _getPlaylistChildrenFromOverlay(item);
    }
    return _db.getNestedChildren(item);
  }

  Future<List<SyncedItem>> getChildren(String parentId) async => await _db.getChildren(parentId).get();

  Future<List<SyncedItem>> getChildrenForItem(SyncedItem item) async {
    if (item.itemModel?.type == FladderItemType.playlist) {
      return _getPlaylistChildrenFromOverlay(item);
    }
    return getChildren(item.id);
  }

  Future<List<SyncedItem>> _getPlaylistChildrenFromOverlay(SyncedItem item) async {
    final childIds = await item.getPlaylistChildIdsAsync();
    if (childIds.isEmpty) return [];

    final children = await Future.wait(childIds.map(getSyncedItem));
    return children.whereType<SyncedItem>().where((child) => child.itemModel is AudioModel).toList();
  }

  /// Every downloaded item, as the models the library screens render.
  ///
  /// Screens that normally ask the server need something to show when there is
  /// no server, and "what is on disk" is the only honest answer. Only items
  /// whose video file is actually present are returned, so a queued or failed
  /// download never appears as something that can be played.
  Future<List<ItemBaseModel>> allDownloadedItems({Set<FladderItemType>? types}) async {
    await _db.decodeAhead(downloadedOnly: true);
    final items = await _db.getDownloadedItems.get();
    final sizes = await fileSizesOf([for (final item in items) item.videoFile.path]);
    return items
        .whereIndexed((index, _) => sizes[index] != null)
        .map((item) => item.itemModel)
        .nonNulls
        .where((model) => types == null || types.contains(model.type))
        .toList();
  }

  /// Watch progress made offline that has not reached the server yet.
  Future<int> pendingUserDataCount() async =>
      (await _db.getUnsyncedItems.get()).where((item) => item.userData != null).length;

  Future<List<SyncedItem>> getSiblings(SyncedItem syncedItem) async {
    final parentId = syncedItem.parentId;
    if (parentId == null) return [];
    await _db.decodeAhead(parentId: parentId);
    return getChildren(parentId);
  }

  Future<SyncedItem?> getSyncedItem(String? id) async {
    if (id == null) return null;
    return await _db.getItem(id).getSingleOrNull();
  }

  /// Every row in short, for the marks on the cards.
  Stream<List<DownloadRow>> watchRows() => _db.getRows.watch();

  Stream<SyncedItem?> watchItem(String id) => _db.getItem(id).watchSingleOrNull();

  Future<SyncedItem?> getParentItem(String id) async => await _db.getParent(id).getSingleOrNull();

  /// Reads the metadata of [item] and everything under it from the server
  /// again, and patches it into what is stored (see [mergeRefreshed]).
  ///
  /// One item that cannot be read - the connection dropping half way - counts
  /// as failed and the rest carry on, each written as soon as it is read.
  Future<({int updated, int failed})> refreshSyncItem(
    SyncedItem item, {
    void Function(int done, int total)? onProgress,
  }) async {
    final itemsToSync = [item, ...await getNestedChildren(item)];
    var done = 0;
    var updated = 0;
    var failed = 0;
    onProgress?.call(0, itemsToSync.length);

    // A few at a time: a show is a request per episode, and one after the
    // other made a long show a long wait.
    const batchSize = 4;
    for (var start = 0; start < itemsToSync.length; start += batchSize) {
      final batch = itemsToSync.skip(start).take(batchSize);
      await Future.wait(batch.map((itemToSync) async {
        try {
          if (await _refreshOne(itemToSync)) updated++;
        } catch (e) {
          log('Could not refresh ${itemToSync.id}: $e');
          failed++;
        }
        onProgress?.call(++done, itemsToSync.length);
      }));
    }
    return (updated: updated, failed: failed);
  }

  Future<bool> _refreshOne(SyncedItem itemToSync) async {
    if (isBeingRemoved(itemToSync.id)) return false;

    final itemResponse = await api.usersUserIdItemsItemIdGetBaseItem(itemId: itemToSync.id);
    final dto = itemResponse.bodyOrThrow;
    final itemModel = ItemBaseModel.fromBaseDto(dto, ref);
    final syncedParent = await _db.getItem(itemToSync.parentId ?? "").getSingleOrNull();
    // Its pictures are written here now, and not by the queue as well.
    await _artwork.drop([itemToSync.id]);
    final fresh = await _syncItemData(syncedParent, itemModel, dto, picturesNow: true);

    // Read again now: the row may have changed, or gone, while the server was
    // answering.
    final current = await _db.getItem(itemToSync.id).getSingleOrNull();
    if (current == null || isBeingRemoved(current.id)) return false;

    final merged = mergeRefreshed(current, fresh, itemModel: fresh.createItemModel(ref));
    await _db.insertItem(merged);
    if (_missesPictures(merged.fImages)) _artwork.add([merged.id]);
    return true;
  }

  /// Whether the server can hold more under [root] than is stored: a show, an
  /// album, an artist, a playlist. A film is one file.
  static bool canFindNew(SyncedItem root) => switch (root.itemModel) {
        SeriesModel _ || AlbumModel _ || ArtistModel _ || PlaylistModel _ => true,
        _ => false,
      };

  /// The metadata of a download refreshed, as something the person asked for:
  /// with its progress on [itemActivityProvider], and null when that download
  /// is already busy.
  Future<({int updated, int failed})?> refreshInfo(SyncedItem root) {
    final activity = ref.read(itemActivityProvider.notifier);
    return activity.run(
      root.id,
      ItemActivityKind.refreshing,
      () => refreshSyncItem(root, onProgress: (done, total) => activity.progress(root.id, done: done, total: total)),
    );
  }

  /// Asks the server what [root] holds that is not stored yet - new episodes,
  /// tracks added to an album or a playlist - and lists it as not downloaded.
  /// Nothing is downloaded; what is stored is left as it is.
  ///
  /// The number found, or null when [root] is busy. Throws when the server
  /// cannot be reached, for the caller to say so.
  Future<int?> findNew(SyncedItem root) {
    return ref.read(itemActivityProvider.notifier).run(root.id, ItemActivityKind.searching, () async {
      final before = (await getNestedChildren(root)).map((child) => child.id).toSet();
      final result = await _listAgain(root);
      if (result == null) throw StateError('The server did not answer for ${root.id}');
      final after = (await getNestedChildren(root)).map((child) => child.id).toSet();
      return after.difference(before).length;
    });
  }

  Future<SyncedItem?> _listAgain(SyncedItem root) async => switch (root.itemModel) {
        SeriesModel series => await syncSeries(series, skipDownload: true),
        AlbumModel album => await syncAlbum(album, skipDownload: true),
        ArtistModel artist => await syncArtist(artist, skipDownload: true),
        PlaylistModel playlist => await syncPlaylist(playlist, skipDownload: true),
        _ => null,
      };

  Future<void> addSyncItem(BuildContext? context, ItemBaseModel item) async {
    try {
      if (context == null) return;

      if (saveDirectory == null) {
        final selectedDirectory =
            await pickFolderPath(dialogTitle: context.localized.syncSelectDownloadsFolder);
        // Cancelling the picker returns null, and `null?.isEmpty == true` is
        // false, so a cancelled pick fell straight through into the download
        // with no folder set. Every path then came out relative to whatever
        // the process's working directory happened to be - which is how a
        // finished download could no longer be found, let alone played.
        if (selectedDirectory == null || selectedDirectory.isEmpty) {
          if (context.mounted) {
            FladderSnack.show(context.localized.syncNoFolderSetup, context: context);
          }
          return;
        }
        // Awaited: on macOS this resolves a security bookmark first, so
        // without the await the download started before the path was set.
        await ref.read(clientSettingsProvider.notifier).setSyncPath(selectedDirectory);
        if (saveDirectory == null) {
          if (context.mounted) {
            FladderSnack.show(context.localized.syncNoFolderSetup, context: context);
          }
          return;
        }
      }

      TranscodeDownloadModel? transcodeModel;
      TranscodeMusicDownloadModel? musicTranscodeModel;

      if (ref.read(clientSettingsProvider.select((value) => value.askDownloadQuality))) {
        if (!context.mounted) return;
        final choice = await _askDownloadQuality(context, item);
        // Dismissing the dialog cancels the download rather than falling back
        // to whatever the saved defaults happen to be.
        if (choice == null) return;
        transcodeModel = choice.video;
        musicTranscodeModel = choice.music;
      }

      // The download runs as a foreground service with a notification; with
      // notifications refused it still runs, but invisibly, and whatever
      // happens to it happens where nobody can see.
      if (!kIsWeb && Platform.isAndroid) await NotificationService.requestPermission();

      if (context.mounted) {
        FladderSnack.show(context.localized.syncAddItemForSyncing(item.detailedName(context.localized) ?? "Unknown"),
            context: context);
      }
      final newSync = switch (item) {
        EpisodeModel episode =>
          await syncSeries(item.parentBaseModel, episode: episode, transcodeModel: transcodeModel),
        SeasonModel season => await syncSeries(item.parentBaseModel, season: season, transcodeModel: transcodeModel),
        SeriesModel series => await syncSeries(series, transcodeModel: transcodeModel),
        MovieModel movie => await syncMovie(movie, transcodeModel: transcodeModel),
        AudioModel audio => await syncAudio(audio, musicTranscodeModel: musicTranscodeModel),
        AlbumModel album => await syncAlbum(album, musicTranscodeModel: musicTranscodeModel),
        ArtistModel artist => await syncArtist(artist, musicTranscodeModel: musicTranscodeModel),
        PlaylistModel playlist => await syncPlaylist(playlist, musicTranscodeModel: musicTranscodeModel),
        _ => null
      };
      if (context.mounted) {
        FladderSnack.show(
            newSync != null
                ? context.localized.startedSyncingItem(item.detailedName(context.localized) ?? "Unknown")
                : context.localized.unableToSyncItem(item.detailedName(context.localized) ?? "Unknown"),
            context: context);
      }

      return;
    } catch (e) {
      log('Error adding sync item: ${e.toString()}');
      if (context?.mounted == true) {
        FladderSnack.show(context!.localized.somethingWentWrong, context: context);
      }
    }
  }

  /// Asks which quality to download at, and whether to stop asking.
  ///
  /// Returns null when the dialog is dismissed, which cancels the download.
  /// Ticking "always use these settings" saves the choice as the new default
  /// and clears [ClientSettingsModel.askDownloadQuality]; the toggle in
  /// Settings puts the question back.
  Future<DownloadQualityChoice?> _askDownloadQuality(
    BuildContext context,
    ItemBaseModel item,
  ) async {
    final isMusic = switch (item) {
      AudioModel _ || AlbumModel _ || ArtistModel _ || PlaylistModel _ => true,
      _ => false,
    };
    return _askQuality(context, isMusic: isMusic, scope: isMusic ? null : _downloadScope(item));
  }

  /// The quality for downloads started from the Downloads tab, where the
  /// files are already known: asked when the setting says to ask (priced for
  /// exactly these files), otherwise the saved defaults, which come back as
  /// nulls. Null when the dialog is dismissed, which cancels the download.
  Future<DownloadQualityChoice?> chooseQuality(BuildContext context, List<SyncedItem> files) async {
    if (!ref.read(clientSettingsProvider.select((value) => value.askDownloadQuality))) {
      return (video: null, music: null);
    }
    final isMusic = files.any((file) => file.itemModel is AudioModel);
    return _askQuality(context, isMusic: isMusic, scope: isMusic ? null : _scopeOfFiles(files));
  }

  /// What downloading [files] would take in, from what is already stored - no
  /// server round trip, unlike [_downloadScope].
  DownloadScope? _scopeOfFiles(List<SyncedItem> files) {
    if (files.isEmpty) return null;
    final runtime = files.fold(Duration.zero, (sum, file) => sum + (file.itemModel?.overview.runTime ?? Duration.zero));
    final bytes = files.fold<int>(0, (sum, file) => sum + (file.fileSize ?? 0));
    return DownloadScope(runtime: runtime, count: files.length, originalBytes: bytes > 0 ? bytes : null);
  }

  Future<DownloadQualityChoice?> _askQuality(
    BuildContext context, {
    required bool isMusic,
    FutureOr<DownloadScope?> scope,
  }) async {
    final settings = ref.read(clientSettingsProvider.notifier);

    TranscodeDownloadModel? video;
    TranscodeMusicDownloadModel? music;
    bool confirmed = false;
    bool always = false;

    if (isMusic) {
      await showTranscodeMusicSettingsPopup(
        context: context,
        current: ref.read(clientSettingsProvider.select((value) => value.transcodeMusicDownloadModel)),
        showAlwaysOption: true,
        onChanged: (value) {
          music = value;
          confirmed = true;
        },
        onAlways: (value) => always = value,
      );
    } else {
      await showTranscodeSettingsPopup(
        context: context,
        current: ref.read(clientSettingsProvider.select((value) => value.transcodeDownloadModel)),
        showAlwaysOption: true,
        scope: scope,
        onChanged: (value) {
          video = value;
          confirmed = true;
        },
        onAlways: (value) => always = value,
      );
    }

    if (!confirmed) return null;

    if (always) {
      settings.update((current) => current.copyWith(
            askDownloadQuality: false,
            transcodeDownloadModel: video ?? current.transcodeDownloadModel,
            transcodeMusicDownloadModel: music ?? current.transcodeMusicDownloadModel,
          ));
    }

    return (video: video, music: music);
  }

  /// What a download of [item] would take in: how long it all runs, how
  /// many files, and what the originals weigh - so the quality dialog can
  /// price each choice for this download rather than per hour. For a season
  /// or a show, the episodes not on the device yet. The dialog is open
  /// meanwhile, so a long show on a slow connection gets the time it takes.
  Future<DownloadScope?> _downloadScope(ItemBaseModel item) async {
    try {
      List<BaseItemDto> items;
      switch (item) {
        case SeasonModel _ || SeriesModel _:
          final response = await api
              .showsSeriesIdEpisodesGet(
                seriesId: item is SeasonModel ? item.showId : item.id,
                seasonId: item is SeasonModel ? item.id : null,
                isMissing: false,
                fields: [ItemFields.mediasources],
                enableImages: false,
                enableUserData: false,
              )
              .timeout(const Duration(seconds: 60));
          items = response.body?.items ?? const [];
        case MovieModel _ || EpisodeModel _:
          final response = await api.usersUserIdItemsItemIdGetBaseItem(itemId: item.id).timeout(const Duration(seconds: 60));
          items = [if (response.body != null) response.body!];
        default:
          return null;
      }
      final ids = {for (final dto in items) dto.id};
      final files = (await _db.getRows.get()).where((row) => row.path != null && ids.contains(row.id)).toList();
      final sizes = await fileSizesOf([for (final file in files) file.path!]);
      final here = {for (final (index, file) in files.indexed) if (sizes[index] != null) file.id};
      final missing = items.where((dto) => !here.contains(dto.id)).toList();
      if (missing.isEmpty) return null;
      final ticks = missing.fold<int>(0, (sum, dto) => sum + (dto.runTimeTicks ?? 0));
      final bytes = missing.fold<int>(0, (sum, dto) => sum + (dto.mediaSources?.firstOrNull?.size ?? 0));
      return DownloadScope(
        runtime: Duration(microseconds: ticks ~/ 10),
        count: missing.length,
        originalBytes: bytes > 0 ? bytes : null,
      );
    } catch (e) {
      log('Could not work out the download size: $e');
      return null;
    }
  }

  /// The downloads database, for the debug build's viewer on the downloads
  /// page.
  AppDatabase get debugDatabase => _db;

  void _markForDelete(Set<String> ids, bool marked) {
    state = state.copyWith(
      items: state.items.map((e) => ids.contains(e.id) ? e.copyWith(markedForDelete: marked) : e).toList(),
    );
  }

  static bool isMusicRoot(SyncedItem item) => switch (item.itemModel?.type) {
        FladderItemType.playlist || FladderItemType.musicAlbum || FladderItemType.musicArtist => true,
        _ => false,
      };

  /// Removes a download and everything under it.
  ///
  /// Order matters: the tasks stop first (so nothing writes into a folder that
  /// is going), then the folders go, and the rows go last. A removal that dies
  /// half way then leaves an entry that can be removed again, instead of files
  /// on disk that nothing knows about.
  Future<bool> removeSync(BuildContext context, SyncedItem? item) async {
    if (item == null) return false;
    // Music is shared between albums, artists and playlists; see removeMusic.
    if (isMusicRoot(item)) return removeMusic(context, item, MusicRemovalMode.everything);
    final activity = ref.read(itemActivityProvider.notifier);
    if (!activity.begin(item.id, ItemActivityKind.deleting) || !_deleting.add(item.id)) return false;

    final ids = {item.id};
    try {
      final nestedChildren = await getNestedChildren(item);
      final everything = [...nestedChildren, item];
      ids.addAll(everything.map((e) => e.id));
      _deleting.addAll(ids);
      _markForDelete({item.id}, true);

      await _standDown(ids);
      for (final element in everything) {
        await ref.read(backgroundDownloaderProvider).cancelTaskWithId(element.id);
        await ref.read(backgroundDownloaderProvider.notifier).forget(element.id);
      }

      for (final element in nestedChildren) {
        if (await element.directory.exists()) {
          await element.directory.delete(recursive: true);
        }
      }
      if (await item.directory.exists()) {
        await item.directory.delete(recursive: true);
      }

      await _db.deleteAllItems(everything);

      return true;
    } catch (e) {
      log('Error deleting synced item ${e.toString()}');
      _markForDelete({item.id}, false);
      if (context.mounted) FladderSnack.show(context.localized.syncRemoveUnableToDeleteItem, context: context);
      return false;
    } finally {
      _deleting.removeAll(ids);
      activity.end(item.id);
    }
  }

  /// What removing [root] (a playlist, album or artist) would do to its
  /// tracks in [mode], for the dialog to describe before anything happens.
  Future<MusicRemovalPlan> planMusicRemovalFor(SyncedItem root, MusicRemovalMode mode) async {
    // Which of the downloads are playlists is in their files.
    await _db.decodeAhead();
    final tracks = (await getNestedChildren(root)).where((child) => child.itemModel is AudioModel).toList();
    final isPlaylist = root.itemModel?.type == FladderItemType.playlist;

    final playlists = <String, Set<String>>{};
    for (final row in await _db.getAllItems.get()) {
      if (row.itemModel?.type != FladderItemType.playlist) continue;
      playlists[row.id] = (await row.getPlaylistChildIdsAsync()).toSet();
    }

    final albumOf = <String, String?>{for (final track in tracks) track.id: track.parentId};
    final tracksOfAlbum = <String, Set<String>>{};
    if (isPlaylist) {
      for (final albumId in albumOf.values.nonNulls.toSet()) {
        tracksOfAlbum[albumId] =
            (await getChildren(albumId)).where((row) => row.itemModel is AudioModel).map((row) => row.id).toSet();
      }
    }

    return planMusicRemoval(
      scope: isPlaylist ? MusicRemovalScope.playlist : MusicRemovalScope.library,
      mode: mode,
      tracks: tracks.map((track) => track.id).toSet(),
      playlists: playlists,
      removedPlaylistId: isPlaylist ? root.id : null,
      albumOf: albumOf,
      tracksOfAlbum: tracksOfAlbum,
    );
  }

  /// The names of the playlists with these ids, for a dialog.
  Future<List<String>> playlistNames(Iterable<String> ids) async {
    final names = <String>[];
    for (final id in ids) {
      final name = (await getSyncedItem(id))?.itemModel?.name;
      if (name != null && name.isNotEmpty) names.add(name);
    }
    return names;
  }

  /// Removes a downloaded playlist, album or artist, with [mode] deciding what
  /// happens to the tracks something else still uses.
  ///
  /// Tracks that stay keep their album and artist rows (a track is a row under
  /// them), and an album or artist that ends up with no tracks goes with the
  /// rest.
  Future<bool> removeMusic(BuildContext context, SyncedItem root, MusicRemovalMode mode) async {
    final activity = ref.read(itemActivityProvider.notifier);
    if (!activity.begin(root.id, ItemActivityKind.deleting) || !_deleting.add(root.id)) return false;

    var tracks = <SyncedItem>[];
    try {
      final plan = await planMusicRemovalFor(root, mode);
      tracks = (await getNestedChildren(root))
          .where((child) => child.itemModel is AudioModel && plan.remove.contains(child.id))
          .toList();
      _deleting.addAll(tracks.map((track) => track.id));
      _markForDelete({root.id}, true);

      for (final track in tracks) {
        await _deleteSyncedItemAndFiles(track);
      }

      if (root.itemModel?.type == FladderItemType.playlist) {
        await _deleteSyncedItemAndFiles(root);
      } else {
        await _cleanupOrphanedMusicParents(tracks);
        // An album or artist that never had tracks of its own is not reached
        // from a track.
        final remaining = await getSyncedItem(root.id);
        if (remaining != null && !await _hasSyncedAudioDescendants(remaining.id)) {
          await _deleteSyncedItemAndFiles(remaining);
        }
      }

      return true;
    } catch (e) {
      log('Error deleting synced music ${e.toString()}');
      _markForDelete({root.id}, false);
      if (context.mounted) FladderSnack.show(context.localized.syncRemoveUnableToDeleteItem, context: context);
      return false;
    } finally {
      _deleting.remove(root.id);
      _deleting.removeAll(tracks.map((track) => track.id));
      activity.end(root.id);
    }
  }

  /// Has nothing of the app's own write into the folders of [ids] any more:
  /// Windows does not delete a folder with a file open in it, and a download
  /// waiting its turn would bring the folder back.
  Future<void> _standDown(Iterable<String> ids) async {
    ids.forEach(_toStart.remove);
    ids.forEach(_unfinishedLists.remove);
    await Future.wait([_extras.drop(ids), _artwork.drop(ids)]);
    ids.forEach(_artworkToWrite.remove);
  }

  /// Stops what is still running for [item], deletes its folder, and only then
  /// its row - see [removeSync].
  Future<void> _deleteSyncedItemAndFiles(SyncedItem item) async {
    await _standDown([item.id]);
    await ref.read(backgroundDownloaderProvider).cancelTaskWithId(item.id);
    await ref.read(backgroundDownloaderProvider.notifier).forget(item.id);
    if (await item.directory.exists()) {
      await item.directory.delete(recursive: true);
    }
    await _db.deleteAllItems([item]);
  }

  Future<bool> _hasSyncedAudioDescendants(String parentId) async {
    final queue = <SyncedItem>[...await getChildren(parentId)];

    while (queue.isNotEmpty) {
      final current = queue.removeLast();
      if (current.itemModel is AudioModel) return true;
      queue.addAll(await getChildren(current.id));
    }

    return false;
  }

  Future<void> _cleanupOrphanedMusicParents(Iterable<SyncedItem> removedTracks) async {
    final candidateAlbumIds = <String>{};
    final candidateArtistIds = <String>{};

    for (final removedTrack in removedTracks) {
      final parentId = removedTrack.parentId;
      if (parentId == null) continue;

      final parent = await getSyncedItem(parentId);
      if (parent == null) continue;

      switch (parent.itemModel?.type) {
        case FladderItemType.musicAlbum:
          candidateAlbumIds.add(parent.id);
          if (parent.parentId != null) {
            candidateArtistIds.add(parent.parentId!);
          }
          break;
        case FladderItemType.musicArtist:
          candidateArtistIds.add(parent.id);
          break;
        default:
          break;
      }
    }

    for (final albumId in candidateAlbumIds) {
      final album = await getSyncedItem(albumId);
      if (album == null || album.itemModel?.type != FladderItemType.musicAlbum) continue;

      final hasTracks = await _hasSyncedAudioDescendants(album.id);
      if (hasTracks) continue;

      if (album.parentId != null) {
        candidateArtistIds.add(album.parentId!);
      }

      await _deleteSyncedItemAndFiles(album);
    }

    for (final artistId in candidateArtistIds) {
      final artist = await getSyncedItem(artistId);
      if (artist == null || artist.itemModel?.type != FladderItemType.musicArtist) continue;

      final hasTracks = await _hasSyncedAudioDescendants(artist.id);
      if (hasTracks) continue;

      await _deleteSyncedItemAndFiles(artist);
    }
  }

  /// Keeps the watched state in [item], and tells the server.
  ///
  /// Written down first: a server that does not answer takes its time to fail,
  /// and with the app closed in that time where the film was left was lost.
  Future<void> updateItem(SyncedItem item) async {
    if (item.userData == null) return;
    final offline = ref.read(connectivityStatusProvider) == ConnectionState.offline;
    await _db.updateUserData(item, quietly: !offline);
    // [updateSyncStates] sends it once there is a connection.
    if (offline || !mounted) return;
    try {
      await ref.read(jellyApiProvider).userItemsItemIdUserDataPost(itemId: item.id, body: item.userData);
    } catch (e) {
      log('Error updating item: ${item.id}');
      if (mounted) _db.markTablesUpdated({_db.databaseItems});
      return;
    }
    if (mounted) await _db.markSent(item);
  }

  Future<void> syncSyncedItem(
    BuildContext context,
    SyncedItem syncedItem, {
    TranscodeDownloadModel? transcodeModel,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    final model = syncedItem.itemModel;

    switch (model) {
      case AudioModel audio:
        await syncAudio(audio, musicTranscodeModel: musicTranscodeModel);
        return;
      case AlbumModel album:
        await syncAlbum(album, musicTranscodeModel: musicTranscodeModel);
        return;
      case ArtistModel artist:
        await syncArtist(artist, musicTranscodeModel: musicTranscodeModel);
        return;
      default:
        await syncFile(
          syncedItem,
          false,
          transcodeModel: transcodeModel,
          musicTranscodeModel: musicTranscodeModel,
        );
        return;
    }
  }

  Future<SyncedItem> deleteFullSyncFiles(SyncedItem syncedItem, DownloadTask? task) async {
    final deleted = await _deleteFiles(syncedItem);
    cleanupTemporaryFiles();
    refresh();
    return deleted;
  }

  /// Takes one item's files off the device. After the last of them the caller
  /// cleans up and refreshes, once.
  Future<SyncedItem> _deleteFiles(SyncedItem syncedItem) async {
    // Only the file: the row stays, for a track as for an episode, so the
    // entry can be downloaded again and the album and playlists that list it
    // still do. Removing the item itself is removeSync / removeMusic.
    //
    // The task stops before the file goes: one finishing in between wrote it
    // straight back.
    _toStart.remove(syncedItem.id);
    await _extras.drop([syncedItem.id]);
    await ref.read(backgroundDownloaderProvider).cancelTaskWithId(syncedItem.id);
    await ref.read(backgroundDownloaderProvider.notifier).forget(syncedItem.id);

    await syncedItem.deleteDatFiles(ref);

    // The server is not told: what was watched stays watched, and with no
    // server to answer each file used to wait for the one before it to give
    // up. A change it has not heard of yet is marked on the row and goes with
    // [updateSyncStates].
    syncedItem = syncedItem.copyWith(
      transcodeDownloadModel: null,
      fTrickPlayModel: null,
      fChapters: [],
    );
    await _db.updateDownload(syncedItem);

    ref.read(downloadTasksProvider(syncedItem.id).notifier).update((state) => DownloadStream.empty());
    return syncedItem;
  }

  /// Takes those of [files] that are on the device off it, one after the
  /// other.
  Future<int> _deleteFilesOf(Iterable<SyncedItem> files) async {
    int removed = 0;
    try {
      for (final file in files) {
        if (!file.videoFile.existsSync()) continue;
        await _deleteFiles(file);
        removed++;
      }
    } finally {
      cleanupTemporaryFiles();
      refresh();
    }
    return removed;
  }

  /// Starts a failed or stuck download over, with a fresh address: the one
  /// the task was made with carries a session and, for a transcode, a job on
  /// the server that may both be long gone.
  Future<bool> retryDownload(String itemId) async {
    final syncedItem = await getSyncedItem(itemId);
    await ref.read(backgroundDownloaderProvider).cancelTaskWithId(itemId);
    await ref.read(backgroundDownloaderProvider.notifier).forget(itemId);
    if (syncedItem == null) return false;
    return await syncFile(syncedItem, false) ?? false;
  }

  Future<void> retryAllFailed() async {
    final failed = ref.read(downloadQueueProvider).values.where((stream) => stream.needsRetry).map((e) => e.id).toList();
    for (final id in failed) {
      await retryDownload(id);
    }
  }

  Future<void> pauseTask(DownloadStream stream) async {
    ref.read(downloadHoldProvider).leaveTo([stream.id]);
    final task = stream.task;
    if (task != null && stream.canPause) await ref.read(backgroundDownloaderProvider).pause(task);
  }

  Future<void> resumeTask(DownloadStream stream) async {
    await ref.read(downloadHoldProvider).leaveTo([stream.id], start: true);
    final task = stream.task;
    if (task != null) await ref.read(backgroundDownloaderProvider).resume(task);
  }

  /// Pauses everything that can be picked up again - or, with [ids], only
  /// those.
  Future<void> pauseAll({Set<String>? ids}) async {
    ref.read(downloadHoldProvider).leaveTo(ids ?? ref.read(downloadQueueProvider).keys);
    final downloader = ref.read(backgroundDownloaderProvider);
    for (final stream in ref.read(downloadQueueProvider).values) {
      final task = stream.task;
      if (task == null || (ids != null && !ids.contains(stream.id))) continue;
      // Only what can be picked up again: a transcode paused is a transcode
      // thrown away.
      if (stream.canPause) await downloader.pause(task);
    }
  }

  Future<void> resumeAll({Set<String>? ids}) async {
    await ref.read(downloadHoldProvider).leaveTo(ids ?? ref.read(downloadQueueProvider).keys, start: true);
    final downloader = ref.read(backgroundDownloaderProvider);
    for (final stream in ref.read(downloadQueueProvider).values) {
      final task = stream.task;
      if (task == null || stream.status != TaskStatus.paused) continue;
      if (ids != null && !ids.contains(stream.id)) continue;
      await downloader.resume(task);
    }
  }

  /// Stops a download and forgets it, leaving the item as not downloaded.
  Future<void> cancelDownload(String itemId) async {
    _toStart.remove(itemId);
    await _extras.drop([itemId]);
    await ref.read(backgroundDownloaderProvider).cancelTaskWithId(itemId);
    await ref.read(backgroundDownloaderProvider.notifier).forget(itemId);
    // Without the video there is nothing for its extras to come with.
    final extras = (await getSyncedItem(itemId))?.extrasFile;
    if (extras != null && await extras.exists()) await extras.delete();
    cleanupTemporaryFiles();
  }

  /// Deletes the files of every watched episode under [root], keeping the
  /// ones still to watch. The rows stay, so the show still lists them.
  Future<int> deleteWatched(SyncedItem root) async =>
      _deleteFilesOf((await getNestedChildren(root)).where((child) => child.userData?.played == true));

  /// Downloads whatever under [root] is not on the device yet.
  Future<int> downloadRemaining(
    SyncedItem root, {
    TranscodeDownloadModel? transcodeModel,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async =>
      downloadFiles(
        await getNestedChildren(root),
        transcodeModel: transcodeModel,
        musicTranscodeModel: musicTranscodeModel,
      );

  /// Downloads those of [files] that are not on the device and not already on
  /// their way; null models mean the saved defaults.
  Future<int> downloadFiles(
    Iterable<SyncedItem> files, {
    TranscodeDownloadModel? transcodeModel,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    int started = 0;
    for (final file in files) {
      if (!file.hasVideoFile || file.videoFile.existsSync()) continue;
      if (ref.read(downloadTasksProvider(file.id)).isPending) continue;
      _startSoon(file, transcodeModel: transcodeModel, musicTranscodeModel: musicTranscodeModel);
      started++;
    }
    return started;
  }

  /// Takes those of [files] that are on the device off it. The rows stay.
  Future<int> deleteFilesOnDevice(Iterable<SyncedItem> files) => _deleteFilesOf(files);

  /// Stops what is still coming down for [ids]; the files stay not downloaded.
  Future<void> stopFiles(Iterable<String> ids) async {
    ids.forEach(_toStart.remove);
    for (final id in ids) {
      if (ref.read(downloadTasksProvider(id)).isPending) await cancelDownload(id);
    }
  }

  /// Starts the download of [item] when it is its turn. Each start asks the
  /// server for the file's address, which it works out per file, so a whole
  /// show or an artist's every track is not asked for at once.
  void _startSoon(
    SyncedItem item, {
    TranscodeDownloadModel? transcodeModel,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) {
    _toStart[item.id] =
        () => syncFile(item, false, transcodeModel: transcodeModel, musicTranscodeModel: musicTranscodeModel);
    _startNext();
  }

  void _startNext() {
    while (mounted && _starting < 4 && _toStart.isNotEmpty) {
      final id = _toStart.keys.first;
      final start = _toStart.remove(id)!;
      _starting++;
      start()
          .then<void>((_) {}, onError: (Object e) => log('Could not start the download of $id: $e'))
          .whenComplete(() {
        _starting--;
        _startNext();
      });
    }
  }

  /// Starts the download of one file: asks the server for its address, writes
  /// down what is known of it, and hands the video to the downloader. What
  /// comes with it - subtitles, trick play, chapter pictures - follows
  /// alongside (see [_fetchExtras]); it used to go first, which held a film
  /// back for minutes.
  Future<bool?> syncFile(
    SyncedItem syncItem,
    bool skipDownload, {
    TranscodeDownloadModel? transcodeModel,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    cleanupTemporaryFiles();

    if (isBeingRemoved(syncItem.id)) return null;

    if (!skipDownload && syncItem.videoFile.existsSync()) {
      return true;
    }

    final globalTranscodeModel = ref.read(clientSettingsProvider.select((value) => value.transcodeDownloadModel));
    final globalMusicTranscodeModel =
        ref.read(clientSettingsProvider.select((value) => value.transcodeMusicDownloadModel));

    final effectiveTranscodeModel = transcodeModel ?? globalTranscodeModel;
    final effectiveMusicTranscodeModel = musicTranscodeModel ?? globalMusicTranscodeModel;

    final userId = ref.read(userProvider)?.id;
    final item = syncItem.createItemModel(ref);
    if (item == null) return null;
    final isAudioItem = item is AudioModel;
    final streamModel = item.streamModel;
    final transcodeEnabled = isAudioItem ? effectiveMusicTranscodeModel.enabled : effectiveTranscodeModel.enabled;
    final maxBitrate =
        isAudioItem ? effectiveMusicTranscodeModel.maxBitrate.bitRate : effectiveTranscodeModel.maxBitrate.bitRate;
    final deviceProfile = isAudioItem
        ? (effectiveMusicTranscodeModel.enabled
            ? effectiveMusicTranscodeModel.deviceProfile
            : await loadVideoProfile(ref))
        : (effectiveTranscodeModel.enabled ? effectiveTranscodeModel.deviceProfile : await loadVideoProfile(ref));

    final playbackResponse = await FladderSnack.showResponse(
      api
          .itemsItemIdPlaybackInfoPost(
            itemId: syncItem.id,
            body: PlaybackInfoDto(
              userId: userId,
              enableDirectPlay: !transcodeEnabled,
              enableDirectStream: !transcodeEnabled,
              enableTranscoding: true,
              autoOpenLiveStream: true,
              maxStreamingBitrate: transcodeEnabled ? maxBitrate : null,
              deviceProfile: deviceProfile,
              mediaSourceId: streamModel?.currentVersionStream?.id,
              audioStreamIndex: streamModel?.defaultAudioStreamIndex,
              subtitleStreamIndex: streamModel?.defaultSubStreamIndex,
            ),
          )
          .apiResult,
    );

    final playbackData = playbackResponse.data;
    if (playbackData == null) {
      log('No playback info received for item ${syncItem.id}');
      return null;
    }

    // The playback request above is a round trip; the item may have been
    // removed while it was out, and this is where its folder and row would
    // come back.
    if (isBeingRemoved(syncItem.id)) return null;

    final requestedSourceId = streamModel?.currentVersionStream?.id;
    final user = ref.read(userProvider);
    if (user == null || user.id != userId) return null;

    final mediaSource = playbackData.mediaSources.sourceFor(requestedSourceId);

    final String downloadUrl;
    if ((mediaSource?.supportsDirectStream ?? false) || (mediaSource?.supportsDirectPlay ?? false)) {
      final directOptions = {
        'Static': 'true',
        'mediaSourceId': mediaSource!.id,
        ...authQueryParameters(user.credentials.token),
      };
      downloadUrl = buildServerUrl(
        ref,
        pathSegments: [isAudioItem ? 'Audio' : 'Videos', mediaSource.id!, 'stream'],
        queryParameters: directOptions,
      );
      log('Using direct stream URL: $downloadUrl');
    } else if (mediaSource != null &&
        (mediaSource.supportsTranscoding ?? false) &&
        mediaSource.transcodingUrl != null) {
      downloadUrl = buildServerUrl(ref, relativeUrl: mediaSource.transcodingUrl);
      log('Using transcode URL: $downloadUrl');
    } else {
      log('No supported playback method found');
      return null;
    }

    // Again as it is now: removed meanwhile, it must not come back.
    final row = await getSyncedItem(syncItem.id);
    if (row == null || isBeingRemoved(syncItem.id)) return null;
    // An earlier try's extras, which would write over what follows.
    await _extras.drop([syncItem.id]);

    final stream = VideoStream.fromPlayBackInfo(playbackData, ref, mediaSourceId: requestedSourceId);
    final subtitles = isAudioItem ? <SubStreamModel>[] : [...?stream?.mediaStreamsModel?.subStreams];

    // The subtitles and chapter pictures with the server's address, until they
    // are in; [_fetchExtras] knows what is still to come by that.
    syncItem = row.copyWith(
      fChapters: item.overview.chapters ?? [],
      subtitles: subtitles,
      videoFileName: transcodeEnabled
          ? row.videoFileName?.replaceAll(
              path.extension(row.videoFileName ?? ""),
              isAudioItem
                  ? effectiveMusicTranscodeModel.container.extension
                  : effectiveTranscodeModel.container.extension,
            )
          : row.videoFileName,
      fTrickPlayModel: null,
      mediaSegments: null,
      transcodeDownloadModel: isAudioItem ? null : effectiveTranscodeModel,
    );

    await Directory(syncItem.directory.path).create(recursive: true);
    if (isAudioItem) {
      await writeMusicOverlayFile(syncItem, effectiveMusicTranscodeModel);
    } else {
      await writeOverlayFile(syncItem, effectiveTranscodeModel, subtitles);
    }
    if (!skipDownload) await syncItem.extrasFile.writeAsString(jsonEncode({'refusals': 0}));
    if (isBeingRemoved(syncItem.id)) return null;
    await _db.updateDownload(syncItem);

    final currentTask = ref.read(downloadTasksProvider(syncItem.id));
    try {
      if (currentTask.task != null) {
        await ref.read(backgroundDownloaderProvider).cancelTaskWithId(currentTask.id);
      }
      if (!skipDownload) {
        final curlHeaders = {
          ...user.credentials.header(ref),
          if (transcodeEnabled)
            ...(isAudioItem
                ? effectiveMusicTranscodeModel.curlHeaders(item.overview.runTime ?? Duration.zero, item: item)
                : effectiveTranscodeModel.curlHeaders(item.overview.runTime ?? Duration.zero, item: item)),
        };

        final downloadTask = DownloadTask(
          taskId: syncItem.id,
          url: downloadUrl,
          directory: syncItem.directory.path,
          filename: syncItem.videoFileName,
          updates: Updates.statusAndProgress,
          baseDirectory: BaseDirectory.root,
          headers: curlHeaders,
          requiresWiFi: ref.read(clientSettingsProvider.select((value) => value.requireWifi)),
          retries: 3,
          allowPause: true,
        );

        ref.read(activeDownloadTasksProvider.notifier).update((state) {
          final existingTasks = state.where((element) => element.taskId != downloadTask.taskId).toList();
          return [...existingTasks, downloadTask];
        });

        final defaultDownloadStream = DownloadStream(id: syncItem.id, task: downloadTask, status: TaskStatus.enqueued);
        ref.read(downloadTasksProvider(syncItem.id).notifier).update((state) => defaultDownloadStream);
        final enqueued = await ref.read(backgroundDownloaderProvider).enqueue(downloadTask);
        if (enqueued) {
          _extras.add([syncItem.id]);
        } else if (await syncItem.extrasFile.exists()) {
          await syncItem.extrasFile.delete();
        }
        return enqueued;
      }
    } catch (e) {
      log(e.toString());
      return null;
    }

    return null;
  }

  Future<void> removeAllSyncedData() async {
    _toStart.clear();
    _unfinishedLists.clear();
    await Future.wait([_extras.clear(), _artwork.clear()]);
    _artworkToWrite.clear();
    if (await mainDirectory.exists()) {
      await mainDirectory.delete(recursive: true);
    }
    await _db.clearDatabase();
    state = state.copyWith(items: []);
  }

  Future<void> updatePlaybackPosition({String? itemId, required Duration position}) async {
    if (itemId == null) return;

    final syncedItem = await _db.getItem(itemId).getSingleOrNull();
    if (syncedItem == null) return;

    final item = syncedItem.itemModel;
    if (item == null) return;

    final progress = position.inMilliseconds / (item.overview.runTime?.inMilliseconds ?? 0) * 100;

    final updatedItem = syncedItem.copyWith(
      userData: syncedItem.userData?.copyWith(
        playbackPositionTicks: position.toRuntimeTicks,
        progress: progress,
        played: UserData.isPlayed(position, item.overview.runTime ?? Duration.zero),
      ),
    );
    await _db.insertItem(updatedItem);
  }

  Future<void> updatePlayedItem(String? itemId,
      {DateTime? datePlayed, required bool played, bool responseSuccessful = false}) async {
    if (itemId == null) return;

    final syncedItem = _db.getItem(itemId).getSingleOrNull();
    syncedItem.then((item) async {
      if (item == null) return;
      final updatedUserData = item.userData?.copyWith(
        played: played,
        playbackPositionTicks: 0,
        progress: 0.0,
        lastPlayed: datePlayed ?? DateTime.now().toUtc(),
      );
      // A mark that was waiting already keeps waiting: this answer was not
      // about that one.
      SyncedItem updatedItem =
          item.copyWith(userData: updatedUserData, unSyncedData: item.unSyncedData || !responseSuccessful);

      List<SyncedItem> children = [];
      final shouldUpdateChildren = {FladderItemType.series, FladderItemType.season}.contains(item.itemModel?.type);
      if (shouldUpdateChildren) {
        // Update child items with the same played status, jellyfin server does this was well
        // when marking a series or season as played. Not with what
        // [updateSyncStates] sends, which is about the one item: every
        // episode goes by itself then.
        children = (await getNestedChildren(item))
            .map((e) => e.copyWith(
                  userData: e.userData?.copyWith(
                    played: played,
                    playbackPositionTicks: 0,
                    progress: 0.0,
                  ),
                  unSyncedData: e.unSyncedData || !responseSuccessful,
                ))
            .toList();
      }
      await _db.insertMultipleEntries([updatedItem, ...children]);
    });
  }

  Future<void> updateFavoriteItem(String? itemId, {required bool isFavorite, bool responseSuccessful = false}) async {
    if (itemId == null) return;

    final syncedItem = _db.getItem(itemId).getSingleOrNull();
    syncedItem.then((item) async {
      if (item == null) return;
      final updatedUserData = item.userData?.copyWith(isFavourite: isFavorite);
      final updatedItem =
          item.copyWith(userData: updatedUserData, unSyncedData: item.unSyncedData || !responseSuccessful);
      await _db.insertItem(updatedItem);
    });
  }

  Future<FetchOutcome> _saveSyncedLyrics(SyncedItem syncItem) async {
    try {
      // Not through the service, which answers "none" without a connection.
      final response = await api.api.audioItemIdLyricsGet(itemId: syncItem.id);
      final outcome = FetchOutcome.ofStatus(response.statusCode);
      final lyrics = response.body;
      if (outcome == FetchOutcome.saved && lyrics != null) {
        await syncItem.lyricsFile.writeAsString(jsonEncode(lyrics.toJson()));
        return outcome;
      }
      if (outcome == FetchOutcome.saved || outcome == FetchOutcome.absent) {
        if (await syncItem.lyricsFile.exists()) await syncItem.lyricsFile.delete();
        return FetchOutcome.absent;
      }
      return outcome;
    } catch (e) {
      log('Error saving lyrics for item ${syncItem.id}: ${e.toString()}');
      return FetchOutcome.unreachable;
    }
  }
}

extension SyncNotifierHelpers on SyncNotifier {
  /// The row for an item the server described: the one there is, or a new one,
  /// which [_addRows] writes. Its pictures still have the server's address and
  /// come in afterwards, so a long show does not hold up the episode asked
  /// for.
  Future<SyncedItem> createSyncItem(BaseItemDto response, {SyncedItem? parent}) async {
    final ItemBaseModel item = ItemBaseModel.fromBaseDto(response, ref);

    final existingSyncedItem = await getSyncedItem(item.id);

    if (existingSyncedItem != null) return existingSyncedItem;

    SyncedItem syncItem = await _syncItemData(parent, item, response);

    return syncItem.copyWith(
      fileSize: response.mediaSources?.firstOrNull?.size ?? 0,
      syncing: false,
      videoFileName: response.path?.universalBasename ?? "",
    );
  }

  Future<SyncedItem> _syncItemData(
    SyncedItem? parent,
    ItemBaseModel item,
    BaseItemDto response, {
    bool picturesNow = false,
  }) async {
    final Directory? parentDirectory = parent?.directory;

    // Never join onto "": that yields a bare item id, which is a path relative
    // to the process's working directory. Downloads landed there, and every
    // later read of them - data.json, the video file - resolved against
    // whatever directory the app happened to be launched from.
    final String? basePath = (parentDirectory ?? saveDirectory)?.path;
    if (basePath == null || basePath.isEmpty) {
      throw StateError('No downloads folder configured; refusing to sync ${item.id} to a relative path');
    }

    final directory = Directory(path.joinAll([basePath, item.id]));

    await directory.create(recursive: true);

    File dataFile = File(path.joinAll([directory.path, 'data.json']));
    await dataFile.writeWhole(jsonEncode(response.toJson()));
    final imageData = item is AudioModel
        ? _audioImageDataFromParent(parent: parent, directory: directory)
        : picturesNow
            ? await saveImageData(item.images, directory)
            : _onlyRealPictures(item.images);

    SyncedItem syncItem = SyncedItem(
      syncing: true,
      id: item.id,
      parentId: parent?.id,
      sortName: response.sortName,
      fImages: imageData,
      userId: ref.read(userProvider)?.id ?? "",
      path: directory.path,
      userData: item.userData,
    );
    return syncItem;
  }

  static ImagesData? _onlyRealPictures(ImagesData? images) {
    ImageData? real(ImageData? image) => image == null || image.path.isEmpty ? null : image;
    return images?.copyWith(
      primary: () => real(images.primary),
      thumb: () => real(images.thumb),
      logo: () => real(images.logo),
      backDrop: () => images.backDrop?.map(real).nonNulls.toList(),
    );
  }

  ImagesData? _audioImageDataFromParent({required SyncedItem? parent, required Directory directory}) {
    final parentImages = parent?.fImages;
    final parentDirectory = parent?.directory;

    if (parentImages == null || parentDirectory == null) return null;

    ImageData? rebasePath(ImageData? image) {
      final imagePath = image?.path;
      if (image == null || imagePath == null || imagePath.isEmpty) return null;
      // The album's own is still to come, and is handed down then.
      if (SyncNotifier._isOnServer(image)) return image;
      return SyncNotifier._picturesFrom(parentDirectory, directory, image);
    }

    return parentImages.copyWith(
      primary: () => rebasePath(parentImages.primary),
      thumb: () => rebasePath(parentImages.thumb),
      logo: () => rebasePath(parentImages.logo),
      backDrop: () => (parentImages.backDrop ?? []).map((image) => rebasePath(image)).whereType<ImageData>().toList(),
    );
  }

  /// Writes the rows of [items] that have none yet, and has their pictures
  /// fetched. What is being removed is left out: it must not come back.
  Future<void> _addRows(Iterable<SyncedItem> items) async {
    final rows = items.where((item) => !isBeingRemoved(item.id)).toList();
    await _db.insertNew(rows);
    _artwork.add([
      for (final row in rows)
        if (SyncNotifier._missesPictures(row.fImages)) row.id,
    ]);
  }

  /// The row of [id]: the one there is, without asking the server again, or a
  /// new one. Null when the server does not give it.
  Future<SyncedItem?> _rowFor(String id, {SyncedItem? parent}) async {
    final stored = await getSyncedItem(id);
    if (stored != null) return stored;
    final dto = (await api.usersUserIdItemsItemIdGetBaseItem(itemId: id)).body;
    if (dto == null) return null;
    final row = await createSyncItem(dto, parent: parent);
    await _addRows([row]);
    return row;
  }

  /// An album is stored under its artist; its parent is only the folder it
  /// sits in.
  Future<SyncedItem?> _albumRowFor(String id, {SyncedItem? artist}) async {
    final stored = await getSyncedItem(id);
    if (stored != null) return stored;
    final dto = (await api.usersUserIdItemsItemIdGetBaseItem(itemId: id)).body;
    if (dto == null) return null;
    final artistId = dto.albumArtistId;
    final parent = artist ?? (artistId != null ? await _rowFor(artistId) : null);
    final row = await createSyncItem(dto, parent: parent);
    await _addRows([row]);
    return row;
  }

  /// All the server knows of each of [ids], fifty to a request, in their order.
  /// One it leaves out of the answer is asked for by itself.
  Future<List<BaseItemDto>> _detailsOf(List<String> ids) async {
    final found = <String, BaseItemDto>{};
    var answered = true;
    for (final some in ids.slices(50)) {
      try {
        final response = await api.api.usersUserIdItemsGet(
          userId: ref.read(userProvider)?.id,
          ids: some,
          fields: _everyField,
          enableUserData: true,
        );
        for (final dto in response.bodyOrThrow.items ?? const <BaseItemDto>[]) {
          if (dto.id case final id?) found[id] = dto;
        }
      } catch (e) {
        answered = false;
        log('Could not read ${some.length} items at once: $e');
      }
    }
    for (final id in ids) {
      if (found.containsKey(id)) continue;
      final dto = (await api.usersUserIdItemsItemIdGetBaseItem(itemId: id)).body;
      if (dto != null) {
        found[id] = dto;
      } else if (!answered) {
        // Neither way: the server is away, and every one more is a wait.
        break;
      }
    }
    return [for (final id in ids) ?found[id]];
  }

  /// The rows of the tracks [ids], under [album] or each under its own. Gives
  /// how many could not be read, for the caller to say so: a track left out
  /// without a word is one that is missed on the plane.
  Future<int> _addTracks(
    List<String> ids, {
    SyncedItem? album,
    required void Function(SyncedItem track) onTrack,
  }) async {
    final tracks = <String, SyncedItem>{};
    for (final id in ids) {
      if (await getSyncedItem(id) case final stored?) tracks[id] = stored;
    }
    final unknown = ids.whereNot(tracks.containsKey).toSet().toList();
    final details = await _detailsOf(unknown);
    // Removed while the server answered: its tracks must not come back.
    if (album != null && !await _stillStored(album)) return 0;
    for (final dto in details) {
      final albumId = dto.albumId;
      final parent = album ?? (albumId != null ? await _albumRowFor(albumId) : null);
      final row = await createSyncItem(dto, parent: parent);
      tracks[row.id] = row;
    }
    await _addRows(unknown.map((id) => tracks[id]).nonNulls);
    // Once each: a playlist may hold a song twice.
    for (final id in ids.toSet()) {
      if (tracks[id] case final track?) onTrack(track);
    }
    return ids.whereNot(tracks.containsKey).length;
  }

  static void _allRead(int missing) {
    if (missing > 0) throw StateError('$missing could not be read from the server');
  }

  /// Runs [list], which writes the rows under [root]. Until it is through a
  /// file next to the row says so, and the next launch or connection finishes
  /// the list (see [_finishLists]).
  Future<void> _listing(SyncedItem root, Future<void> Function() list) async {
    final first = _listingNow.add(root.id);
    try {
      await root.listingFile.writeAsString('{}');
      await list();
      // Cut short by a change of account: finished when this one is back.
      if (!await _stillStored(root)) return;
      _unfinishedLists.remove(root.id);
      if (await root.listingFile.exists()) await root.listingFile.delete();
    } catch (_) {
      _unfinishedLists.add(root.id);
      rethrow;
    } finally {
      if (first) _listingNow.remove(root.id);
    }
  }

  /// Whether [root] still has its row: a list that goes on behind a download
  /// stops when the show is removed, or the account is another.
  Future<bool> _stillStored(SyncedItem root) async =>
      mounted && !isBeingRemoved(root.id) && (await getSyncedItem(root.id))?.path == root.path;

  Future<SyncedItem?> syncMovie(
    ItemBaseModel item, {
    bool skipDownload = false,
    TranscodeDownloadModel? transcodeModel,
  }) async {
    final syncItem = await _rowFor(item.id);
    if (syncItem == null || !syncItem.directory.existsSync()) return null;

    if (!skipDownload) await syncFile(syncItem, false, transcodeModel: transcodeModel);

    return syncItem;
  }

  Future<SyncedItem?> syncAudio(
    AudioModel item, {
    bool skipDownload = false,
    SyncedItem? parent,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    SyncedItem? syncItem;
    await _addTracks([item.id], album: parent, onTrack: (track) => syncItem = track);

    final track = syncItem;
    if (track == null || !track.directory.existsSync()) return null;

    if (!skipDownload) await syncFile(track, false, musicTranscodeModel: musicTranscodeModel);

    return track;
  }

  /// Lists the tracks of [album] and starts the downloads of those not on the
  /// device. Gives how many could not be read.
  Future<int> _syncTracksOf(
    SyncedItem album, {
    required bool skipDownload,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    // Only which tracks there are: what is not known of them yet is asked for
    // in full.
    final response = await api.itemsGet(
      parentId: album.id,
      includeItemTypes: [BaseItemKind.audio],
      recursive: false,
    );
    return _addTracks(
      response.bodyOrThrow.items.map((track) => track.id).toList(),
      album: album,
      onTrack: (track) {
        if (!skipDownload && !track.videoFile.existsSync()) _startSoon(track, musicTranscodeModel: musicTranscodeModel);
      },
    );
  }

  Future<SyncedItem?> syncAlbum(
    AlbumModel item, {
    bool skipDownload = false,
    SyncedItem? parent,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    final albumItem = await _albumRowFor(item.id, artist: parent);
    if (albumItem == null || !albumItem.directory.existsSync()) return null;

    await _listing(
      albumItem,
      () async => _allRead(
        await _syncTracksOf(albumItem, skipDownload: skipDownload, musicTranscodeModel: musicTranscodeModel),
      ),
    );
    return albumItem;
  }

  Future<SyncedItem?> syncArtist(
    ArtistModel item, {
    bool skipDownload = false,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    final artistItem = await _rowFor(item.id);
    if (artistItem == null || !artistItem.directory.existsSync()) return null;

    await _listing(artistItem, () async {
      final response = await api.itemsGet(
        parentId: item.id,
        includeItemTypes: [BaseItemKind.musicalbum],
        recursive: false,
      );
      // Album by album, so the first songs start while the rest is listed.
      var missing = 0;
      for (final album in response.bodyOrThrow.items) {
        final albumItem = await _albumRowFor(album.id, artist: artistItem);
        if (!await _stillStored(artistItem)) return;
        missing += albumItem == null
            ? 1
            : await _syncTracksOf(albumItem, skipDownload: skipDownload, musicTranscodeModel: musicTranscodeModel);
      }
      _allRead(missing);
    });
    return artistItem;
  }

  Future<SyncedItem?> syncPlaylist(
    PlaylistModel item, {
    bool skipDownload = false,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    final playlistItem = await _rowFor(item.id);
    if (playlistItem == null || !playlistItem.directory.existsSync()) return null;

    await _listing(playlistItem, () async {
      final response = await api.playlistsPlaylistIdItemsGet(playlistId: item.id);
      final childIds = response.bodyOrThrow.items.whereType<AudioModel>().map((track) => track.id).toList();

      // Before the tracks: a playlist lists the ones of these that have a row,
      // and cut short it listed none.
      await writePlaylistChildrenOverlay(playlistItem, childIds);

      var missing = 0;
      for (final some in childIds.slices(50)) {
        if (!await _stillStored(playlistItem)) return;
        missing += await _addTracks(some, onTrack: (track) {
          if (!skipDownload && !track.videoFile.existsSync()) {
            _startSoon(track, musicTranscodeModel: musicTranscodeModel);
          }
        });
      }
      _allRead(missing);
    });
    return playlistItem;
  }

  /// Lists [item] with its seasons and episodes, and downloads the episode or
  /// the season asked for, or all of it.
  ///
  /// What was asked for goes first: its season is listed, its download starts,
  /// and this returns. The rest of a long show is listed behind it.
  Future<SyncedItem?> syncSeries(
    SeriesModel item, {
    SeasonModel? season,
    EpisodeModel? episode,
    TranscodeDownloadModel? transcodeModel,

    /// Only write the rows for what the server has: nothing is downloaded.
    bool skipDownload = false,
  }) async {
    final seriesItem = await _rowFor(item.id);
    if (seriesItem == null || !seriesItem.directory.existsSync()) return null;

    final wholeShow = skipDownload || (season == null && episode == null);
    var found = wholeShow;
    late final List<BaseItemDto> seasons;
    var listed = 0;

    // Season by season, until what was asked for is found - or to the end.
    Future<void> list({required bool toTheEnd}) async {
      while (listed < seasons.length && (toTheEnd || !found)) {
        if (!await _stillStored(seriesItem)) return;
        final next = seasons[listed];
        final episodes = await _addSeason(seriesItem, next);
        listed++;
        for (final row in episodes) {
          // A whole show asked for with neither a season nor an episode named
          // used to write every row and download nothing at all.
          final wanted = (episode == null && season == null) || episode?.id == row.id || next.id == season?.id;
          if (wanted && !skipDownload && !await row.videoFile.exists()) {
            _startSoon(row, transcodeModel: transcodeModel);
          }
        }
        if (next.id == season?.id || episodes.any((row) => row.id == episode?.id)) found = true;
      }
    }

    await seriesItem.listingFile.writeAsString('{}');
    try {
      // Not through the service: that answers with the rows there are when the
      // server cannot be reached, and the list would pass for complete.
      final response = await api.api.showsSeriesIdSeasonsGet(
        seriesId: item.id,
        isMissing: false,
        enableUserData: true,
        fields: _showFields,
      );
      final all = response.bodyOrThrow.items ?? const <BaseItemDto>[];
      bool isAskedFor(BaseItemDto dto) =>
          season != null ? dto.id == season.id : episode != null && dto.indexNumber == episode.season;
      seasons = [...all.where(isAskedFor), ...all.whereNot(isAskedFor)];
      if (!wholeShow) await list(toTheEnd: false);
    } catch (_) {
      _unfinishedLists.add(seriesItem.id);
      rethrow;
    }

    if (wholeShow) {
      await _listing(seriesItem, () => list(toTheEnd: true));
    } else if (_listingBehind.add(seriesItem.id)) {
      // One at a time per show: the one under way goes over every season too.
      unawaited(
        _listing(seriesItem, () => list(toTheEnd: true))
            .catchError((Object e) => log('Listing the rest of ${seriesItem.id} failed: $e'))
            .whenComplete(() => _listingBehind.remove(seriesItem.id)),
      );
    }

    return found ? seriesItem : null;
  }

  /// Writes the rows of one season and its episodes; gives the episodes.
  Future<List<SyncedItem>> _addSeason(SyncedItem seriesItem, BaseItemDto season) async {
    final syncedSeason = await createSyncItem(season, parent: seriesItem);
    final response = await api.api.showsSeriesIdEpisodesGet(
      userId: ref.read(userProvider)?.id,
      isMissing: false,
      enableUserData: true,
      fields: _showFields,
      seasonId: season.id,
      seriesId: seriesItem.id,
    );
    final episodes = response.bodyOrThrow.items?.where((ep) => ep.seasonId == season.id) ?? const <BaseItemDto>[];
    final rows = await Future.wait(episodes.map((ep) => createSyncItem(ep, parent: syncedSeason)));
    // Removed while the rows were being gathered: they must not come back.
    if (!await _stillStored(seriesItem)) return const [];
    await _addRows([syncedSeason, ...rows]);
    return rows;
  }

  static const _showFields = [
    ItemFields.mediastreams,
    ItemFields.mediasources,
    ItemFields.overview,
    ItemFields.mediasourcecount,
    ItemFields.airtime,
    ItemFields.datecreated,
    ItemFields.datelastmediaadded,
    ItemFields.datelastrefreshed,
    ItemFields.sortname,
    ItemFields.seasonuserdata,
    ItemFields.externalurls,
    ItemFields.genres,
    ItemFields.parentid,
    ItemFields.path,
    ItemFields.chapters,
    ItemFields.trickplay,
  ];
}
