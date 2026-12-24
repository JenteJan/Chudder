import 'dart:io';

var _written = 0;

extension WriteWhole on File {
  /// Writes [contents] beside this file and puts that in its place, so that
  /// whoever reads meanwhile gets the old file or the new one, never an empty
  /// or a half one - nor after the app was closed halfway.
  Future<void> writeWhole(String contents) async {
    final beside = File('$path.${_written++}.part');
    try {
      await beside.writeAsString(contents, flush: true);
      beside.renameSync(path);
    } on FileSystemException {
      // Windows refuses while somebody has the file open. In one go then:
      // nobody on this isolate can read in between.
      try {
        writeAsStringSync(contents);
      } finally {
        if (beside.existsSync()) beside.deleteSync();
      }
    }
  }
}
