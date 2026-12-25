import 'package:media_kit/media_kit.dart' as mpv;

/// Opens a file with [open], on its way to [place]. Only a browser has
/// anything to be told first; everywhere else the start is on the file.
Future<void> openOnTheWayTo(mpv.Player? player, Duration place, Future<void> Function() open) => open();
