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

/// Files and folders on this device the user picked, kept readable across
/// launches: a bookmark is made while the picker's grant holds, kept with the
/// entry as text, and opened again before the file is read.
class LocalFileAccess {
  LocalFileAccess({BookmarkHost? host, bool? supported}) : _host = host, _supported = supported;

  final BookmarkHost? _host;
  final bool? _supported;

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
