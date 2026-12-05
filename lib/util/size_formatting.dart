// ignore_for_file: constant_identifier_names

extension IntExtension on int? {
  String? get byteFormat {
    final bytes = this;
    if (bytes == null) return null;
    // Nothing is a size like any other: "- bytes" read as a value missing,
    // under Synced data with nothing synced yet.
    if (bytes <= 0) return '0 B';
    const int KB = 1024;
    const int MB = KB * KB;
    const int GB = MB * KB;

    if (bytes >= GB) {
      return '${(bytes / GB).toStringAsFixed(2)} GB';
    } else if (bytes >= MB) {
      return '${(bytes / MB).toStringAsFixed(2)} MB';
    } else if (bytes >= KB) {
      return '${(bytes / KB).toStringAsFixed(2)} KB';
    } else {
      return '$bytes B';
    }
  }
}
