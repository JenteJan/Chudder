import 'package:flutter/foundation.dart';

import 'package:chudder/src/directory_bookmark.g.dart';
import 'package:chudder/util/local_file_access.dart';

/// The downloads folder, kept open across launches on macOS: its sandbox
/// lets the app back into a folder the user picked only through a
/// security-scoped bookmark, which the pigeon in macos/Runner keeps (the
/// files of the local library use the same bookmarks, see LocalFileAccess).
///
/// Only macOS has the other side of that pigeon. Everywhere else each call
/// is nothing - closing the app on Windows used to call it anyway, and every
/// close logged a SEVERE PlatformException for a channel no one answers.
/// Every use of the bookmark goes through here, so the guard is in one place.
abstract final class SyncFolderBookmark {
  /// The key the folder is kept under.
  static const key = 'syncPathKey';

  /// Whether this platform keeps bookmarks at all.
  static bool get supported => debugSupported ?? securityScopedBookmarksSupported;

  /// Stands in for the platform in tests.
  @visibleForTesting
  static bool? debugSupported;

  static DirectoryBookmark get _api => DirectoryBookmark();

  /// Keeps [path] as the downloads folder and hands back the path the
  /// bookmark opens, or [path] itself where there are no bookmarks.
  static Future<String?> save(String path) async {
    if (!supported) return path;
    await close();
    await _api.saveDirectory(key, path);
    return _api.resolveDirectory(key);
  }

  /// The kept folder, opened for this launch; null where there are no
  /// bookmarks, or none was kept.
  static Future<String?> resolve() async => supported ? _api.resolveDirectory(key) : null;

  /// Lets go of the kept folder, as the app closes.
  static Future<void> close() async {
    if (!supported) return;
    await _api.closeDirectory(key);
  }
}
