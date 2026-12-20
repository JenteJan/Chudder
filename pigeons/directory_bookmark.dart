import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/src/directory_bookmark.g.dart',
    dartOptions: DartOptions(),
    swiftOut: 'macos/Runner/DirectoryBookmark.g.swift',
    swiftOptions: SwiftOptions(
      includeErrorClass: true,
    ),
    dartPackageName: 'uk_jentejan_chudder.directory_bookmark',
  ),
)

/// A kept file or folder, opened for this launch.
class OpenedBookmark {
  OpenedBookmark({required this.path, this.refreshed});

  /// Where it is now: a bookmark follows a file that was moved or renamed.
  final String path;

  /// A fresh bookmark to keep in place of the one opened, when that one had
  /// gone stale; null when it still holds.
  final Uint8List? refreshed;
}

/// The way a sandboxed macOS app gets back into what the user picked in an
/// earlier launch: security-scoped bookmarks.
@HostApi()
abstract class DirectoryBookmark {
  /// The downloads folder, kept under [key] by the host.
  void saveDirectory(String key, String path);
  String? resolveDirectory(String key);
  void closeDirectory(String key);

  /// A bookmark for [path], a file or folder this launch may read (one the
  /// user just picked), for the app to keep.
  Uint8List createBookmark(String path);

  /// Opens a kept [bookmark] for reading until [closeBookmark] of the path
  /// it hands back. Opens of the same path are counted.
  OpenedBookmark openBookmark(Uint8List bookmark);
  void closeBookmark(String path);
}
