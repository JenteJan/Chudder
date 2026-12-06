import 'package:path/path.dart' as p;

/// What a video file's name says it is: a film with perhaps a year, or an
/// episode of a show with its season and number. Read from the name alone,
/// with the folders around it as a second opinion for what the name leaves
/// out ("Breaking Bad/Season 1/01 - Pilot.mkv").
class ParsedMediaName {
  const ParsedMediaName({
    required this.title,
    this.year,
    this.season,
    this.episode,
    this.episodeEnd,
    this.episodeTitle,
  });

  /// The film's or the show's name, with the release junk taken off.
  final String title;
  final int? year;

  /// Null for a film. An episode numbered without a season ("Show - 12",
  /// anime style) has no season either; [isEpisode] still holds.
  final int? season;
  final int? episode;

  /// The last episode of a double ("S01E01E02"), else null.
  final int? episodeEnd;

  /// What the name says after the numbers, when it says anything that is not
  /// junk: "Breaking.Bad.S01E02.Cat's.in.the.Bag" gives "Cat's in the Bag".
  final String? episodeTitle;

  bool get isEpisode => episode != null;

  /// The season to look the episode up in: 1 when the name gave none.
  int get seasonOrFirst => season ?? 1;

  ParsedMediaName copyWith({
    String? title,
    int? Function()? year,
    int? Function()? season,
    int? Function()? episode,
  }) =>
      ParsedMediaName(
        title: title ?? this.title,
        year: year != null ? year() : this.year,
        season: season != null ? season() : this.season,
        episode: episode != null ? episode() : this.episode,
        episodeEnd: episodeEnd,
        episodeTitle: episodeTitle,
      );

  @override
  String toString() =>
      'ParsedMediaName($title${year != null ? ' ($year)' : ''}${isEpisode ? ' S${season ?? '-'}E$episode' : ''}'
      '${episodeEnd != null ? '-E$episodeEnd' : ''}${episodeTitle != null ? ' "$episodeTitle"' : ''})';

  @override
  bool operator ==(Object other) =>
      other is ParsedMediaName &&
      other.title == title &&
      other.year == year &&
      other.season == season &&
      other.episode == episode &&
      other.episodeEnd == episodeEnd &&
      other.episodeTitle == episodeTitle;

  @override
  int get hashCode => Object.hash(title, year, season, episode, episodeEnd, episodeTitle);
}

/// Words that only ever belong to the technical tail of a release name:
/// everything from the first of them on is not the title.
final _strongJunk = RegExp(
  r'\b(?:'
  // Resolution and dimensions.
  r'\d{3,4}p|\d{3,4}i|4k|8k|uhd|\d{3,4}x\d{3,4}|'
  // Where it came from.
  r'blu ?ray|bdrip|brrip|bd ?remux|remux|web ?dl|web ?rip|webrip|hdtv|pdtv|sdtv|dvd ?rip|dvd ?scr|dvd ?r|'
  r'hd ?rip|hd ?tv ?rip|tv ?rip|vhs ?rip|cam ?rip|hdcam|telesync|telecine|ts ?rip|screener|hddvd|'
  r'amzn|dsnp|hmax|atvp|pcok|'
  // Video.
  r'x ?26[45]|h ?26[45]|hevc|xvid|divx|av1|vp9|10 ?bit|12 ?bit|hdr10(?: ?plus|\+)?|dolby ?vision|'
  // Sound.
  r'aac(?: ?[257] ?[01])?|ac3|eac3|e ?ac ?3|ddp(?: ?[257] ?[01])?|dd ?[257] ?[01]|dts(?: ?hd| ?x| ?ma| ?es)?|truehd|atmos|'
  r'flac|lpcm'
  r')\b',
  caseSensitive: false,
);

/// Words that are junk in a release name's tail but could be a word of a
/// title ("The French Connection", "Real Steel"): they only count when they
/// run up to the strong junk, or end the name.
final _weakJunk = RegExp(
  r'\b(?:'
  r'hd|sd|fhd|qhd|web|bd|dvd\d?|r5|scr|nf|hulu|itunes|avc|mpeg ?2|vc ?1|8 ?bit|hdr|dv|dovi|sdr|hlg|imax|3d|hsbs|hou|'
  r'mp3|opus|pcm|[257] ?[01] ?ch|[257] ?[01]|stereo|mono|'
  r'proper|repack|rerip|real|internal|limited|extended(?: cut| edition)?|unrated|uncut|uncensored|remastered|'
  r'directors ?cut|director s cut|theatrical(?: cut)?|criterion|special ?edition|collectors ?edition|anniversary edition|'
  r'open ?matte|complete|multi|multisubs?|dual(?: ?audio)?|dubbed|subbed|vostfr|truefrench|french|german|ita|spa|nordic|'
  r'hardsub|hc|sub|subs|eng|retail|read ?nfo|nfo|ws|fs|pal|ntsc|custom'
  r')\b',
  caseSensitive: false,
);

/// Where the junk starts in [text], or its length when there is none: the
/// first strong junk word, moved back over the weak ones right before it. A
/// junk word at the very start is a title's word ("Complete Unknown").
int _junkStart(String text, {bool fromStart = false}) {
  final first = fromStart ? 0 : 1;
  var end = text.length;
  for (final match in _strongJunk.allMatches(text)) {
    if (match.start < first) continue;
    end = match.start;
    break;
  }
  final weak = _weakJunk.allMatches(text).where((match) => match.start >= first).toList();
  var moved = true;
  while (moved) {
    moved = false;
    for (final match in weak.reversed) {
      if (match.start >= end || match.end > end) continue;
      if (text.substring(match.end, end).replaceAll(RegExp(r'[\s\-]'), '').isEmpty) {
        end = match.start;
        moved = true;
        break;
      }
    }
  }
  return end;
}

/// A year a film could have: from the first films to next year.
bool _plausibleYear(int year) => year >= 1888 && year <= DateTime.now().year + 1;

bool _isYear(String digits) => digits.length == 4 && _plausibleYear(int.parse(digits));

final _yearPattern = RegExp(r'\b(1[89]\d{2}|20\d{2})\b');

/// "S01E02", "S1E2", "S01 E02", "S01E01E02", "S01E01-E02", "S01E01-02".
final _seasonEpisode = RegExp(
  r'\bs(\d{1,2})[ \-]?e(\d{1,4})(?:(?:[ \-]?e|-)(\d{1,4}))?(?!\d)',
  caseSensitive: false,
);

/// "1x02", "01x02-03".
final _crossEpisode = RegExp(r'\b(\d{1,2})x(\d{2,3})(?:-(\d{2,3}))?\b', caseSensitive: false);

/// "Season 1 Episode 2", "Season.01.Episode.02".
final _wordsEpisode = RegExp(r'\bseason ?(\d{1,2}) ?(?:-|,)? ?episode ?(\d{1,4})\b', caseSensitive: false);

/// "E05", "Ep 5", "Episode 5" with no season.
final _bareEpisode = RegExp(r'\b(?:e|ep ?|episode ?)(\d{1,4})\b', caseSensitive: false);

/// "Show - 12", "Show - 012v2": the anime way, an absolute number after a dash.
final _dashEpisode = RegExp(r' - (\d{1,4})(?:v\d)?(?= |$)');

/// A season folder: "Season 1", "Season 01", "S01", "Series 2", "Staffel 3".
final _seasonFolder = RegExp(r'^(?:season|series|staffel|saison|seizoen|temporada|stagione|s)[ ._-]?(\d{1,2})$',
    caseSensitive: false);

/// "Specials", "Season 0".
final _specialsFolder = RegExp(r'^specials?$', caseSensitive: false);

/// A file name that is a number and maybe a title: "01 - Pilot", "01", "1. Pilot".
final _leadingNumber = RegExp(r'^(\d{1,3})(?:[ .\-_]+(.*))?$');

/// What a file inside a film's own folder is called when its name says
/// nothing: the folder's name is the title then.
const _genericNames = {
  'movie',
  'film',
  'video',
  'feature',
  'main',
  'title',
  'title_t00',
  'title t00',
  'vts_01_1',
};

/// Reads a video file's [path] (or a bare file name) into a title, a year and
/// perhaps an episode's numbers.
ParsedMediaName parseMediaPath(String path) {
  final normalised = path.replaceAll('\\', '/');
  final fileName = p.posix.basenameWithoutExtension(normalised);
  final parts = p.posix.split(p.posix.dirname(normalised)).where((part) => part.isNotEmpty && part != '.').toList();
  final parent = parts.isNotEmpty ? parts.last : null;
  final grandParent = parts.length > 1 ? parts[parts.length - 2] : null;

  var parsed = parseMediaName(fileName);

  final seasonFromFolder = _seasonOfFolder(parent);
  final inSeasonFolder = seasonFromFolder != null;
  final showFolder = inSeasonFolder ? grandParent : parent;

  if (inSeasonFolder) {
    // "Show/Season 2/05 - Title.mkv", "Show/Season 2/E05.mkv", "Show/Season 2/Show S02E05.mkv".
    if (!parsed.isEpisode) {
      final leading = _leadingNumber.firstMatch(_spaced(fileName).trim());
      if (leading != null) {
        final rest = leading.group(2)?.trim();
        parsed = ParsedMediaName(
          title: '',
          season: seasonFromFolder,
          episode: int.parse(leading.group(1)!),
          episodeTitle: rest == null || rest.isEmpty ? null : _cleanTitle(rest),
        );
      } else {
        // A season folder holds episodes, whatever their names say.
        final bare = _bareEpisode.firstMatch(_spaced(fileName));
        if (bare != null) {
          parsed = ParsedMediaName(title: '', season: seasonFromFolder, episode: int.parse(bare.group(1)!));
        }
      }
    } else if (parsed.season == null) {
      parsed = parsed.copyWith(season: () => seasonFromFolder);
    }
    if (parsed.isEpisode && parsed.title.isEmpty && showFolder != null) {
      final show = parseMediaName(showFolder);
      parsed = parsed.copyWith(title: show.title, year: () => parsed.year ?? show.year);
    }
    return parsed;
  }

  if (parsed.isEpisode) {
    // "Show/S01E01.mkv": the show is the folder.
    if (parsed.title.isEmpty && showFolder != null) {
      final show = parseMediaName(showFolder);
      parsed = parsed.copyWith(title: show.title, year: () => parsed.year ?? show.year);
    }
    return parsed;
  }

  // A film. A name that says nothing ("movie.mkv") takes its folder's; a name
  // without a year takes the folder's year when the two agree on the title.
  if (parent != null) {
    final folder = parseMediaName(parent);
    final generic = parsed.title.isEmpty || _genericNames.contains(parsed.title.toLowerCase());
    if (generic && folder.title.isNotEmpty && !folder.isEpisode) {
      return ParsedMediaName(title: folder.title, year: folder.year ?? parsed.year);
    }
    if (parsed.year == null && folder.year != null && _sameTitle(parsed.title, folder.title)) {
      return parsed.copyWith(year: () => folder.year);
    }
  }
  return parsed;
}

int? _seasonOfFolder(String? folder) {
  if (folder == null) return null;
  final name = folder.trim();
  if (_specialsFolder.hasMatch(name)) return 0;
  final match = _seasonFolder.firstMatch(name);
  return match == null ? null : int.parse(match.group(1)!);
}

bool _sameTitle(String a, String b) => normaliseTitle(a) == normaliseTitle(b) && a.isNotEmpty;

/// Reads a bare name, without folders or extension.
ParsedMediaName parseMediaName(String rawName) {
  var name = rawName.trim();

  // A year in brackets is kept aside before the brackets go: "Title (2010)",
  // "Title [2010]".
  int? bracketYear;
  for (final match in RegExp(r'[\(\[\{]\s*(1[89]\d{2}|20\d{2})\s*[\)\]\}]').allMatches(name)) {
    final year = int.parse(match.group(1)!);
    if (_plausibleYear(year)) bracketYear ??= year;
  }
  // A leading group tag, "[SubsPlease] Title", then anything else in brackets.
  // A bracket that held the year marks where the title ended.
  final yearBracketAt = bracketYear == null
      ? -1
      : name.indexOf(RegExp(r'[\(\[\{]\s*' + bracketYear.toString() + r'\s*[\)\]\}]'));
  if (yearBracketAt > 0) {
    final before = name.substring(0, yearBracketAt);
    final after = name.substring(yearBracketAt).replaceFirst(RegExp(r'^[\(\[\{][^\)\]\}]*[\)\]\}]'), ' ');
    // What follows the year may still hold an episode's numbers.
    name = '$before $bracketYear $after';
  }
  name = name.replaceAll(RegExp(r'[\[\{][^\]\}]*[\]\}]'), ' ');
  name = name.replaceAll(RegExp(r'\([^\)]*\)'), ' ');

  final spaced = _spaced(name);

  // An episode first: its numbers are the strongest sign in a name.
  final episodeMatch = _firstEpisodeMatch(spaced);
  if (episodeMatch != null) {
    final before = spaced.substring(0, episodeMatch.start);
    final after = spaced.substring(episodeMatch.end);
    final head = _titleAndYear(before);
    final episodeTitle = _episodeTitle(after);
    return ParsedMediaName(
      title: head.title,
      year: head.year ?? bracketYear,
      season: episodeMatch.season,
      episode: episodeMatch.episode,
      episodeEnd: episodeMatch.episodeEnd,
      episodeTitle: episodeTitle,
    );
  }

  final head = _titleAndYear(spaced);
  return ParsedMediaName(title: head.title, year: head.year ?? bracketYear);
}

/// Dots and underscores between words become spaces, as release names use
/// them; "H.264" becomes "H 264", which the junk words know.
String _spaced(String name) => name
    .replaceAll(RegExp(r'[._]+'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

class _EpisodeMatch {
  _EpisodeMatch(this.start, this.end, this.season, this.episode, this.episodeEnd);
  final int start;
  final int end;
  final int? season;
  final int episode;
  final int? episodeEnd;
}

_EpisodeMatch? _firstEpisodeMatch(String name) {
  final candidates = <_EpisodeMatch>[];

  final se = _seasonEpisode.firstMatch(name);
  if (se != null) {
    final end = se.group(3) != null ? int.parse(se.group(3)!) : null;
    final episode = int.parse(se.group(2)!);
    candidates.add(_EpisodeMatch(
        se.start, se.end, int.parse(se.group(1)!), episode, end != null && end > episode ? end : null));
  }

  final words = _wordsEpisode.firstMatch(name);
  if (words != null) {
    candidates.add(_EpisodeMatch(words.start, words.end, int.parse(words.group(1)!), int.parse(words.group(2)!), null));
  }

  final cross = _crossEpisode.firstMatch(name);
  // Not a resolution ("1920x1080" has four digits either side, which the
  // pattern does not take anyway) and not where the name starts.
  if (cross != null && cross.start > 0) {
    final episode = int.parse(cross.group(2)!);
    final end = cross.group(3) != null ? int.parse(cross.group(3)!) : null;
    candidates.add(_EpisodeMatch(
        cross.start, cross.end, int.parse(cross.group(1)!), episode, end != null && end > episode ? end : null));
  }

  if (candidates.isNotEmpty) {
    candidates.sort((a, b) => a.start.compareTo(b.start));
    return candidates.first;
  }

  // Weaker signs, only before the junk starts: "Show E05", "Show - 12".
  final junkAt = _junkStart(name);
  final bare = _bareEpisode.firstMatch(name);
  if (bare != null && bare.start > 0 && bare.start < junkAt && !_isYear(bare.group(1)!)) {
    return _EpisodeMatch(bare.start, bare.end, null, int.parse(bare.group(1)!), null);
  }
  final dash = _dashEpisode.firstMatch(name);
  if (dash != null && dash.start > 0 && dash.start <= junkAt) {
    final number = int.parse(dash.group(1)!);
    // "Title - 1999": a year after a dash is the film's year, not episode 1999.
    if (!_isYear(dash.group(1)!)) {
      return _EpisodeMatch(dash.start, dash.end, null, number, null);
    }
  }
  return null;
}

/// The title is what comes before the year or the junk; the year is the last
/// plausible one before the junk that is not where the name starts ("2001 A
/// Space Odyssey 1968", "1917 2019").
({String title, int? year}) _titleAndYear(String text) {
  final junkAt = _junkStart(text);
  final searchable = text.substring(0, junkAt);

  RegExpMatch? yearMatch;
  for (final match in _yearPattern.allMatches(searchable)) {
    if (match.start == 0) continue;
    if (!_plausibleYear(int.parse(match.group(1)!))) continue;
    yearMatch = match;
  }

  final titleEnd = yearMatch?.start ?? junkAt;
  final title = _cleanTitle(text.substring(0, titleEnd));
  if (title.isEmpty && yearMatch == null) {
    // Junk from the start ("1080p.mkv"): nothing to call it by but the name.
    return (title: _cleanTitle(text), year: null);
  }
  return (title: title, year: yearMatch == null ? null : int.parse(yearMatch.group(1)!));
}

String? _episodeTitle(String after) {
  var text = after.trim();
  text = text.replaceFirst(RegExp(r'^[-–—:\s]+'), '');
  if (text.isEmpty) return null;
  text = text.substring(0, _junkStart(text, fromStart: true));
  final cleaned = _cleanTitle(text);
  if (cleaned.isEmpty) return null;
  // A year or a lone number is not a title.
  if (RegExp(r'^\d+$').hasMatch(cleaned)) return null;
  return cleaned;
}

String _cleanTitle(String text) {
  var title = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  // A release group stuck to the end ("Title-GROUP") or a dangling dash.
  title = title.replaceFirst(RegExp(r'[\s\-–—:,]+$'), '');
  title = title.replaceFirst(RegExp(r'^[\s\-–—:,]+'), '');
  return title.trim();
}

/// A title as compared with another: lower case, without accents,
/// punctuation, "&" spelled out and a leading article dropped.
String normaliseTitle(String title) {
  var text = title.toLowerCase();
  text = _stripAccents(text);
  text = text.replaceAll('&', ' and ');
  text = text.replaceAll(RegExp(r"['’`]"), '');
  text = text.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  text = text.replaceFirst(RegExp(r'^(the|a|an|de|het|een|der|die|das|le|la|les|el|los) '), '');
  return text.replaceAll(RegExp(r'\s+'), ' ');
}

const _accents = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'æ': 'ae', //
  'ç': 'c', 'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ì': 'i', 'í': 'i', //
  'î': 'i', 'ï': 'i', 'ñ': 'n', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', //
  'ö': 'o', 'ø': 'o', 'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ý': 'y', //
  'ÿ': 'y', 'ß': 'ss', 'œ': 'oe', 'š': 's', 'ž': 'z', 'č': 'c', 'ł': 'l',
};

String _stripAccents(String text) {
  final buffer = StringBuffer();
  for (final rune in text.runes) {
    final char = String.fromCharCode(rune);
    buffer.write(_accents[char] ?? char);
  }
  return buffer.toString();
}
