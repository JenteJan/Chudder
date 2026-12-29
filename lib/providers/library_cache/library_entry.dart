import 'dart:convert';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/library_search/library_sort.dart';

/// The names a library's things share - genres, studios, tags - each stored
/// once per library and referred to by its place in the list: a film's
/// "Science Fiction" is a 1, its twenty keyword tags twenty small numbers.
///
/// Only ever added to, so a number keeps meaning the same name for as long
/// as the library is kept.
class LibraryTerms {
  LibraryTerms([List<String>? names]) : names = names ?? [], stored = names?.length ?? 0 {
    for (var i = 0; i < this.names.length; i++) {
      _index[this.names[i]] = i;
    }
  }

  final List<String> names;
  final Map<String, int> _index = {};

  /// How many names there were when this was read, so a write knows what is
  /// new.
  final int stored;

  bool get changed => names.length != stored;

  int indexOf(String name) => _index[name] ??= (names..add(name)).length - 1;

  String? nameAt(Object? index) => index is int && index >= 0 && index < names.length ? names[index] : null;

  static LibraryTerms decode(String? text) {
    if (text == null || text.isEmpty) return LibraryTerms();
    try {
      final list = jsonDecode(text);
      if (list is List) return LibraryTerms(list.whereType<String>().toList());
    } catch (_) {}
    return LibraryTerms();
  }

  String encode() => jsonEncode(names);
}

/// Server fields kept as they are, under a short name of their own: what a
/// card of any kind draws - a film's, a show's, an episode's in Continue, an
/// album's - and what the filters and sorts read. Everything else - the
/// overview, streams, people, paths, provider ids - comes with the server's
/// answer behind the local one.
const _plain = <String, String>{
  'n': 'Name',
  'sn': 'SortName',
  'ot': 'OriginalTitle',
  't': 'Type',
  'y': 'ProductionYear',
  'cr': 'CommunityRating',
  'k': 'CriticRating',
  'o': 'OfficialRating',
  'cc': 'ChildCount',
  'rc': 'RecursiveItemCount',
  'ar': 'PrimaryImageAspectRatio',
  'st': 'Status',
  'pi': 'ParentId',
  'si': 'SeriesId',
  'sN': 'SeriesName',
  'se': 'SeasonId',
  'sa': 'SeasonName',
  'ix': 'IndexNumber',
  'ie': 'IndexNumberEnd',
  'px': 'ParentIndexNumber',
  'spt': 'SeriesPrimaryImageTag',
  'stt': 'SeriesThumbImageTag',
  'pbi': 'ParentBackdropItemId',
  'pti': 'ParentThumbItemId',
  'ptt': 'ParentThumbImageTag',
  'pli': 'ParentLogoItemId',
  'plt': 'ParentLogoImageTag',
  'ppi': 'ParentPrimaryImageItemId',
  'ppt': 'ParentPrimaryImageTag',
  'al': 'Album',
  'ai': 'AlbumId',
  'apt': 'AlbumPrimaryImageTag',
  'aa': 'AlbumArtist',
  'as': 'Artists',
  'mt': 'MediaType',
  'ct': 'CollectionType',
  'ch': 'ChannelId',
  'lt': 'LocationType',
  'pl': 'PlaylistItemId',
};

/// Dates, kept as whole seconds since 1970.
const _dates = <String, String>{'pd': 'PremiereDate', 'dc': 'DateCreated', 'dm': 'DateLastMediaAdded', 'ed': 'EndDate'};

/// Yes-or-no fields, kept only when yes.
const _flags = <String, String>{'f': 'IsFolder', 'cd': 'CanDelete', 'cl': 'CanDownload'};

/// The pictures a card can draw, by their tag: its poster, its wide picture,
/// a backdrop and its logo - the first of each, as the grid asks for them.
const _images = <String, String>{'i': 'Primary', 'th': 'Thumb', 'l': 'Logo'};

/// The blurs a card shows while its picture loads.
const _blurs = <String, String>{'ib': 'Primary', 'tb': 'Thumb'};

/// What the account has done with a thing.
const _userData = <String, String>{
  'p': 'Played',
  'f': 'IsFavorite',
  'c': 'PlayCount',
  't': 'PlaybackPositionTicks',
  '%': 'PlayedPercentage',
  'n': 'UnplayedItemCount',
};

Object? _seconds(Object? value) {
  if (value is! String) return null;
  final date = DateTime.tryParse(value);
  return date == null ? null : date.millisecondsSinceEpoch ~/ 1000;
}

String? _date(Object? seconds) =>
    seconds is int ? DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true).toIso8601String() : null;

/// [item] - one thing as the server sends it, in its own field names - as a
/// library keeps it: the fields of [_plain] and the rest, under short names,
/// without what is empty, its names of things in [terms]. Without its id,
/// which is the row's key, and without [libraryId] as its parent.
Map<String, Object?> compactItem(Map<String, dynamic> item, LibraryTerms terms, {String? libraryId}) {
  final out = <String, Object?>{};
  _plain.forEach((short, field) {
    final value = item[field];
    if (value == null || (value is String && value.isEmpty) || (value is List && value.isEmpty)) return;
    out[short] = value;
  });
  // Said again by the name, the kind, and by being in the library.
  if (out['ot'] == out['n']) out.remove('ot');
  if (out['n'] case final String name when out['sn'] == serverSortNameOf(name)) out.remove('sn');
  if (out['mt'] == _mediaTypeOf(out['t'])) out.remove('mt');
  if (libraryId != null && (out['pi'] == libraryId || _ownFolders.contains(out['t']))) out.remove('pi');
  for (final key in const ['cr', 'k']) {
    if (out[key] case final double value when value == value.roundToDouble()) out[key] = value.toInt();
  }
  if (out['lt'] == 'FileSystem') out.remove('lt');
  if (out['ar'] case final num ratio) out['ar'] = double.parse(ratio.toStringAsFixed(4));
  _dates.forEach((short, field) {
    final value = _seconds(item[field]);
    if (value != null) out[short] = value;
  });
  _flags.forEach((short, field) {
    if (item[field] == true) out[short] = 1;
  });
  final runtime = item['RunTimeTicks'];
  if (runtime is int && runtime > 0) out['r'] = runtime;

  final tags = item['ImageTags'];
  if (tags is Map) {
    _images.forEach((short, type) {
      final tag = tags[type];
      if (tag is String && tag.isNotEmpty) out[short] = tag;
    });
  }
  final backdrops = item['BackdropImageTags'];
  if (backdrops is List && backdrops.isNotEmpty && backdrops.first is String) out['b'] = backdrops.first;
  final parentBackdrops = item['ParentBackdropImageTags'];
  if (parentBackdrops is List && parentBackdrops.isNotEmpty && parentBackdrops.first is String) {
    out['pbt'] = parentBackdrops.first;
  }
  final blurs = item['ImageBlurHashes'];
  if (blurs is Map) {
    _blurs.forEach((short, type) {
      final byTag = blurs[type];
      if (byTag is! Map) return;
      // The blur of the picture the card draws: its own, or its show's.
      final tag = type == 'Primary' ? (out['i'] ?? out['spt'] ?? out['apt']) : (out['th'] ?? out['stt'] ?? out['ptt']);
      final hash = byTag[tag];
      if (hash is String && hash.isNotEmpty) out[short] = hash;
    });
  }

  List<int>? names(Object? value, String? Function(Object? entry)? nameOf) {
    if (value is! List || value.isEmpty) return null;
    final indexes = <int>[];
    for (final entry in value) {
      final name = nameOf != null ? nameOf(entry) : (entry is String ? entry : null);
      if (name != null && name.isNotEmpty) indexes.add(terms.indexOf(name));
    }
    return indexes.isEmpty ? null : indexes;
  }

  out['g'] = names(item['Genres'], null);
  out['s'] = names(
    item['Studios'],
    (entry) => entry is Map && entry['Name'] is String ? entry['Name'] as String : null,
  );
  out['tg'] = names(item['Tags'], null);
  out.removeWhere((_, value) => value == null);

  if (item['UserData'] case final Map<dynamic, dynamic> data) {
    final user = _compactUser(data);
    if (user.isNotEmpty) out['u'] = user;
  }
  return out;
}

/// What the account has done with a thing, from the server's field names.
Map<String, Object?> _compactUser(Map<dynamic, dynamic> data) {
  final user = <String, Object?>{};
  _userData.forEach((short, field) {
    final value = data[field];
    if (value == null || value == false || value == 0) return;
    // 50 and 50.0 are one percentage, whichever way it came: kept as two, an
    // unchanged thing would pass for a changed one at every sync.
    user[short] = switch (value) {
      true => 1,
      final double number when number == number.roundToDouble() => number.toInt(),
      _ => value,
    };
  });
  final last = _seconds(data['LastPlayedDate']);
  if (last != null) user['l'] = last;
  return user;
}

/// The kinds that sit in a folder of their own on the server, one per film
/// or show: their parent says nothing a card uses.
const _ownFolders = {'Movie', 'Series', 'BoxSet', 'MusicAlbum', 'Video', 'MusicVideo'};

/// The media type the server gives a thing of [type].
String? _mediaTypeOf(Object? type) => switch (type) {
  'Movie' || 'Episode' || 'Video' || 'MusicVideo' || 'Trailer' => 'Video',
  'Audio' || 'AudioBook' => 'Audio',
  _ => null,
};

/// The sort name the server makes of [name] when it has none set by hand, as
/// BaseItem.CreateSortName does with its default settings: lower case, the
/// words "the", "a" and "an" taken out, `,&-{}'` dropped, `.+%` made spaces,
/// and every run of digits padded to ten. Kept only where the server's
/// differs - so where this falls short, it costs a few bytes, nothing more.
String serverSortNameOf(String name) {
  var sortable = name.trim().toLowerCase();
  for (final word in const ['the', 'a', 'an']) {
    if (sortable.startsWith('$word ')) sortable = sortable.substring(word.length + 1);
    sortable = sortable.replaceAll(' $word ', ' ');
    if (sortable.endsWith(' $word')) sortable = sortable.substring(0, sortable.length - word.length - 1);
  }
  for (final char in const [',', '&', '-', '{', '}', "'"]) {
    sortable = sortable.replaceAll(char, '');
  }
  for (final char in const ['.', '+', '%']) {
    sortable = sortable.replaceAll(char, ' ');
  }
  return sortable.replaceAllMapped(_digits, (match) => match[0]!.padLeft(10, '0'));
}

final _digits = RegExp(r'\d+');

/// [compactItem]'s form of a thing back in the server's field names, enough
/// for the models a card is made of: on [serverId], with [id].
Map<String, dynamic> expandItem(
  String id,
  Map<String, dynamic> data,
  LibraryTerms terms, {
  String? serverId,
  String? libraryId,
}) {
  final out = <String, dynamic>{'Id': id, 'ServerId': ?serverId};
  _plain.forEach((short, field) {
    final value = data[short];
    if (value != null) out[field] = value;
  });
  out['OriginalTitle'] ??= out['Name'];
  if (out['Name'] case final String name) out['SortName'] ??= serverSortNameOf(name);
  if (_mediaTypeOf(out['Type']) case final type?) out['MediaType'] ??= type;
  if (libraryId != null) out['ParentId'] ??= libraryId;
  _dates.forEach((short, field) {
    final value = _date(data[short]);
    if (value != null) out[field] = value;
  });
  _flags.forEach((short, field) {
    if (data[short] == 1) out[field] = true;
  });
  out['IsFolder'] ??= false;
  if (data['r'] case final int runtime) out['RunTimeTicks'] = runtime;
  out['ImageTags'] = {
    for (final MapEntry(key: short, value: type) in _images.entries)
      if (data[short] case final String tag) type: tag,
  };
  if (data['b'] case final String tag) out['BackdropImageTags'] = [tag];
  if (data['pbt'] case final String tag) out['ParentBackdropImageTags'] = [tag];
  final blurs = <String, Map<String, String>>{};
  if (data['ib'] case final String hash) {
    final tag = data['i'] ?? data['spt'] ?? data['apt'];
    if (tag is String) blurs['Primary'] = {tag: hash};
  }
  if (data['tb'] case final String hash) {
    final tag = data['th'] ?? data['stt'] ?? data['ptt'];
    if (tag is String) blurs['Thumb'] = {tag: hash};
  }
  if (blurs.isNotEmpty) out['ImageBlurHashes'] = blurs;

  List<String>? names(Object? value) => value is List ? value.map(terms.nameAt).nonNulls.toList() : null;
  if (names(data['g']) case final genres?) out['Genres'] = genres;
  if (names(data['s']) case final studios?) {
    out['Studios'] = [
      for (final name in studios) {'Name': name},
    ];
  }
  if (names(data['tg']) case final tags?) out['Tags'] = tags;

  final user = data['u'];
  final userData = <String, dynamic>{'ItemId': id, 'Played': false, 'IsFavorite': false, 'PlayCount': 0};
  if (user is Map) {
    _userData.forEach((short, field) {
      final value = user[short];
      if (value == null) return;
      userData[field] = (field == 'Played' || field == 'IsFavorite') ? value == 1 : value;
    });
    if (_date(user['l']) case final last?) userData['LastPlayedDate'] = last;
  }
  out['UserData'] = userData;
  return out;
}

/// What the account has done with one thing, as the filters and sorts read it.
class LibraryUserData {
  const LibraryUserData({
    this.played = false,
    this.favourite = false,
    this.playCount = 0,
    this.positionTicks = 0,
    this.percentage,
    this.unplayed = 0,
    this.lastPlayed,
  });

  factory LibraryUserData.read(Object? value) {
    if (value is! Map) return const LibraryUserData();
    final last = value['l'];
    final percentage = value['%'];
    return LibraryUserData(
      played: value['p'] == 1,
      favourite: value['f'] == 1,
      playCount: value['c'] is int ? value['c'] as int : 0,
      positionTicks: value['t'] is int ? value['t'] as int : 0,
      percentage: percentage is num ? percentage.toDouble() : null,
      unplayed: value['n'] is int ? value['n'] as int : 0,
      lastPlayed: last is int ? DateTime.fromMillisecondsSinceEpoch(last * 1000, isUtc: true) : null,
    );
  }

  final bool played;
  final bool favourite;
  final int playCount;
  final int positionTicks;
  final double? percentage;
  final int unplayed;
  final DateTime? lastPlayed;

  /// Whether the server would say it was ever touched: something never played
  /// has no play count at all, and sorts ahead of one played and unmarked.
  bool get touched => played || favourite || playCount > 0 || lastPlayed != null || positionTicks > 0;
}

/// [UserItemDataDto] in [compactItem]'s short form.
Map<String, Object?> compactUserData(UserItemDataDto data) => _compactUser(data.toJson());

/// One thing of a library as it is kept on the device: its stored form,
/// [data], and what the filters, the sorts and the search read of it, read
/// once.
class LibraryEntry {
  LibraryEntry._(this.id, this.data, Map<String, dynamic> fields, LibraryTerms terms)
    : name = fields['n'] is String ? fields['n'] as String : '',
      type = fields['t'] is String ? fields['t'] as String : null,
      status = fields['st'] is String ? fields['st'] as String : null,
      isFolder = fields['f'] == 1,
      serverSortName = fields['sn'] is String
          ? fields['sn'] as String
          : fields['n'] is String
          ? serverSortNameOf(fields['n'] as String)
          : null,
      originalTitle = fields['ot'] is String ? fields['ot'] as String : null,
      year = fields['y'] is int ? fields['y'] as int : null,
      premiere = _time(fields['pd']),
      dateAdded = _time(fields['dc']),
      dateLastMediaAdded = _time(fields['dm']),
      runTimeTicks = fields['r'] is int ? fields['r'] as int : null,
      communityRating = fields['cr'] is num ? (fields['cr'] as num).toDouble() : null,
      criticRating = fields['k'] is num ? (fields['k'] as num).toDouble() : null,
      officialRating = fields['o'] is String ? fields['o'] as String : null,
      childCount = fields['cc'] is int ? fields['cc'] as int : null,
      genres = _names(fields['g'], terms),
      studios = _names(fields['s'], terms),
      tags = _names(fields['tg'], terms),
      userData = LibraryUserData.read(fields['u']);

  /// The entry [data] stores, or null where it is not something this version
  /// can read.
  static LibraryEntry? read(String id, String data, LibraryTerms terms) {
    try {
      final fields = jsonDecode(data);
      if (fields is! Map<String, dynamic>) return null;
      return LibraryEntry._(id, data, fields, terms);
    } catch (_) {
      return null;
    }
  }

  /// [item], as the server sent it, kept in [terms]' library.
  static LibraryEntry fromServer(Map<String, dynamic> item, LibraryTerms terms, {String? libraryId}) {
    final id = item['Id'] as String;
    final fields = compactItem(item, terms, libraryId: libraryId);
    return LibraryEntry._(id, jsonEncode(fields), fields, terms);
  }

  /// Whether [data] already says [user] of it. Looked for in the text as it
  /// is stored: a page has a hundred of them, and nearly all are as they were.
  bool saysOfUser(UserItemDataDto user) {
    final compact = compactUserData(user);
    return compact.isEmpty ? !data.contains('"u":') : data.contains('"u":${jsonEncode(compact)}');
  }

  /// The same thing with what the account has done with it now.
  LibraryEntry withUserData(UserItemDataDto user, LibraryTerms terms) {
    final fields = jsonDecode(data) as Map<String, dynamic>;
    final compact = compactUserData(user);
    if (compact.isEmpty) {
      fields.remove('u');
    } else {
      fields['u'] = compact;
    }
    return LibraryEntry._(id, jsonEncode(fields), fields, terms);
  }

  final String id;

  /// As stored: see [compactItem].
  final String data;

  final String name;

  /// The server's kind of thing: "Movie", "Series".
  final String? type;

  /// Of a show: "Continuing" or "Ended".
  final String? status;
  final bool isFolder;
  final String? serverSortName;
  final String? originalTitle;
  final int? year;
  final DateTime? premiere;
  final DateTime? dateAdded;
  final DateTime? dateLastMediaAdded;
  final int? runTimeTicks;
  final double? communityRating;
  final double? criticRating;
  final String? officialRating;
  final int? childCount;
  final List<String> genres;
  final List<String> studios;
  final List<String> tags;
  final LibraryUserData userData;

  /// The name as the server's search compares it: see [cleanSearchText].
  late final String cleanName = cleanSearchText(name);

  /// The name it sorts under and its name, both in lower case: every order's
  /// tie-breakers, and the whole of the order by name.
  late final LibrarySortKey nameKey = LibrarySortKey(
    null,
    null,
    sortNameFrom(serverSortName, name),
    name.toLowerCase(),
  );

  /// Works out what the search and the sorts read of the name, on the isolate
  /// the thing was read on rather than on the first letter typed.
  void prepare() {
    cleanName;
    nameKey;
  }

  /// The order by name, as a library opens.
  static int compareNames(LibraryEntry a, LibraryEntry b) => LibrarySorter.compareKeys(a.nameKey, b.nameKey);

  /// The server's answer as far as a card goes, on [serverId].
  BaseItemDto toDto(LibraryTerms terms, {String? serverId, String? libraryId}) => BaseItemDto.fromJson(
    expandItem(id, jsonDecode(data) as Map<String, dynamic>, terms, serverId: serverId, libraryId: libraryId),
  );

  static DateTime? _time(Object? seconds) =>
      seconds is int ? DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true) : null;

  static List<String> _names(Object? value, LibraryTerms terms) {
    if (value is! List || value.isEmpty) return const [];
    return value.map(terms.nameAt).nonNulls.toList(growable: false);
  }
}

/// [text] as Jellyfin compares names (StringExtensions.GetCleanValue): lower
/// case, without accents, and everything but letters and digits a space - so
/// "Spider-Man" is found by "spider man", and not by "spiderman".
String cleanSearchText(String text) {
  final lower = text.toLowerCase();
  final plain = _notAscii.hasMatch(lower)
      ? lower.split('').map((char) => _accents[char] ?? char).join().replaceAll(_combining, '')
      : lower;
  return plain.replaceAll(_notText, ' ').trim();
}

final _notAscii = RegExp(r'[^\x00-\x7f]');
final _combining = RegExp('[\u0300-\u036f]');
final _notText = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

const _accentGroups = {
  'a': 'àáâãäåāăą',
  'ae': 'æ',
  'c': 'çćĉċč',
  'd': 'ďđð',
  'e': 'èéêëēĕėęě',
  'g': 'ĝğġģ',
  'h': 'ĥħ',
  'i': 'ìíîïĩīĭįı',
  'j': 'ĵ',
  'k': 'ķ',
  'l': 'ĺļľŀł',
  'n': 'ñńņňŉ',
  'o': 'òóôõöøōŏő',
  'oe': 'œ',
  'r': 'ŕŗř',
  's': 'śŝşšș',
  'ss': 'ß',
  't': 'ţťŧț',
  'th': 'þ',
  'u': 'ùúûüũūŭůűų',
  'w': 'ŵ',
  'y': 'ýÿŷ',
  'z': 'źżž',
};

final Map<String, String> _accents = {
  for (final MapEntry(key: plain, value: accented) in _accentGroups.entries)
    for (final char in accented.split('')) char: plain,
};
