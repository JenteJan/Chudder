import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:chudder/src/directory_bookmark.g.dart';

final _log = Logger('LocalFileAccess');

/// Whether this platform keeps security-scoped bookmarks: the sandboxed macOS
/// app, which may read a file or folder the user picked only in the launch
/// that showed the picker. Everywhere else a path is all it takes.
///
/// iOS needs none of this for single files: its picker hands the app a copy
/// in the app's own storage.
bool get securityScopedBookmarksSupported => !kIsWeb && Platform.isMacOS;

/// Whether [location] is an Android content address (`content://`) another
/// app lent this one, rather than a path: opened by the system, never by
/// dart:io.
bool isContentUriLocation(String location) => location.startsWith('content://');

/// The host's side of the bookmarks; a fake in the tests.
abstract interface class BookmarkHost {
  Future<Uint8List> create(String path);
  Future<OpenedBookmark> open(Uint8List bookmark);
  Future<void> close(String path);
}

class _PigeonBookmarkHost implements BookmarkHost {
  _PigeonBookmarkHost();

  final _api = DirectoryBookmark();

  @override
  Future<Uint8List> create(String path) => _api.createBookmark(path);

  @override
  Future<OpenedBookmark> open(Uint8List bookmark) => _api.openBookmark(bookmark);

  @override
  Future<void> close(String path) => _api.closeBookmark(path);
}

/// Why a file or folder on this device could not be read.
enum LocalReadFailure {
  /// Not there: moved, renamed or deleted, or on a disk that is not plugged in.
  missing,

  /// There, but the app may not read it: on a sandboxed Mac, a file or folder
  /// picked in an earlier launch with no bookmark kept for it.
  noAccess,

  /// Any other error while reading.
  failed,
}

/// What [error] says about the file it was about. [windows] for the tests.
LocalReadFailure readFailureOf(FileSystemException error, {bool? windows}) {
  final code = error.osError?.errorCode;
  if (windows ?? (!kIsWeb && Platform.isWindows)) {
    return switch (code) {
      // ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND, ERROR_INVALID_DRIVE,
      // ERROR_NOT_READY, ERROR_BAD_NETPATH, ERROR_DEV_NOT_EXIST,
      // ERROR_BAD_NET_NAME: a disk or share that is not there.
      2 || 3 || 15 || 21 || 53 || 55 || 67 => LocalReadFailure.missing,
      // ERROR_ACCESS_DENIED.
      5 => LocalReadFailure.noAccess,
      _ => LocalReadFailure.failed,
    };
  }
  return switch (code) {
    // ENOENT, ENOTDIR, ENXIO, ENODEV.
    2 || 20 || 6 || 19 => LocalReadFailure.missing,
    // EPERM (what the macOS sandbox answers), EACCES.
    1 || 13 => LocalReadFailure.noAccess,
    _ => LocalReadFailure.failed,
  };
}

/// Lists a folder's own entries; throws a FileSystemException when it cannot.
typedef DirectoryLister = Future<List<FileSystemEntity>> Function(Directory directory);

Future<List<FileSystemEntity>> listDirectory(Directory directory) => directory.list(followLinks: false).toList();

/// Whether the file at [path] can be opened for reading: null when it can.
Future<LocalReadFailure?> probeLocalFile(String path) async {
  try {
    await (await File(path).open()).close();
    return null;
  } on FileSystemException catch (error) {
    return readFailureOf(error);
  }
}

/// [probeLocalFile] while building a widget: one open and close.
LocalReadFailure? probeLocalFileSync(String path) {
  try {
    File(path).openSync().closeSync();
    return null;
  } on FileSystemException catch (error) {
    return readFailureOf(error);
  }
}

/// Files and folders on this device the user picked, kept readable across
/// launches: a bookmark is made while the picker's grant holds, kept with the
/// entry as text, and opened again before the file is read.
class LocalFileAccess {
  LocalFileAccess({
    BookmarkHost? host,
    bool? supported,
    DirectoryLister? lister,
    Future<LocalReadFailure?> Function(String path)? fileProbe,
    LocalReadFailure? Function(String path)? fileProbeSync,
  }) : _host = host,
       _supported = supported,
       list = lister ?? listDirectory,
       probeFile = fileProbe ?? probeLocalFile,
       probeFileSync = fileProbeSync ?? probeLocalFileSync;

  final BookmarkHost? _host;
  final bool? _supported;

  /// How folders are listed and files tried; the tests stand in for a folder
  /// or file the app may not read.
  final DirectoryLister list;
  final Future<LocalReadFailure?> Function(String path) probeFile;

  /// [probeFile] for a widget's build.
  final LocalReadFailure? Function(String path) probeFileSync;

  /// Whether the folder at [path] can be listed: null when it can.
  Future<LocalReadFailure?> probeFolder(String path) async {
    try {
      await list(Directory(path));
      return null;
    } on FileSystemException catch (error) {
      return readFailureOf(error);
    }
  }

  bool get supported => _supported ?? securityScopedBookmarksSupported;

  BookmarkHost get _hostOrPigeon => _host ?? _PigeonBookmarkHost();

  /// A bookmark for [path], to keep: null where none is needed, or where it
  /// could not be made (then the path is all there is, as before).
  Future<String?> bookmark(String path) async {
    if (!supported) return null;
    try {
      return base64Encode(await _hostOrPigeon.create(path));
    } catch (error) {
      _log.warning('No bookmark for $path: $error');
      return null;
    }
  }

  /// Opens [path] for reading through [bookmark], until the grant handed
  /// back is released. Never fails: without a bookmark, or with one that
  /// cannot be opened (the disk is gone), the grant is the bare path, and
  /// reading it fails the way it would have.
  Future<LocalFileGrant> open(String path, String? bookmark) async {
    if (!supported || bookmark == null) return LocalFileGrant(path);
    final host = _hostOrPigeon;
    try {
      final opened = await host.open(base64Decode(bookmark));
      final refreshed = opened.refreshed;
      return LocalFileGrant(
        opened.path,
        refreshedBookmark: refreshed == null ? null : base64Encode(refreshed),
        onRelease: () => host.close(opened.path),
      );
    } catch (error) {
      _log.warning('The bookmark for $path could not be opened: $error');
      return LocalFileGrant(path);
    }
  }
}

final localFileAccessProvider = Provider<LocalFileAccess>((ref) => LocalFileAccess());

/// A file or folder opened for reading. Released once, however often
/// [release] is called: copies of a playback model share one grant.
class LocalFileGrant {
  LocalFileGrant(this.path, {this.refreshedBookmark, Future<void> Function()? onRelease})
    : _release = _Release(onRelease);

  LocalFileGrant._at(this.path, this._release) : refreshedBookmark = null;

  /// What to read: where the bookmark points now.
  final String path;

  /// A fresh bookmark to keep in place of the stale one opened; null when it
  /// still held.
  final String? refreshedBookmark;

  final _Release _release;

  /// Whether a bookmark was opened, which [release] closes.
  bool get opened => _release.onRelease != null;

  bool get released => _release.done;

  /// The same grant, for [path] inside the folder it opened.
  LocalFileGrant at(String path) => LocalFileGrant._at(path, _release);

  Future<void> release() => _release.run();
}

class _Release {
  _Release(this.onRelease);

  final Future<void> Function()? onRelease;
  bool done = false;

  Future<void> run() async {
    if (done) return;
    done = true;
    try {
      await onRelease?.call();
    } catch (error) {
      _log.warning('A bookmark could not be closed: $error');
    }
  }
}
