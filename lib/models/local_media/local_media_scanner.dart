import 'dart:io';

import 'package:collection/collection.dart';
import 'package:path/path.dart' as p;

import 'package:chudder/models/local_media/local_media_entry.dart';
import 'package:chudder/util/local_file_access.dart';

/// The video formats mpv plays that people keep films in.
const localVideoExtensions = {
  'mkv',
  'mp4',
  'm4v',
  'avi',
  'mov',
  'wmv',
  'webm',
  'ts',
  'm2ts',
  'mts',
  'mpg',
  'mpeg',
  'flv',
  'ogv',
  '3gp',
  'divx',
};

/// The subtitle files offered next to a video: text formats the app can also
/// time, and PGS pictures mpv draws itself.
const localSubtitleExtensions = {'srt', 'ass', 'ssa', 'vtt', 'sup'};

bool isLocalVideoFile(String path) => localVideoExtensions.contains(_extension(path));
bool isLocalSubtitleFile(String path) => localSubtitleExtensions.contains(_extension(path));

String _extension(String path) => p.extension(path).replaceFirst('.', '').toLowerCase();

/// Folders that hold what is not the film: samples, trailers and extras, and
/// the dependency and build folders of code projects, which hold thousands of
/// TypeScript `.ts`/`.mts` files and never a film.
final _skippedFolders = RegExp(
    r'^(samples?|trailers?|extras?|featurettes?|behind the scenes|\.[^.].*|\$recycle\.bin'
    r'|node_modules|bower_components|Pods|DerivedData|SourcePackages|__pycache__|site-packages)$',
    caseSensitive: false);

/// Extensions shared with source code: TypeScript writes `.ts` and `.mts`.
/// A file with one of these is only a video when it reads like an MPEG
/// transport stream.
const _sharedExtensions = {'ts', 'mts'};

/// Smaller than any transport stream worth listing, and larger than nearly
/// every source file: those are passed over without being opened, which in a
/// synced folder can mean downloading them.
const _smallestStream = 64 * 1024;

/// Whether [file] reads like an MPEG transport stream: the sync byte 0x47 on
/// four packets running, 188 bytes apart, 192 for the Blu-ray/AVCHD form with
/// a four-byte time code before each packet, or 204 for DVB's, starting
/// anywhere in its first kilobyte (a cut recording need not start on a
/// packet). A file that cannot be read is kept: it may be a recording still
/// being written.
Future<bool> looksLikeTransportStream(File file) async {
  const strides = [188, 192, 204];
  const packets = 4;
  RandomAccessFile? handle;
  try {
    if (await file.length() < _smallestStream) return false;
    handle = await file.open();
    final head = await handle.read(1024 + packets * 204);
    bool runAt(int first, int stride) {
      for (var i = 0; i < packets; i++) {
        final at = first + i * stride;
        if (at >= head.length || head[at] != 0x47) return false;
      }
      return true;
    }

    for (var first = 0; first < 1024; first++) {
      if (head.length <= first || head[first] != 0x47) continue;
      if (strides.any((stride) => runAt(first, stride))) return true;
    }
    return false;
  } on FileSystemException {
    return true;
  } finally {
    await handle?.close();
  }
}

/// "film-sample.mkv", "Sample.mkv", "film.trailer.mp4".
final _skippedFiles = RegExp(r'(^|[ ._\-\[(])(sample|trailer)([ ._\-\])]|$)', caseSensitive: false);

/// Folders next to a video that hold its subtitles.
final _subtitleFolders = RegExp(r'^(subs?|subtitles?)$', caseSensitive: false);

/// A found video and the subtitle files that go with it.
class ScannedVideo {
  const ScannedVideo({required this.path, this.size, this.subtitles = const [], this.listed = true});
  final String path;
  final int? size;
  final List<LocalSubtitle> subtitles;

  /// Whether its folder could be listed: when not, [subtitles] says nothing
  /// about the subtitles beside it.
  final bool listed;
}

/// What a folder scan found, and where it could not look.
class LocalFolderScan {
  const LocalFolderScan(this.videos, {this.unread = const {}});

  final List<ScannedVideo> videos;

  /// The folders that could not be listed, and why: the scanned folder itself
  /// when it could not be read at all, or folders under it. A file in one is
  /// not known to be gone.
  final Map<String, LocalReadFailure> unread;

  /// Why [folder] itself could not be read; null when it was.
  LocalReadFailure? failureOf(String folder) => unread[folder];

  /// Whether [path] lies in a folder that could not be listed, so that its
  /// absence from [videos] says nothing.
  bool unseen(String path) => unread.keys.any((folder) => p.equals(folder, path) || p.isWithin(folder, path));
}

/// Every video under [folder], recursively, with its subtitles. Samples,
/// trailers and extras folders are left out. A folder that cannot be listed
/// - no access, not there, too deep - is noted in [LocalFolderScan.unread],
/// never taken for an empty one.
Future<LocalFolderScan> scanLocalFolder(String folder, {DirectoryLister list = listDirectory}) async {
  final videos = <ScannedVideo>[];
  final unread = <String, LocalReadFailure>{};
  await _scanDirectory(Directory(folder), videos, unread, list, depth: 0);
  videos.sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
  return LocalFolderScan(videos, unread: unread);
}

Future<void> _scanDirectory(
  Directory directory,
  List<ScannedVideo> into,
  Map<String, LocalReadFailure> unread,
  DirectoryLister list, {
  required int depth,
  List<FileSystemEntity>? listed,
}) async {
  if (depth > 12) {
    unread[directory.path] = LocalReadFailure.failed;
    return;
  }
  final List<FileSystemEntity> children;
  try {
    children = listed ?? await list(directory);
  } on FileSystemException catch (error) {
    unread[directory.path] = readFailureOf(error);
    return;
  }
  final files = children.whereType<File>().toList();
  final videoFiles = <File>[];
  for (final file in files) {
    if (!isLocalVideoFile(file.path) || _isSkippedFile(file.path)) continue;
    if (_sharedExtensions.contains(_extension(file.path)) && !await looksLikeTransportStream(file)) continue;
    videoFiles.add(file);
  }
  // The subtitle folders are read here and gone into below: one listing does
  // for both.
  final subtitleFolders = <String, List<FileSystemEntity>>{};
  if (videoFiles.isNotEmpty) {
    final folder = await _folderOf(children, list, videos: videoFiles.length, listings: subtitleFolders);
    for (final file in videoFiles) {
      into.add(await describeLocalVideo(file.path, folder: folder));
    }
  }
  for (final child in children.whereType<Directory>()) {
    if (_skippedFolders.hasMatch(p.basename(child.path))) continue;
    await _scanDirectory(child, into, unread, list, depth: depth + 1, listed: subtitleFolders[child.path]);
  }
}

/// What the videos in one folder share: how many there are, and the subtitle
/// files beside them and in a "Subs" folder. Read once for all of them -
/// listed again for each, a season on a network share waited out a listing
/// per episode, and hundreds of files in one folder were compared with each
/// other one by one.
class LocalVideoFolder {
  LocalVideoFolder({required this.videos, Iterable<String> subtitleFiles = const [], this.listed = true}) {
    for (final (index, path) in subtitleFiles.where(isLocalSubtitleFile).indexed) {
      _subtitles.add((name: p.basenameWithoutExtension(path).toLowerCase(), index: index, path: path));
    }
    _byName = _subtitles.sorted((a, b) => a.name.compareTo(b.name));
  }

  final int videos;

  /// Whether the folder could be listed (see [ScannedVideo.listed]).
  final bool listed;

  final _subtitles = <({String name, int index, String path})>[];

  /// [_subtitles] by lower-case name, so the ones starting with a video's
  /// name are next to each other.
  late final List<({String name, int index, String path})> _byName;

  /// The subtitle files that can belong to [videoPath], in the order they
  /// were listed: every one for the only video here, else the ones whose
  /// names start with its own.
  Iterable<String> subtitlesFor(String videoPath) {
    if (videos <= 1) return _subtitles.map((file) => file.path);
    final base = p.basenameWithoutExtension(videoPath).toLowerCase();
    final first = lowerBound<({String name, int index, String path})>(
      _byName,
      (name: base, index: 0, path: ''),
      compare: (a, b) => a.name.compareTo(b.name),
    );
    return _byName
        .skip(first)
        .takeWhile((file) => file.name.startsWith(base))
        .sorted((a, b) => a.index.compareTo(b.index))
        .map((file) => file.path);
  }
}

/// Lists [directory] for [describeLocalVideo], for a caller with more than
/// one video from it.
Future<LocalVideoFolder> readLocalVideoFolder(Directory directory, {DirectoryLister list = listDirectory}) async {
  final List<FileSystemEntity> children;
  try {
    children = await list(directory);
  } on FileSystemException {
    // A file picked on its own may be readable where its folder is not.
    return LocalVideoFolder(videos: 0, listed: false);
  }
  return _folderOf(
    children,
    list,
    videos: children.whereType<File>().where((file) => isLocalVideoFile(file.path)).length,
  );
}

/// The folder that holds [children]. What its subtitle folders hold is left
/// in [listings], by path.
Future<LocalVideoFolder> _folderOf(
  List<FileSystemEntity> children,
  DirectoryLister list, {
  required int videos,
  Map<String, List<FileSystemEntity>>? listings,
}) async {
  final inSubtitleFolders = <File>[];
  for (final child in children.whereType<Directory>()) {
    if (!_subtitleFolders.hasMatch(p.basename(child.path))) continue;
    try {
      final held = await list(child);
      listings?[child.path] = held;
      inSubtitleFolders.addAll(held.whereType<File>());
    } on FileSystemException {
      // No subtitles folder to read.
    }
  }
  return LocalVideoFolder(
    videos: videos,
    subtitleFiles: [...children.whereType<File>(), ...inSubtitleFolders].map((file) => file.path),
  );
}

bool _isSkippedFile(String path) => _skippedFiles.hasMatch(p.basenameWithoutExtension(path));

/// A single video with its size and its subtitle files. [folder] is the
/// folder it is in when the caller already read it. A "Subs" folder beside
/// the video gives it the ones named after it, or all of them when this is
/// the only video in its folder ("Subs/2_English.srt").
Future<ScannedVideo> describeLocalVideo(String path, {LocalVideoFolder? folder}) async {
  int? size;
  try {
    size = await File(path).length();
  } on FileSystemException {
    size = null;
  }
  final holder = folder ?? await readLocalVideoFolder(Directory(p.dirname(path)));
  final subtitles = findSidecarSubtitles(path, holder.subtitlesFor(path), onlyVideoInFolder: holder.videos <= 1);
  return ScannedVideo(path: path, size: size, subtitles: subtitles, listed: holder.listed);
}

/// The subtitle files among [candidates] that belong to [videoPath]: the ones
/// whose names start with the video's own ("Film.srt", "Film.en.forced.srt"),
/// and when [onlyVideoInFolder], any subtitle in a "Subs" folder beside it.
List<LocalSubtitle> findSidecarSubtitles(String videoPath, Iterable<String> candidates, {bool onlyVideoInFolder = false}) {
  final videoDir = p.dirname(videoPath);
  final base = p.basenameWithoutExtension(videoPath).toLowerCase();
  final found = <LocalSubtitle>[];
  for (final candidate in candidates) {
    if (!isLocalSubtitleFile(candidate)) continue;
    final name = p.basenameWithoutExtension(candidate);
    final lower = name.toLowerCase();
    final inSubFolder = p.dirname(candidate) != videoDir;
    String? tail;
    if (lower == base) {
      tail = '';
    } else if (lower.startsWith('$base.') || lower.startsWith('${base}_') || lower.startsWith('$base ')) {
      tail = name.substring(base.length + 1);
    } else if (inSubFolder && onlyVideoInFolder) {
      tail = name;
    } else if (inSubFolder && lower.startsWith(base)) {
      tail = name.substring(base.length);
    }
    if (tail == null) continue;
    found.add(_describeSubtitle(candidate, tail));
  }
  found.sort((a, b) {
    final byLanguage = (a.language ?? 'zzz').compareTo(b.language ?? 'zzz');
    return byLanguage != 0 ? byLanguage : a.fileName.toLowerCase().compareTo(b.fileName.toLowerCase());
  });
  return found;
}

LocalSubtitle _describeSubtitle(String path, String tail) {
  final words = tail.toLowerCase().split(RegExp(r'[ ._\-\[\]()]+')).where((word) => word.isNotEmpty);
  String? language;
  var forced = false;
  var sdh = false;
  for (final word in words) {
    if (word == 'forced' || word == 'foreign') {
      forced = true;
    } else if (word == 'sdh' || word == 'hi' || word == 'cc') {
      sdh = true;
    } else {
      language ??= subtitleLanguageCode(word);
    }
  }
  return LocalSubtitle(path: path, language: language, forced: forced, hearingImpaired: sdh);
}

/// The ISO 639-2 code for a language as subtitle files name it: "en", "eng",
/// "english", "nl", "dut", "nederlands". Null for a word that is no language.
String? subtitleLanguageCode(String word) {
  final lower = word.toLowerCase();
  // "2_English" from a Subs folder: the number is the track's.
  final cleaned = lower.replaceFirst(RegExp(r'^\d+'), '');
  return _languages[cleaned];
}

const _languages = {
  'en': 'eng', 'eng': 'eng', 'english': 'eng', //
  'nl': 'dut', 'nld': 'dut', 'dut': 'dut', 'dutch': 'dut', 'nederlands': 'dut', 'vlaams': 'dut', 'flemish': 'dut',
  'de': 'ger', 'deu': 'ger', 'ger': 'ger', 'german': 'ger', 'deutsch': 'ger',
  'fr': 'fre', 'fra': 'fre', 'fre': 'fre', 'french': 'fre', 'francais': 'fre', 'français': 'fre',
  'es': 'spa', 'spa': 'spa', 'spanish': 'spa', 'espanol': 'spa', 'español': 'spa', 'castellano': 'spa',
  'it': 'ita', 'ita': 'ita', 'italian': 'ita', 'italiano': 'ita',
  'pt': 'por', 'por': 'por', 'portuguese': 'por', 'ptbr': 'por', 'pob': 'por', 'brazilian': 'por',
  'sv': 'swe', 'swe': 'swe', 'swedish': 'swe', 'svenska': 'swe',
  'da': 'dan', 'dan': 'dan', 'danish': 'dan', 'dansk': 'dan',
  'no': 'nor', 'nb': 'nor', 'nor': 'nor', 'nob': 'nor', 'norwegian': 'nor', 'norsk': 'nor',
  'fi': 'fin', 'fin': 'fin', 'finnish': 'fin', 'suomi': 'fin',
  'pl': 'pol', 'pol': 'pol', 'polish': 'pol', 'polski': 'pol',
  'cs': 'cze', 'cze': 'cze', 'ces': 'cze', 'czech': 'cze',
  'ru': 'rus', 'rus': 'rus', 'russian': 'rus',
  'uk': 'ukr', 'ukr': 'ukr', 'ukrainian': 'ukr',
  'tr': 'tur', 'tur': 'tur', 'turkish': 'tur',
  'el': 'gre', 'ell': 'gre', 'gre': 'gre', 'greek': 'gre',
  'hu': 'hun', 'hun': 'hun', 'hungarian': 'hun',
  'ro': 'rum', 'ron': 'rum', 'rum': 'rum', 'romanian': 'rum',
  'ja': 'jpn', 'jpn': 'jpn', 'japanese': 'jpn',
  'ko': 'kor', 'kor': 'kor', 'korean': 'kor',
  'zh': 'chi', 'zho': 'chi', 'chi': 'chi', 'chinese': 'chi', 'chs': 'chi', 'cht': 'chi',
  'ar': 'ara', 'ara': 'ara', 'arabic': 'ara',
  'he': 'heb', 'heb': 'heb', 'hebrew': 'heb',
  'hi': 'hin', 'hin': 'hin', 'hindi': 'hin',
};
