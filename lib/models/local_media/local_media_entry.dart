import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'package:chudder/models/local_media/local_media_name_parser.dart';

/// The id a local file goes by in the app: never a server's, and the same
/// for the same path every time.
String localMediaIdFor(String path) {
  final digest = sha1.convert(utf8.encode(path.replaceAll('\\', '/').toLowerCase()));
  return 'local-${digest.toString().substring(0, 20)}';
}

bool isLocalMediaId(String? id) => id?.startsWith('local-') == true;

/// A subtitle file found next to a video.
class LocalSubtitle {
  const LocalSubtitle({required this.path, this.language, this.forced = false, this.hearingImpaired = false});

  final String path;

  /// An ISO 639-2 code when the name gave one ("Film.en.srt", "Film.Dutch.srt").
  final String? language;
  final bool forced;
  final bool hearingImpaired;

  String get fileName => p.basename(path);
  String get extension => p.extension(path).replaceFirst('.', '').toLowerCase();

  /// The codec name the player and the subtitle tools know the format by.
  String get codec => switch (extension) {
        'srt' => 'subrip',
        'sup' => 'pgssub',
        _ => extension,
      };

  Map<String, dynamic> toJson() => {
        'path': path,
        if (language != null) 'language': language,
        if (forced) 'forced': true,
        if (hearingImpaired) 'sdh': true,
      };

  static LocalSubtitle? fromJson(Object? json) {
    if (json is! Map || json['path'] is! String) return null;
    return LocalSubtitle(
      path: json['path'] as String,
      language: json['language'] as String?,
      forced: json['forced'] == true,
      hearingImpaired: json['sdh'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LocalSubtitle &&
      other.path == path &&
      other.language == language &&
      other.forced == forced &&
      other.hearingImpaired == hearingImpaired;

  @override
  int get hashCode => Object.hash(path, language, forced, hearingImpaired);
}

/// Where a match came from.
enum LocalMatchSource {
  /// An item in the user's own Jellyfin library: its id is used for progress.
  library,

  /// The server's metadata providers (TheMovieDb and the like): artwork and a
  /// description, nothing to report progress to.
  remote,

  /// Matched to nothing on purpose: the file shows by its own name.
  none,
}

/// What a local file was matched to, for one account.
///
/// Keeps enough of the match to draw the file without the server: the name,
/// year, overview and a picture.
class LocalMediaMatch {
  const LocalMediaMatch({
    required this.source,
    this.itemId,
    this.seriesId,
    this.name,
    this.seriesName,
    this.year,
    this.overview,
    this.imageUrl,
    this.backdropUrl,
    this.season,
    this.episode,
    this.providerIds = const {},
    this.providerName,
    this.isEpisode = false,
    this.pinned = false,
  });

  const LocalMediaMatch.none({this.pinned = true})
      : source = LocalMatchSource.none,
        itemId = null,
        seriesId = null,
        name = null,
        seriesName = null,
        year = null,
        overview = null,
        imageUrl = null,
        backdropUrl = null,
        season = null,
        episode = null,
        providerIds = const {},
        providerName = null,
        isEpisode = false;

  final LocalMatchSource source;

  /// The library item the file is: a film or an episode. Null for a remote
  /// match, and for an episode of a show in the library whose episode the
  /// library does not have.
  final String? itemId;

  /// The library show an episode belongs to.
  final String? seriesId;
  final String? name;
  final String? seriesName;
  final int? year;
  final String? overview;

  /// For a remote match: the provider's picture, a full address.
  final String? imageUrl;
  final String? backdropUrl;
  final int? season;
  final int? episode;
  final Map<String, String> providerIds;

  /// Where a remote match came from: "TheMovieDb".
  final String? providerName;
  final bool isEpisode;

  /// Chosen by the user: matching again leaves it alone.
  final bool pinned;

  bool get isLibraryItem => source == LocalMatchSource.library && itemId != null;

  LocalMediaMatch copyWith({bool? pinned}) => LocalMediaMatch(
        source: source,
        itemId: itemId,
        seriesId: seriesId,
        name: name,
        seriesName: seriesName,
        year: year,
        overview: overview,
        imageUrl: imageUrl,
        backdropUrl: backdropUrl,
        season: season,
        episode: episode,
        providerIds: providerIds,
        providerName: providerName,
        isEpisode: isEpisode,
        pinned: pinned ?? this.pinned,
      );

  Map<String, dynamic> toJson() => {
        'source': source.name,
        if (itemId != null) 'itemId': itemId,
        if (seriesId != null) 'seriesId': seriesId,
        if (name != null) 'name': name,
        if (seriesName != null) 'seriesName': seriesName,
        if (year != null) 'year': year,
        if (overview != null) 'overview': overview,
        if (imageUrl != null) 'imageUrl': imageUrl,
        if (backdropUrl != null) 'backdropUrl': backdropUrl,
        if (season != null) 'season': season,
        if (episode != null) 'episode': episode,
        if (providerIds.isNotEmpty) 'providerIds': providerIds,
        if (providerName != null) 'providerName': providerName,
        if (isEpisode) 'isEpisode': true,
        if (pinned) 'pinned': true,
      };

  static LocalMediaMatch? fromJson(Object? json) {
    if (json is! Map) return null;
    final source = LocalMatchSource.values.where((value) => value.name == json['source']).firstOrNull;
    if (source == null) return null;
    final ids = json['providerIds'];
    return LocalMediaMatch(
      source: source,
      itemId: json['itemId'] as String?,
      seriesId: json['seriesId'] as String?,
      name: json['name'] as String?,
      seriesName: json['seriesName'] as String?,
      year: (json['year'] as num?)?.toInt(),
      overview: json['overview'] as String?,
      imageUrl: json['imageUrl'] as String?,
      backdropUrl: json['backdropUrl'] as String?,
      season: (json['season'] as num?)?.toInt(),
      episode: (json['episode'] as num?)?.toInt(),
      providerIds: ids is Map ? ids.map((key, value) => MapEntry(key.toString(), value.toString())) : const {},
      providerName: json['providerName'] as String?,
      isEpisode: json['isEpisode'] == true,
      pinned: json['pinned'] == true,
    );
  }

  @override
  bool operator ==(Object other) => other is LocalMediaMatch && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// Where the file was left, kept on this device for every local file - the
/// resume point when the server has none to give.
class LocalResume {
  const LocalResume({this.position = Duration.zero, this.duration, this.played = false, this.lastPlayed});

  final Duration position;
  final Duration? duration;
  final bool played;
  final DateTime? lastPlayed;

  double get progress {
    final total = duration;
    if (played || total == null || total.inMilliseconds <= 0) return 0;
    return (position.inMilliseconds / total.inMilliseconds * 100).clamp(0.0, 100.0).toDouble();
  }

  Map<String, dynamic> toJson() => {
        'position': position.inMilliseconds,
        if (duration != null) 'duration': duration!.inMilliseconds,
        if (played) 'played': true,
        if (lastPlayed != null) 'lastPlayed': lastPlayed!.toIso8601String(),
      };

  static LocalResume fromJson(Object? json) {
    if (json is! Map) return const LocalResume();
    final duration = (json['duration'] as num?)?.toInt();
    return LocalResume(
      position: Duration(milliseconds: (json['position'] as num?)?.toInt() ?? 0),
      duration: duration == null ? null : Duration(milliseconds: duration),
      played: json['played'] == true,
      lastPlayed: DateTime.tryParse(json['lastPlayed']?.toString() ?? ''),
    );
  }
}

/// What a file's path says about it, worked out once: reading a name runs
/// dozens of patterns over it, and sorting a few hundred films by title asked
/// for it thousands of times. Shared by every copy of an entry, whose path
/// never changes.
class _PathFacts {
  _PathFacts(this.path, this.displayName);

  final String path;
  final String? displayName;

  late final String id = localMediaIdFor(path);
  late final ParsedMediaName parsed = parseMediaPath(displayName ?? path);
}

/// A video file on this device that was added to the local library.
class LocalMediaEntry {
  LocalMediaEntry({
    required String path,
    required DateTime addedAt,
    String? folder,
    int? size,
    List<LocalSubtitle> subtitles = const [],
    Map<String, LocalMediaMatch> matches = const {},
    LocalResume resume = const LocalResume(),
    String? bookmark,
    String? displayName,
  }) : this._(
          _PathFacts(path, displayName),
          addedAt: addedAt,
          folder: folder,
          size: size,
          subtitles: subtitles,
          matches: matches,
          resume: resume,
          bookmark: bookmark,
        );

  LocalMediaEntry._(
    this._facts, {
    required this.addedAt,
    required this.folder,
    required this.size,
    required this.subtitles,
    required this.matches,
    required this.resume,
    required this.bookmark,
  });

  final _PathFacts _facts;

  String get path => _facts.path;
  final DateTime addedAt;

  /// The added folder this file was found in, or null for a file added on
  /// its own. A folder is scanned again as a whole.
  final String? folder;
  final int? size;
  final List<LocalSubtitle> subtitles;

  /// The match per account, by user id: an item id means something on one
  /// server only.
  final Map<String, LocalMediaMatch> matches;
  final LocalResume resume;

  /// The security-scoped bookmark that lets a later launch of the sandboxed
  /// macOS app read a file added on its own (a folder's files go through the
  /// folder's); null elsewhere. See LocalFileAccess.
  final String? bookmark;

  /// The file's name where [path] does not carry one: an Android content
  /// address another app lent for one launch, played without being added
  /// to the library (see ExternalOpenHost). Never stored.
  String? get displayName => _facts.displayName;

  String get id => _facts.id;
  String get fileName => displayName ?? p.basename(path);

  ParsedMediaName get parsed => _facts.parsed;

  LocalMediaMatch? matchFor(String? userId) => userId == null ? null : matches[userId];

  LocalMediaEntry copyWith({
    int? size,
    List<LocalSubtitle>? subtitles,
    Map<String, LocalMediaMatch>? matches,
    LocalResume? resume,
    String? Function()? folder,
    String? Function()? bookmark,
  }) =>
      LocalMediaEntry._(
        _facts,
        addedAt: addedAt,
        folder: folder != null ? folder() : this.folder,
        size: size ?? this.size,
        subtitles: subtitles ?? this.subtitles,
        matches: matches ?? this.matches,
        resume: resume ?? this.resume,
        bookmark: bookmark != null ? bookmark() : this.bookmark,
      );

  LocalMediaEntry withMatch(String userId, LocalMediaMatch? match) {
    final next = Map<String, LocalMediaMatch>.of(matches);
    if (match == null) {
      next.remove(userId);
    } else {
      next[userId] = match;
    }
    return copyWith(matches: next);
  }

  Map<String, dynamic> toJson() => {
        'path': path,
        'addedAt': addedAt.toIso8601String(),
        'folder': ?folder,
        'size': ?size,
        if (subtitles.isNotEmpty) 'subtitles': subtitles.map((sub) => sub.toJson()).toList(),
        if (matches.isNotEmpty) 'matches': matches.map((key, value) => MapEntry(key, value.toJson())),
        'resume': resume.toJson(),
        'bookmark': ?bookmark,
      };

  static LocalMediaEntry? fromJson(Object? json) {
    if (json is! Map || json['path'] is! String) return null;
    final subs = json['subtitles'];
    final matches = json['matches'];
    return LocalMediaEntry(
      path: json['path'] as String,
      addedAt: DateTime.tryParse(json['addedAt']?.toString() ?? '') ?? DateTime.now(),
      folder: json['folder'] as String?,
      size: (json['size'] as num?)?.toInt(),
      subtitles: subs is List ? subs.map(LocalSubtitle.fromJson).nonNulls.toList() : const [],
      matches: matches is Map
          ? {
              for (final entry in matches.entries)
                entry.key.toString(): ?LocalMediaMatch.fromJson(entry.value),
            }
          : const {},
      resume: LocalResume.fromJson(json['resume']),
      bookmark: json['bookmark'] is String ? json['bookmark'] as String : null,
    );
  }
}
