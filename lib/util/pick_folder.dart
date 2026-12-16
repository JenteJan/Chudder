import 'package:file_picker/file_picker.dart';

/// The one folder picker: the path of the folder the user picks, or null when
/// they cancel.
///
/// file_picker 13.4 deprecated `getDirectoryPath` for `pickDirectory`, whose
/// Android result is a `content://` tree URI. Every caller here hands the
/// folder to dart:io (the downloads folder, local media scans), which needs a
/// path, so the path call stays, in this one place, until those callers can
/// work from a URI.
Future<String?> pickFolderPath({String? dialogTitle, String? initialDirectory}) =>
    // ignore: deprecated_member_use
    FilePicker.getDirectoryPath(dialogTitle: dialogTitle, initialDirectory: initialDirectory);
