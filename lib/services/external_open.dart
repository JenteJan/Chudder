import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import 'package:chudder/models/local_media/local_media_scanner.dart';
import 'package:chudder/util/local_file_access.dart';

final _log = Logger('ExternalOpen');

/// A video handed to the app from outside it: "Open with Chudder", a
/// double-click on a file Chudder is the default for, a file manager's
/// "open" on a phone.
@immutable
class ExternalFile {
  const ExternalFile(this.location, {this.displayName});

  /// A path on this device, or on Android a `content://` address the file
  /// manager lent the app for this launch.
  final String location;

  /// The file's name where [location] does not carry one (a content address).
  final String? displayName;

  bool get isContentUri => isContentUriLocation(location);

  String get name => displayName ?? p.basename(location);

  /// Whether the app plays this: a video by its extension. A content address
  /// came through the system's `video/*` filter, which already said so.
  bool get playable => isContentUri || isLocalVideoFile(displayName ?? location);

  /// What a platform sent: a path or a `file://` address as text, or a map
  /// with the address under `location` and the file's name under `name`.
  /// Null for anything else.
  static ExternalFile? fromPlatform(Object? raw) {
    final (String? location, String? name) = switch (raw) {
      final String text => (text, null),
      final Map<Object?, Object?> map => (map['location'] as String?, map['name'] as String?),
      _ => (null, null),
    };
    final normalised = _normalise(location);
    if (normalised == null) return null;
    return ExternalFile(normalised, displayName: name == null || name.trim().isEmpty ? null : name.trim());
  }

  /// A `file://` address as the path it names; quotes a shell left on cut.
  static String? _normalise(String? location) {
    var value = location?.trim();
    if (value == null || value.isEmpty) return null;
    if (value.length > 1 && value.startsWith('"') && value.endsWith('"')) {
      value = value.substring(1, value.length - 1);
    }
    if (value.toLowerCase().startsWith('file://')) {
      try {
        return Uri.parse(value).toFilePath(windows: !kIsWeb && Platform.isWindows);
      } catch (_) {
        return null;
      }
    }
    return value;
  }

  @override
  bool operator ==(Object other) =>
      other is ExternalFile && other.location == location && other.displayName == displayName;

  @override
  int get hashCode => Object.hash(location, displayName);

  @override
  String toString() => 'ExternalFile($location${displayName == null ? '' : ', $displayName'})';
}

/// The files named on the command line: how Windows and Linux start the app
/// for a file opened with it (`chudder.exe "D:\Films\Film.mkv"`, a desktop
/// entry's `%F`). Flags, and anything that is not a file on this device, are
/// left out; [isFile] is for the tests.
List<ExternalFile> externalFilesFromArguments(List<String> arguments, {bool Function(String path)? isFile}) {
  final exists = isFile ?? (path) => FileSystemEntity.typeSync(path) == FileSystemEntityType.file;
  final files = <ExternalFile>[];
  for (final argument in arguments) {
    if (argument.trim().startsWith('-')) continue;
    final file = ExternalFile.fromPlatform(argument);
    if (file == null || file.isContentUri) continue;
    try {
      if (exists(file.location)) files.add(file);
    } catch (_) {
      // A name the file system cannot even look up is no file.
    }
  }
  return files;
}

/// The files waiting to be played, from whichever platform handed them over,
/// until the app is somewhere it can play them (signed in, on its home).
///
/// One for the app: files can come before anything else is up - on the
/// command line, or from the system while the app is still starting - and
/// they wait here until [ExternalOpenHost] takes them.
class ExternalOpenQueue {
  ExternalOpenQueue();

  /// The app's queue.
  static final ExternalOpenQueue instance = ExternalOpenQueue();

  final List<ExternalFile> _pending = [];
  final StreamController<void> _arrivals = StreamController<void>.broadcast(sync: true);

  /// Fires each time files are added.
  Stream<void> get arrivals => _arrivals.stream;

  bool get isEmpty => _pending.isEmpty;

  /// Queues [files], each once: a platform that tells twice (the command
  /// line and a channel) plays the file once.
  void add(Iterable<ExternalFile> files) {
    var added = false;
    for (final file in files) {
      if (_pending.contains(file)) continue;
      _pending.add(file);
      added = true;
    }
    if (!added) return;
    _log.info('Handed over: ${_pending.map((file) => file.location).join(', ')}');
    _arrivals.add(null);
  }

  /// Everything waiting, in the order it came; the queue is empty after.
  List<ExternalFile> takeAll() {
    final taken = List<ExternalFile>.of(_pending);
    _pending.clear();
    return taken;
  }
}

/// The platform's side: files the system hands the running app, and those it
/// held while Dart was starting.
///
/// Methods on `uk.jentejan.chudder/external_open`:
/// - `ready` (Dart to host): Dart listens from now on; answers the files the
///   host held until then.
/// - `open` (host to Dart): files for the app, a list of what
///   [ExternalFile.fromPlatform] reads.
class ExternalOpenChannel {
  static const channel = MethodChannel('uk.jentejan.chudder/external_open');

  /// Whether this platform's host hands files over: a desktop that was
  /// already running (Windows), a document opened on a Mac, a phone's file
  /// manager. Linux starts a new copy per file, which reads the command line.
  static bool get supported => !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isAndroid);

  /// Listens for files and takes those the host already holds, into [queue].
  static Future<void> attach(ExternalOpenQueue queue) async {
    if (!supported) return;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'open') queue.add(_files(call.arguments));
      return null;
    });
    try {
      queue.add(_files(await channel.invokeMethod<Object?>('ready')));
    } on MissingPluginException {
      // A host without the channel (an older runner): the command line only.
    } catch (error) {
      _log.warning('The files handed to the app could not be taken: $error');
    }
  }

  static List<ExternalFile> _files(Object? raw) =>
      raw is List ? raw.map(ExternalFile.fromPlatform).nonNulls.toList() : const [];
}
