// A pretend Jellyfin server for the screen renders: a small but believable
// library (films with cast, a show with seasons and episodes, music, a
// collection, people, live TV) answered through the generated API, so the
// app's own providers fetch it and turn it into models the way they would
// from a real server.
//
// Every endpoint the screens are known to ask for is answered below; anything
// else is printed once (see [unanswered]) and left pending, so a screen that
// asks for something new shows a loading state instead of crashing.

import 'dart:async';

import 'package:chopper/chopper.dart' as chopper;
import 'package:http/http.dart' as http;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';

const serverId = 'srv';
const _tick = 10000000;

int _ticks(Duration d) => d.inMicroseconds * 10;

final _images = {'Primary': 'p1'};

// The app only draws a cast member's picture when the server sent hashes.
const _personHashes = BaseItemPerson$ImageBlurHashes(primary: {'p1': 'L6PZfSi_.AyE_3t7t7R**0o#DgR4'});

// ---------------------------------------------------------------- catalogue

class Catalogue {
  Catalogue() {
    _build();
  }

  final Map<String, BaseItemDto> byId = {};

  /// How long an endpoint takes to answer, for renders that reproduce the
  /// order a real server's answers arrive in (the item's full details after
  /// the list it was picked from, the related row after that). Null or zero
  /// answers at once, as every other render wants.
  Duration? Function(String endpoint, Map<Symbol, dynamic> args)? responseDelay;

  final List<BaseItemDto> views = [];

  /// When each thing was last saved on the server, for MinDateLastSaved: a
  /// thing with none was saved long ago. Set by a render that changes one.
  final Map<String, DateTime> savedAt = {};

  /// Every request answered, with its arguments, for renders that count
  /// what was asked.
  final List<(String, Map<Symbol, dynamic>)> requests = [];

  /// Whether the server is set to show the collection in place of the films it
  /// holds, in a list asked for with collections among its kinds.
  bool foldsCollections = false;

  /// Which requests for things fail, as with a server that cannot answer.
  /// Null for none.
  bool Function(String endpoint, Map<Symbol, dynamic> args)? fails;

  /// Saves [item] as the server would after a change: replaced, and saved now.
  void save(BaseItemDto item) {
    byId[item.id!] = item;
    savedAt[item.id!] = DateTime.now().toUtc();
  }

  /// What the collection holds. Four films; a render that needs a collection
  /// of several rows hands it more.
  List<String> collectionMembers = const ['movie-0', 'movie-4', 'movie-8', 'movie-12'];

  /// What each playlist holds, in its order. None, unless a render has some.
  final Map<String, List<String>> playlists = {};
  final List<BaseItemDto> people = [];

  List<BaseItemDto> get all => byId.values.toList();

  BaseItemDto get(String id) => byId[id]!;

  void _add(BaseItemDto item) => byId[item.id!] = item;

  static const _films = [
    (
      'The Lantern Keeper',
      2021,
      'Drama',
      'PG-13',
      128,
      7.8,
      91,
      'A lighthouse keeper on a forgotten island finds letters that were never meant to reach the mainland.',
    ),
    (
      'Northbound',
      2019,
      'Thriller',
      'R',
      112,
      7.1,
      84,
      'Two strangers share the last train out of a city that is going dark, one stop at a time.',
    ),
    (
      'Paper Satellites',
      2023,
      'Science Fiction',
      'PG-13',
      141,
      8.2,
      95,
      'A retired engineer builds a satellite out of salvage to reach her daughter on the far side of the world.',
    ),
    (
      'Small Hours',
      2018,
      'Comedy',
      'PG',
      96,
      6.6,
      72,
      'A night-shift baker, a lost tourist and a very determined cat try to make it to sunrise.',
    ),
    (
      'Iron Orchard',
      2020,
      'Western',
      'R',
      134,
      7.4,
      88,
      'A widow defends the last orchard in a valley bought up by the railroad.',
    ),
    (
      'The Quiet Coast',
      2022,
      'Mystery',
      'PG-13',
      118,
      7.0,
      80,
      'A podcast host returns to her hometown to solve the disappearance that made her famous.',
    ),
    (
      'Afterglow Avenue',
      2017,
      'Romance',
      'PG-13',
      105,
      6.9,
      77,
      'Every summer for ten years, two neighbours meet on the same rooftop for the same fireworks.',
    ),
    (
      'Deep Field',
      2024,
      'Science Fiction',
      'PG-13',
      152,
      8.5,
      97,
      'The crew of a deep-space telescope picks up a signal that is addressed to one of them by name.',
    ),
    (
      'Harbour Lights',
      2016,
      'Crime',
      'R',
      121,
      7.3,
      86,
      'A harbour pilot is pulled into the smuggling ring that killed his brother.',
    ),
    (
      'Wild Honey',
      2021,
      'Family',
      'G',
      89,
      6.4,
      70,
      'A girl and her grandfather go looking for the wild bees that vanished from their valley.',
    ),
    (
      'Glass Mountain',
      2015,
      'Adventure',
      'PG',
      127,
      7.6,
      90,
      'Three climbers attempt the one face of the mountain that has never been mapped.',
    ),
    (
      'Static',
      2023,
      'Horror',
      'R',
      99,
      6.2,
      61,
      'A late-night radio host starts receiving calls from listeners who died years ago.',
    ),
    (
      'Second Chair',
      2022,
      'Drama',
      'PG',
      110,
      7.7,
      89,
      'A gifted violinist is stuck as second chair until a new conductor changes everything.',
    ),
    (
      'The Long Weekend',
      2019,
      'Comedy',
      'PG-13',
      101,
      6.8,
      74,
      'Five old friends rent a cottage for one last weekend before the youngest moves abroad.',
    ),
    (
      'Copper Sky',
      2020,
      'Action',
      'PG-13',
      132,
      7.0,
      79,
      'A cargo pilot has to land a burning plane in the middle of a dust storm.',
    ),
    (
      'Murmuration',
      2024,
      'Documentary',
      'G',
      84,
      8.0,
      96,
      'One winter with the starlings of the marshes, filmed from the inside of the flock.',
    ),
    (
      'A Map of Rivers',
      2018,
      'Drama',
      'PG-13',
      115,
      7.2,
      83,
      'A cartographer retraces the river journey her father never came back from.',
    ),
    (
      'Neon Tide',
      2021,
      'Thriller',
      'R',
      119,
      6.9,
      75,
      'A diver salvaging a sunken casino finds the vault is not as empty as the insurers claimed.',
    ),
  ];

  static const _actors = [
    'Maya Lindqvist',
    'Tobias Reyes',
    'Ines Okafor',
    'Jonah Whitfield',
    'Clara Novak',
    'Samir Haddad',
    'Elodie Fournier',
    'Rafael Moreno',
    'Hana Sato',
    'Peter Vance',
  ];

  void _build() {
    views.addAll([
      const BaseItemDto(
        id: 'lib-movies',
        name: 'Movies',
        serverId: serverId,
        type: BaseItemKind.collectionfolder,
        collectionType: CollectionType.movies,
        imageTags: {'Primary': 'p1'},
        childCount: 18,
      ),
      const BaseItemDto(
        id: 'lib-shows',
        name: 'Shows',
        serverId: serverId,
        type: BaseItemKind.collectionfolder,
        collectionType: CollectionType.tvshows,
        imageTags: {'Primary': 'p1'},
        childCount: 5,
      ),
      const BaseItemDto(
        id: 'lib-music',
        name: 'Music',
        serverId: serverId,
        type: BaseItemKind.collectionfolder,
        collectionType: CollectionType.music,
        imageTags: {'Primary': 'p1'},
        childCount: 3,
      ),
      const BaseItemDto(
        id: 'lib-collections',
        name: 'Collections',
        serverId: serverId,
        type: BaseItemKind.collectionfolder,
        collectionType: CollectionType.boxsets,
        imageTags: {'Primary': 'p1'},
        childCount: 1,
      ),
    ]);
    for (final v in views) {
      _add(v);
    }

    for (final (i, name) in _actors.indexed) {
      final person = BaseItemDto(
        id: 'person-$i',
        name: name,
        serverId: serverId,
        type: BaseItemKind.person,
        imageTags: _images,
        overview:
            '$name is an actor known for quiet, physical performances and long collaborations with '
            'independent directors. Born in 198${i % 10}, they trained in theatre before moving to film.',
        premiereDate: DateTime(1980 + i, 3 + i % 9, 4 + i),
        productionLocations: const ['Rotterdam, Netherlands'],
      );
      people.add(person);
      _add(person);
    }

    for (final (i, f) in _films.indexed) {
      final (name, year, genre, rating, minutes, community, critic, overview) = f;
      final progress = switch (i) {
        0 => 42.0,
        2 => 68.0,
        5 => 15.0,
        8 => 81.0,
        _ => null,
      };
      final runtime = _ticks(Duration(minutes: minutes));
      _add(
        BaseItemDto(
          id: 'movie-$i',
          name: name,
          originalTitle: name,
          sortName: name,
          serverId: serverId,
          type: BaseItemKind.movie,
          mediaType: MediaType.video,
          parentId: 'lib-movies',
          productionYear: year,
          premiereDate: DateTime(year, 1 + i % 12, 10),
          dateCreated: DateTime(2026, 11, 28 - i),
          officialRating: rating,
          communityRating: community,
          criticRating: critic.toDouble(),
          runTimeTicks: runtime,
          overview: overview,
          taglines: const ['Some stories wait for the right night.'],
          genres: [genre, if (i.isEven) 'Drama'],
          genreItems: [
            NameGuidPair(name: genre, id: 'genre-$genre'),
            if (i.isEven) const NameGuidPair(name: 'Drama', id: 'genre-Drama'),
          ],
          studios: [NameGuidPair(name: i.isEven ? 'Northlight Pictures' : 'Harbour Films', id: 'studio-${i % 2}')],
          people: [
            BaseItemPerson(
              name: _actors[(i + 6) % _actors.length],
              id: 'person-${(i + 6) % _actors.length}',
              type: PersonKind.director,
              role: 'Director',
              primaryImageTag: 'p1',
              imageBlurHashes: _personHashes,
            ),
            for (var k = 0; k < 6; k++)
              BaseItemPerson(
                name: _actors[(i + k) % _actors.length],
                id: 'person-${(i + k) % _actors.length}',
                role: ['Ada', 'Captain Ross', 'The Keeper', 'Lena', 'Mr. Hale', 'Young Ada'][k],
                type: PersonKind.actor,
                primaryImageTag: 'p1',
                imageBlurHashes: _personHashes,
              ),
          ],
          imageTags: _images,
          backdropImageTags: const ['b1'],
          primaryImageAspectRatio: 2 / 3,
          canDownload: true,
          canDelete: true,
          userData: UserItemDataDto(
            isFavorite: i % 4 == 1,
            played: i % 5 == 3,
            playedPercentage: progress,
            playbackPositionTicks: progress == null ? 0 : (runtime * progress / 100).round(),
            lastPlayedDate: progress == null ? null : DateTime(2026, 11, 27 - i),
            key: 'movie-$i',
          ),
          mediaSources: [_source('movie-$i', runtime)],
          mediaStreams: _streams,
          chapters: [
            for (var c = 0; c < 6; c++)
              ChapterInfo(startPositionTicks: (runtime * c / 6).round(), name: 'Chapter ${c + 1}', imageTag: 'c$c'),
          ],
        ),
      );
    }

    // A show with three seasons, and four more shows.
    const shows = [
      (
        'The Night Ferry',
        2019,
        'Drama',
        'TV-14',
        'Every night the last ferry across the strait carries one passenger who should not be aboard.',
      ),
      (
        'Kitchen Garden',
        2021,
        'Reality',
        'TV-G',
        'Six amateur growers, one walled garden, and a year to fill a restaurant menu.',
      ),
      (
        'Signal Lost',
        2022,
        'Science Fiction',
        'TV-MA',
        'A mountain observatory goes silent, and the rescue team finds it running.',
      ),
      ('Overtime', 2020, 'Comedy', 'TV-14', 'The staff of a failing football club try everything except winning.'),
      ('Cold Archive', 2023, 'Crime', 'TV-MA', 'A records clerk reopens the cases nobody wanted solved.'),
    ];
    for (final (s, show) in shows.indexed) {
      final (name, year, genre, rating, overview) = show;
      final seasons = s == 0 ? 3 : 1 + s % 2;
      _add(
        BaseItemDto(
          id: 'show-$s',
          name: name,
          sortName: name,
          serverId: serverId,
          type: BaseItemKind.series,
          parentId: 'lib-shows',
          isFolder: true,
          productionYear: year,
          premiereDate: DateTime(year, 9, 1),
          dateCreated: DateTime(2026, 11, 26 - s),
          officialRating: rating,
          communityRating: 7.5 + s / 10,
          overview: overview,
          genres: [genre],
          genreItems: [NameGuidPair(name: genre, id: 'genre-$genre')],
          studios: const [NameGuidPair(name: 'Channel North', id: 'studio-tv')],
          status: s == 0 ? 'Continuing' : 'Ended',
          people: [
            for (var k = 0; k < 6; k++)
              BaseItemPerson(
                name: _actors[(s + k + 2) % _actors.length],
                id: 'person-${(s + k + 2) % _actors.length}',
                role: ['Captain Ilse', 'Deckhand Tom', 'The Passenger', 'Harbour Master', 'Marta', 'Inspector Lau'][k],
                type: PersonKind.actor,
                primaryImageTag: 'p1',
                imageBlurHashes: _personHashes,
              ),
          ],
          imageTags: _images,
          backdropImageTags: const ['b1'],
          childCount: seasons,
          recursiveItemCount: seasons * 8,
          userData: UserItemDataDto(
            isFavorite: s == 0,
            unplayedItemCount: s == 0 ? 13 : 8,
            playedPercentage: s == 0 ? 45 : 0,
            key: 'show-$s',
          ),
          canDownload: true,
        ),
      );
      for (var season = 1; season <= seasons; season++) {
        final seasonId = 'season-$s-$season';
        _add(
          BaseItemDto(
            id: seasonId,
            name: 'Season $season',
            serverId: serverId,
            type: BaseItemKind.season,
            isFolder: true,
            parentId: 'show-$s',
            seriesId: 'show-$s',
            seriesName: name,
            indexNumber: season,
            productionYear: year + season - 1,
            premiereDate: DateTime(year + season - 1, 9, 1),
            overview: 'Season $season of $name. $overview',
            imageTags: _images,
            seriesPrimaryImageTag: 'p1',
            parentBackdropItemId: 'show-$s',
            parentBackdropImageTags: const ['b1'],
            childCount: 8,
            userData: UserItemDataDto(
              played: s == 0 && season == 1,
              unplayedItemCount: s == 0 && season == 1 ? 0 : 8,
              key: seasonId,
            ),
          ),
        );
        for (var e = 1; e <= 8; e++) {
          final played = s == 0 && (season == 1 || (season == 2 && e < 3));
          final progress = s == 0 && season == 2 && e == 3 ? 37.0 : null;
          final runtime = _ticks(Duration(minutes: 44 + e));
          _add(
            BaseItemDto(
              id: 'ep-$s-$season-$e',
              name: const [
                'The Crossing',
                'Low Water',
                'Passenger Manifest',
                'Fog Bell',
                'The Lighthouse Men',
                'Night Shift',
                'Undertow',
                'Landfall',
              ][e - 1],
              serverId: serverId,
              type: BaseItemKind.episode,
              mediaType: MediaType.video,
              parentId: seasonId,
              seasonId: seasonId,
              seasonName: 'Season $season',
              seriesId: 'show-$s',
              seriesName: name,
              indexNumber: e,
              parentIndexNumber: season,
              productionYear: year + season - 1,
              premiereDate: DateTime(year + season - 1, 9, e * 7),
              dateCreated: DateTime(2026, 11, 20 - e),
              officialRating: rating,
              communityRating: 7 + e / 10,
              runTimeTicks: runtime,
              overview:
                  'The crew of the ferry faces a storm, a stowaway and a secret in the hold. Episode $e of '
                  'season $season.',
              imageTags: _images,
              seriesPrimaryImageTag: 'p1',
              parentBackdropItemId: 'show-$s',
              parentBackdropImageTags: const ['b1'],
              parentThumbItemId: 'show-$s',
              primaryImageAspectRatio: 16 / 9,
              canDownload: true,
              userData: UserItemDataDto(
                played: played,
                playedPercentage: progress,
                playbackPositionTicks: progress == null ? 0 : (runtime * progress / 100).round(),
                lastPlayedDate: progress == null ? null : DateTime(2026, 11, 27),
                key: 'ep-$s-$season-$e',
              ),
              mediaSources: [_source('ep-$s-$season-$e', runtime)],
              mediaStreams: _streams,
            ),
          );
        }
      }
    }

    // Music: artists, albums, tracks.
    const artists = ['The Paper Lanterns', 'Ama Osei', 'Northern Static'];
    for (final (a, artist) in artists.indexed) {
      _add(
        BaseItemDto(
          id: 'artist-$a',
          name: artist,
          serverId: serverId,
          type: BaseItemKind.musicartist,
          parentId: 'lib-music',
          isFolder: true,
          overview: '$artist make warm, unhurried records in a converted church outside the city.',
          genres: const ['Indie'],
          imageTags: _images,
          backdropImageTags: const ['b1'],
          childCount: 2,
        ),
      );
      for (var al = 0; al < 2; al++) {
        final albumId = 'album-$a-$al';
        final albumName = const [
          'Harbour Songs',
          'Late Bloom',
          'Weathervane',
          'Open Water',
          'Kites',
          'Field Notes',
        ][a * 2 + al];
        _add(
          BaseItemDto(
            id: albumId,
            name: albumName,
            serverId: serverId,
            type: BaseItemKind.musicalbum,
            parentId: 'lib-music',
            isFolder: true,
            albumArtist: artist,
            albumArtists: [NameGuidPair(name: artist, id: 'artist-$a')],
            artists: [artist],
            artistItems: [NameGuidPair(name: artist, id: 'artist-$a')],
            productionYear: 2018 + a + al,
            premiereDate: DateTime(2018 + a + al, 4, 1),
            genres: const ['Indie'],
            imageTags: _images,
            childCount: 9,
            runTimeTicks: _ticks(const Duration(minutes: 38)),
            dateCreated: DateTime(2026, 11, 25 - a),
            userData: UserItemDataDto(isFavorite: a == 0 && al == 0, key: albumId),
          ),
        );
        for (var t = 1; t <= 9; t++) {
          _add(
            BaseItemDto(
              id: 'track-$a-$al-$t',
              name: const [
                'First Light',
                'Tidewater',
                'A Room With No Clock',
                'Paper Boats',
                'Slow Return',
                'Ember',
                'Coastline',
                'Static Bloom',
                'Goodnight, Harbour',
              ][t - 1],
              serverId: serverId,
              type: BaseItemKind.audio,
              mediaType: MediaType.audio,
              parentId: albumId,
              albumId: albumId,
              album: albumName,
              albumArtist: artist,
              artists: [artist],
              artistItems: [NameGuidPair(name: artist, id: 'artist-$a')],
              albumPrimaryImageTag: 'p1',
              // Jellyfin's own sort name for a track leads with its number.
              sortName: '${t.toString().padLeft(4, '0')} - track',
              indexNumber: t,
              parentIndexNumber: 1,
              runTimeTicks: _ticks(Duration(minutes: 3, seconds: 10 + t * 13)),
              userData: UserItemDataDto(isFavorite: t == 2, key: 'track-$a-$al-$t'),
            ),
          );
        }
      }
    }

    // A collection of four films.
    _add(
      BaseItemDto(
        id: 'boxset-0',
        name: 'The Northlight Collection',
        sortName: 'The Northlight Collection',
        serverId: serverId,
        type: BaseItemKind.boxset,
        parentId: 'lib-collections',
        isFolder: true,
        overview: 'Four films from Northlight Pictures, restored and collected together for the first time.',
        imageTags: _images,
        backdropImageTags: const ['b1'],
        childCount: 4,
        productionYear: 2015,
        userData: const UserItemDataDto(key: 'boxset-0'),
      ),
    );

    // Live TV channels.
    for (var c = 0; c < 8; c++) {
      _add(
        BaseItemDto(
          id: 'ch-$c',
          name: const [
            'North One',
            'Harbour TV',
            'Coast News',
            'Film Four',
            'Kids Club',
            'Sport Plus',
            'Docs',
            'Music Box',
          ][c],
          serverId: serverId,
          type: BaseItemKind.tvchannel,
          channelNumber: '${c + 1}',
          number: '${c + 1}',
          imageTags: _images,
          mediaType: MediaType.video,
          userData: UserItemDataDto(isFavorite: c < 2, key: 'ch-$c'),
        ),
      );
    }
  }

  static const _streams = [
    MediaStream(
      type: MediaStreamType.video,
      index: 0,
      codec: 'hevc',
      width: 3840,
      height: 1608,
      displayTitle: '4K HEVC HDR10',
      videoRange: VideoRange.hdr,
      videoRangeType: VideoRangeType.hdr10,
      bitRate: 24000000,
      averageFrameRate: 23.976,
      isDefault: true,
    ),
    MediaStream(
      type: MediaStreamType.audio,
      index: 1,
      codec: 'eac3',
      language: 'eng',
      channels: 6,
      channelLayout: '5.1',
      displayTitle: 'English - Dolby Digital+ - 5.1 - Default',
      isDefault: true,
    ),
    MediaStream(
      type: MediaStreamType.audio,
      index: 2,
      codec: 'aac',
      language: 'nld',
      channels: 2,
      displayTitle: 'Dutch - AAC - Stereo',
    ),
    MediaStream(
      type: MediaStreamType.subtitle,
      index: 3,
      codec: 'subrip',
      language: 'eng',
      displayTitle: 'English - SUBRIP',
      isTextSubtitleStream: true,
    ),
    MediaStream(
      type: MediaStreamType.subtitle,
      index: 4,
      codec: 'subrip',
      language: 'nld',
      displayTitle: 'Dutch - SUBRIP',
      isTextSubtitleStream: true,
    ),
  ];

  static MediaSourceInfo _source(String id, int runtime) => MediaSourceInfo(
    id: id,
    name: '2160p HDR',
    protocol: MediaProtocol.file,
    type: MediaSourceType.$default,
    container: 'mkv',
    size: 18 * 1024 * 1024 * 1024,
    runTimeTicks: runtime,
    bitrate: 25000000,
    supportsDirectPlay: true,
    supportsDirectStream: true,
    supportsTranscoding: true,
    mediaStreams: _streams,
    defaultAudioStreamIndex: 1,
  );

  List<BaseItemDto> childrenOf(String parentId, {bool recursive = false}) {
    final direct = all.where((item) => item.parentId == parentId).toList();
    if (!recursive) return direct;
    return [
      for (final item in direct) ...[item, ...childrenOf(item.id!, recursive: true)],
    ];
  }

  List<BaseItemDto> get resumable =>
      all.where((item) => (item.userData?.playedPercentage ?? 0) > 0 && item.type != BaseItemKind.series).toList()
        ..sort(
          (a, b) => (b.userData?.lastPlayedDate ?? DateTime(0)).compareTo(a.userData?.lastPlayedDate ?? DateTime(0)),
        );

  /// Two shows with a Specials season, for the renders about missing
  /// specials; added on demand, so every other render keeps its catalogue.
  ///
  /// `show-specials-missing`: a season of three episodes, the third missing,
  /// and specials the library has none of. `show-specials-some`: a season of
  /// three, and one special present beside one missing.
  void addSpecialsShows() {
    BaseItemDto episode(String show, int season, int index, String name, {bool missing = false}) => BaseItemDto(
          id: 'ep-$show-$season-$index',
          name: name,
          serverId: serverId,
          type: BaseItemKind.episode,
          mediaType: MediaType.video,
          parentId: 'season-$show-$season',
          seasonId: 'season-$show-$season',
          seasonName: season == 0 ? 'Specials' : 'Season $season',
          seriesId: show,
          seriesName: show,
          indexNumber: index,
          parentIndexNumber: season,
          premiereDate: DateTime(2020, 1, index),
          runTimeTicks: _ticks(const Duration(minutes: 30)),
          locationType: missing ? LocationType.virtual : LocationType.filesystem,
          imageTags: _images,
          userData: UserItemDataDto(played: false, key: 'ep-$show-$season-$index'),
          mediaSources: missing ? null : [_source('ep-$show-$season-$index', _ticks(const Duration(minutes: 30)))],
        );
    BaseItemDto season(String show, int number) => BaseItemDto(
          id: 'season-$show-$number',
          name: number == 0 ? 'Specials' : 'Season $number',
          serverId: serverId,
          type: BaseItemKind.season,
          isFolder: true,
          parentId: show,
          seriesId: show,
          indexNumber: number,
          imageTags: _images,
          userData: UserItemDataDto(key: 'season-$show-$number'),
        );
    for (final (show, title) in const [
      ('show-specials-missing', 'Harbour Lights'),
      ('show-specials-some', 'Tidewater'),
    ]) {
      _add(
        BaseItemDto(
          id: show,
          name: title,
          sortName: title,
          serverId: serverId,
          type: BaseItemKind.series,
          parentId: 'lib-shows',
          isFolder: true,
          productionYear: 2020,
          status: 'Ended',
          imageTags: _images,
          childCount: 2,
          userData: UserItemDataDto(key: show),
        ),
      );
      _add(season(show, 0));
      _add(season(show, 1));
      _add(episode(show, 1, 1, 'Pilot Light'));
      _add(episode(show, 1, 2, 'Slack Tide'));
      _add(episode(show, 1, 3, 'Lost Reel', missing: true));
    }
    _add(episode('show-specials-missing', 0, 1, 'Behind the Breakwater', missing: true));
    _add(episode('show-specials-missing', 0, 2, 'Christmas at the Quay', missing: true));
    _add(episode('show-specials-some', 0, 1, 'Making Tidewater'));
    _add(episode('show-specials-some', 0, 2, 'The Lost Pilot', missing: true));
  }
}

// ---------------------------------------------------------------- the API

chopper.Response<T> _ok<T>(T body) => chopper.Response<T>(http.Response('', 200), body);

/// The delay [Catalogue.responseDelay] gave the request being answered.
Duration? _answerDelay;

Future<chopper.Response<T>> _f<T>(T body) {
  final delay = _answerDelay;
  if (delay == null || delay <= Duration.zero) return Future.value(_ok<T>(body));
  return Future.delayed(delay, () => _ok<T>(body));
}

/// Endpoints asked for that nothing answers, printed once each.
final Set<String> unanswered = {};

class ScreenFakeApi implements JellyfinOpenApi {
  ScreenFakeApi(this.cat);

  final Catalogue cat;

  /// Folder.CollapseBoxSetItems, as far as the app's requests go.
  static bool _mayFold(Map<Symbol, dynamic> a) {
    final types = a[#includeItemTypes] as List<BaseItemKind>? ?? const [];
    final sorts = a[#sortBy] as List<ItemSortBy>? ?? const [];
    bool given(Symbol name) => switch (a[name]) {
      null => false,
      final List<Object?> list => list.isNotEmpty,
      final String text => text.isNotEmpty,
      _ => true,
    };
    return a[#collapseBoxSetItems] != false &&
        a[#recursive] == true &&
        types.contains(BaseItemKind.movie) &&
        !sorts.contains(ItemSortBy.communityrating) &&
        !sorts.contains(ItemSortBy.runtime) &&
        ![
          #ids, #searchTerm, #isFavorite, #isPlayed, #filters, #genres, #genreIds, #studioIds, #years, #tags, //
          #officialRatings, #personIds, #minCommunityRating, #minCriticRating, #studios,
        ].any(given);
  }

  BaseItemDtoQueryResult _page(List<BaseItemDto> items, Map<Symbol, dynamic> a) {
    final start = (a[#startIndex] as int?) ?? 0;
    final limit = a[#limit] as int?;
    final total = items.length;
    var page = items.skip(start).toList();
    if (limit != null && page.length > limit) page = page.take(limit).toList();
    return BaseItemDtoQueryResult(items: page, totalRecordCount: total, startIndex: start);
  }

  List<BaseItemDto> _query(Map<Symbol, dynamic> a) {
    final ids = a[#ids] as List<String>?;
    if (ids != null && ids.isNotEmpty) return [for (final id in ids) ?cat.byId[id]];
    final parentId = a[#parentId] as String?;
    final recursive = a[#recursive] == true;
    var items = parentId == null || parentId.isEmpty
        ? cat.all.where((i) => i.type != BaseItemKind.collectionfolder).toList()
        : parentId == 'boxset-0'
        ? [for (final id in cat.collectionMembers) cat.get(id)]
        : cat.childrenOf(parentId, recursive: recursive);
    final types = a[#includeItemTypes] as List<BaseItemKind>?;
    if (types != null && types.isNotEmpty) items = items.where((i) => types.contains(i.type)).toList();
    final exclude = a[#excludeItemTypes] as List<BaseItemKind>?;
    if (exclude != null && exclude.isNotEmpty) items = items.where((i) => !exclude.contains(i.type)).toList();
    final filters = (a[#filters] as List<ItemFilter>?) ?? const [];
    if (a[#isFavorite] == true || filters.contains(ItemFilter.isfavorite)) {
      items = items.where((i) => i.userData?.isFavorite == true).toList();
    }
    if (filters.contains(ItemFilter.isresumable)) {
      items = items.where((i) => (i.userData?.playedPercentage ?? 0) > 0).toList();
    }
    if (a[#isPlayed] == false || filters.contains(ItemFilter.isunplayed)) {
      items = items.where((i) => i.userData?.played != true).toList();
    }
    final savedSince = a[#minDateLastSaved] as DateTime?;
    if (savedSince != null) {
      items = items.where((i) => !(cat.savedAt[i.id] ?? DateTime.utc(2000)).isBefore(savedSince)).toList();
    }
    final years = a[#years] as List<int>?;
    if (years != null && years.isNotEmpty) items = items.where((i) => years.contains(i.productionYear)).toList();
    final tags = a[#tags] as List<String>?;
    if (tags != null && tags.isNotEmpty) items = items.where((i) => i.tags?.any(tags.contains) ?? false).toList();
    final studioIds = a[#studioIds] as List<String>?;
    if (studioIds != null && studioIds.isNotEmpty) {
      items = items.where((i) => i.studios?.any((s) => studioIds.contains(s.id)) ?? false).toList();
    }
    final studios = a[#studios] as List<String>?;
    if (studios != null && studios.isNotEmpty) {
      items = items.where((i) => i.studios?.any((s) => studios.contains(s.name)) ?? false).toList();
    }
    final score = a[#minCommunityRating] as double?;
    if (score != null) items = items.where((i) => (i.communityRating ?? 0) >= score).toList();
    final critics = a[#minCriticRating] as double?;
    if (critics != null) items = items.where((i) => (i.criticRating ?? 0) >= critics).toList();
    final ratings = a[#officialRatings] as List<String>?;
    if (ratings != null && ratings.isNotEmpty) {
      items = items.where((i) => ratings.contains(i.officialRating)).toList();
    }
    final search = (a[#searchTerm] as String?)?.toLowerCase();
    if (search != null && search.isNotEmpty) {
      items = items.where((i) => (i.name ?? '').toLowerCase().contains(search)).toList();
    }
    final personIds = a[#personIds] as List<String>?;
    if (personIds != null && personIds.isNotEmpty) {
      items = items.where((i) => i.people?.any((p) => personIds.contains(p.id)) ?? false).toList();
    }
    final genres = a[#genres] as List<String>?;
    if (genres != null && genres.isNotEmpty) {
      items = items.where((i) => i.genres?.any(genres.contains) ?? false).toList();
    }
    if (cat.foldsCollections && _mayFold(a)) {
      // As the server does it: the films it found, then the collections that
      // hold one of them in their place, then the names.
      final behind = cat.collectionMembers.toSet();
      final holds = items.any((i) => behind.contains(i.id));
      items = [
        for (final item in items)
          if (!behind.contains(item.id)) item,
        if (holds) cat.get('boxset-0'),
      ];
    }
    final startsWith = a[#nameStartsWith] as String?;
    if (startsWith != null && startsWith.isNotEmpty) {
      items = items.where((i) => (i.name ?? '').toLowerCase().startsWith(startsWith.toLowerCase())).toList();
    }
    final sortBy = (a[#sortBy] as List<ItemSortBy>?) ?? const [];
    int byIndex(BaseItemDto x, BaseItemDto y) => ((x.parentIndexNumber ?? 0) * 1000 + (x.indexNumber ?? 0)).compareTo(
      (y.parentIndexNumber ?? 0) * 1000 + (y.indexNumber ?? 0),
    );
    for (final key in sortBy) {
      if (key == ItemSortBy.sortname || key == ItemSortBy.name) {
        items.sort((x, y) => (x.sortName ?? x.name ?? '').compareTo(y.sortName ?? y.name ?? ''));
      } else if (key == ItemSortBy.datecreated) {
        items.sort((x, y) => (y.dateCreated ?? DateTime(0)).compareTo(x.dateCreated ?? DateTime(0)));
      } else if (key == ItemSortBy.indexnumber || key == ItemSortBy.parentindexnumber) {
        items.sort(byIndex);
      } else if (key == ItemSortBy.seriesdateplayed) {
        // A show by when an episode of it was last played; never, first.
        final last = <String, DateTime>{};
        for (final episode in cat.all) {
          final show = episode.seriesId;
          final played = episode.userData?.lastPlayedDate;
          if (episode.type != BaseItemKind.episode || show == null || played == null) continue;
          if (last[show] == null || played.isAfter(last[show]!)) last[show] = played;
        }
        items.sort((x, y) => (last[x.id] ?? DateTime(0)).compareTo(last[y.id] ?? DateTime(0)));
      } else {
        continue;
      }
      break;
    }
    if ((a[#sortOrder] as List<SortOrder>?)?.firstOrNull == SortOrder.descending &&
        !sortBy.contains(ItemSortBy.datecreated)) {
      items = items.reversed.toList();
    }
    return items;
  }

  List<BaseItemDto> _episodes(String seriesId, String? seasonId) {
    final eps =
        cat.all
            .where(
              (i) =>
                  i.type == BaseItemKind.episode &&
                  i.seriesId == seriesId &&
                  (seasonId == null || i.seasonId == seasonId),
            )
            .toList()
          ..sort(
            (a, b) =>
                (a.parentIndexNumber! * 100 + a.indexNumber!).compareTo(b.parentIndexNumber! * 100 + b.indexNumber!),
          );
    return eps;
  }

  BaseItemDto _withChildCounts(BaseItemDto item) => item;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString().replaceAll('Symbol("', '').replaceAll('")', '');
    final a = invocation.namedArguments;
    _answerDelay = cat.responseDelay?.call(name, a);
    cat.requests.add((name, a));
    try {
      return _answer(name, a, invocation);
    } finally {
      _answerDelay = null;
    }
  }

  dynamic _answer(String name, Map<Symbol, dynamic> a, Invocation invocation) {
    switch (name) {
      case 'client':
        return null;
      case 'userViewsGet':
        return _f(BaseItemDtoQueryResult(items: cat.views, totalRecordCount: cat.views.length));
      case 'usersUserIdItemsGet':
      case 'itemsGet':
        if (cat.fails?.call(name, a) ?? false) {
          return Future.value(chopper.Response<BaseItemDtoQueryResult>(http.Response('', 503), null));
        }
        return _f(_page(_query(a), a));
      case 'userFavoriteItemsItemIdPost':
      case 'userFavoriteItemsItemIdDelete':
      case 'userPlayedItemsItemIdPost':
      case 'userPlayedItemsItemIdDelete':
        final item = cat.get(a[#itemId] as String);
        final before = item.userData ?? const UserItemDataDto();
        final on = name.endsWith('Post');
        final data = name.startsWith('userFavorite') ? before.copyWith(isFavorite: on) : before.copyWith(played: on);
        cat.save(item.copyWith(userData: data));
        return _f(data);
      case 'usersUserIdItemsLatestGet':
        final parentId = a[#parentId] as String?;
        var items = parentId == null ? cat.all : cat.childrenOf(parentId, recursive: true);
        items =
            items
                .where((i) => const [BaseItemKind.movie, BaseItemKind.series, BaseItemKind.musicalbum].contains(i.type))
                .toList()
              ..sort((x, y) => (y.dateCreated ?? DateTime(0)).compareTo(x.dateCreated ?? DateTime(0)));
        return _f<List<BaseItemDto>>(items.take((a[#limit] as int?) ?? 16).toList());
      case 'userItemsResumeGet':
        var items = cat.resumable;
        final parentId = a[#parentId] as String?;
        if (parentId != null) {
          final under = cat.childrenOf(parentId, recursive: true).map((i) => i.id).toSet();
          items = items.where((i) => under.contains(i.id)).toList();
        }
        final types = a[#includeItemTypes] as List<BaseItemKind>?;
        if (types != null && types.isNotEmpty) items = items.where((i) => types.contains(i.type)).toList();
        return _f(_page(items, a));
      case 'showsNextUpGet':
        final seriesId = a[#seriesId] as String?;
        final next = [
          cat.get('ep-0-2-4'),
          cat.get('ep-1-1-1'),
          cat.get('ep-2-1-2'),
          cat.get('ep-3-1-1'),
          cat.get('ep-4-1-3'),
        ].where((e) => seriesId == null || e.seriesId == seriesId).toList();
        return _f(_page(next, a));
      case 'showsSeriesIdSeasonsGet':
        final seriesId = a[#seriesId] as String;
        final seasons = cat.all.where((i) => i.type == BaseItemKind.season && i.seriesId == seriesId).toList()
          ..sort((x, y) => x.indexNumber!.compareTo(y.indexNumber!));
        return _f(BaseItemDtoQueryResult(items: seasons, totalRecordCount: seasons.length));
      case 'showsSeriesIdEpisodesGet':
        final eps = _episodes(a[#seriesId] as String, a[#seasonId] as String?);
        return _f(_page(eps, a));
      case 'itemsItemIdGet':
        final item = cat.byId[a[#itemId]];
        if (item == null) return Future.value(chopper.Response<BaseItemDto>(http.Response('', 404), null));
        return _f(_withChildCounts(item));
      case 'itemsItemIdSimilarGet':
        final id = a[#itemId] as String?;
        final source = cat.byId[id];
        final similar = cat.all
            .where((i) => i.type == source?.type && i.id != id)
            .take((a[#limit] as int?) ?? 12)
            .toList();
        return _f(BaseItemDtoQueryResult(items: similar, totalRecordCount: similar.length));
      case 'itemsItemIdSpecialFeaturesGet':
        return _f<List<BaseItemDto>>([]);
      case 'itemsItemIdLocalTrailersGet':
        return _f<List<BaseItemDto>>([]);
      case 'personsGet':
        return _f(_page(cat.people, a));
      case 'genresGet':
        final genres = {for (final i in cat.all) ...?i.genres}.toList()..sort();
        return _f(
          _page([
            for (final g in genres) BaseItemDto(id: 'genre-$g', name: g, type: BaseItemKind.genre, serverId: serverId),
          ], a),
        );
      case 'studiosGet':
        return _f(
          _page([
            const BaseItemDto(
              id: 'studio-0',
              name: 'Northlight Pictures',
              type: BaseItemKind.studio,
              serverId: serverId,
            ),
            const BaseItemDto(id: 'studio-1', name: 'Harbour Films', type: BaseItemKind.studio, serverId: serverId),
          ], a),
        );
      case 'moviesRecommendationsGet':
        return _f<List<RecommendationDto>>([
          RecommendationDto(
            baselineItemName: 'The Lantern Keeper',
            recommendationType: RecommendationType.similartorecentlyplayed,
            items: [for (var i = 3; i < 11; i++) cat.get('movie-$i')],
          ),
        ]);
      case 'itemsFilters2Get':
        return _f(
          QueryFilters(
            genres: [
              for (final g in {for (final i in cat.all) ...?i.genres}) NameGuidPair(name: g, id: 'genre-$g'),
            ],
            tags: const ['4K', 'Criterion', 'Festival'],
          ),
        );
      case 'itemsFiltersGet':
        return _f(
          QueryFiltersLegacy(
            genres: [
              for (final g in {for (final i in cat.all) ...?i.genres}) g,
            ],
            officialRatings: const ['G', 'PG', 'PG-13', 'R'],
            years: const [2015, 2016, 2017, 2018, 2019, 2020, 2021, 2022, 2023, 2024],
            tags: const ['4K', 'Festival'],
          ),
        );
      case 'yearsGet':
        return _f(
          _page([
            for (var y = 2024; y >= 2015; y--)
              BaseItemDto(id: 'year-$y', name: '$y', type: BaseItemKind.year, serverId: serverId),
          ], a),
        );
      case 'itemsCountsGet':
        return _f(
          const ItemCounts(
            movieCount: 18,
            seriesCount: 5,
            episodeCount: 56,
            albumCount: 6,
            songCount: 54,
            artistCount: 3,
            bookCount: 0,
            boxSetCount: 1,
            programCount: 0,
            trailerCount: 0,
            musicVideoCount: 0,
            itemCount: 140,
          ),
        );
      case 'liveTvChannelsGet':
        final channels = cat.all.where((i) => i.type == BaseItemKind.tvchannel).toList();
        return _f(_page(channels, a));
      case 'liveTvProgramsGet':
        // Only the channels asked for: a guide row asks for its own channel,
        // and every channel's programmes in one row would overlap.
        final channelIds = a[#channelIds] as List<String>?;
        final programs = _programs().where((p) => channelIds == null || channelIds.contains(p.channelId)).toList();
        return _f(BaseItemDtoQueryResult(items: programs, totalRecordCount: programs.length));
      case 'usersMeGet':
        // The signed-in account's own policy (see screenAccount): without one
        // the app's refresh of the user took downloading away, and the nav
        // dropped its Downloads entry on the pages opened after Home.
        return _f(
          const UserDto(
            id: 'user',
            name: 'Jamie',
            hasPassword: true,
            configuration: UserConfiguration(),
            policy: UserPolicy(
              isAdministrator: true,
              enableSubtitleManagement: true,
              enableCollectionManagement: true,
              enableContentDownloading: true,
              authenticationProviderId: '',
              passwordResetProviderId: '',
            ),
          ),
        );
      case 'usersPublicGet':
        return _f<List<UserDto>>([
          const UserDto(id: 'u1', name: 'Jamie', hasPassword: true, primaryImageTag: 'p1'),
          const UserDto(id: 'u2', name: 'Robin', hasPassword: true),
          const UserDto(id: 'u3', name: 'Kids', hasPassword: false, primaryImageTag: 'p1'),
          const UserDto(id: 'u4', name: 'Guest', hasPassword: false),
        ]);
      case 'usersGet':
        return _f<List<UserDto>>([
          const UserDto(
            id: 'user',
            name: 'Jamie',
            hasPassword: true,
            policy: UserPolicy(isAdministrator: true, authenticationProviderId: '', passwordResetProviderId: ''),
          ),
          const UserDto(
            id: 'u2',
            name: 'Robin',
            hasPassword: true,
            policy: UserPolicy(authenticationProviderId: '', passwordResetProviderId: ''),
          ),
          const UserDto(
            id: 'u3',
            name: 'Kids',
            hasPassword: false,
            policy: UserPolicy(authenticationProviderId: '', passwordResetProviderId: ''),
          ),
        ]);
      case 'quickConnectInitiatePost':
        return _f(const QuickConnectResult(code: '482913', secret: 's', authenticated: false));
      case 'quickConnectConnectGet':
        return _f(const QuickConnectResult(code: '482913', secret: 's', authenticated: false));
      case 'quickConnectEnabledGet':
        return _f<bool>(true);
      case 'systemInfoPublicGet':
        return _f(
          const PublicSystemInfo(
            serverName: 'Home Media',
            version: '10.11.0',
            id: serverId,
            startupWizardCompleted: true,
          ),
        );
      case 'systemInfoGet':
        return _f(
          const SystemInfo(
            serverName: 'Home Media',
            version: '10.11.0',
            id: serverId,
            operatingSystemDisplayName: 'Linux',
            hasPendingRestart: false,
          ),
        );
      case 'brandingConfigurationGet':
        return _f(const BrandingOptionsDto());
      case 'systemConfigurationGet':
        return _f(const ServerConfiguration());
      case 'sessionsGet':
        return _f<List<SessionInfoDto>>([]);
      case 'scheduledTasksGet':
        return _f<List<TaskInfo>>([
          const TaskInfo(name: 'Scan media library', state: TaskState.idle, category: 'Library', id: 't1'),
          const TaskInfo(
            name: 'Extract chapter images',
            state: TaskState.running,
            currentProgressPercentage: 42,
            category: 'Library',
            id: 't2',
          ),
          const TaskInfo(
            name: 'Clean up collections and playlists',
            state: TaskState.idle,
            category: 'Maintenance',
            id: 't3',
          ),
        ]);
      case 'devicesGet':
        return _f(const DeviceInfoDtoQueryResult(items: []));
      case 'displayPreferencesDisplayPreferencesIdGet':
        return _f(const DisplayPreferencesDto(customPrefs: {}));
      case 'userItemsItemIdUserDataGet':
        return _f(cat.byId[a[#itemId]]?.userData ?? const UserItemDataDto());
      case 'mediaSegmentsItemIdGet':
        return _f(const MediaSegmentDtoQueryResult(items: []));
      case 'itemsItemIdPlaybackInfoPost':
        final item = cat.byId[a[#itemId]];
        return _f(PlaybackInfoResponse(mediaSources: item?.mediaSources ?? const [], playSessionId: 'play'));
      case 'playlistsPlaylistIdItemsGet':
        if (cat.fails?.call(name, a) ?? false) return Future<Never>.error(Exception('connection lost'));
        return _f(_page([for (final id in cat.playlists[a[#playlistId]] ?? const <String>[]) cat.get(id)], a));
      case 'localizationCulturesGet':
        return _f<List<CultureDto>>([
          const CultureDto(
            displayName: 'English',
            name: 'English',
            threeLetterISOLanguageName: 'eng',
            twoLetterISOLanguageName: 'en',
          ),
          const CultureDto(
            displayName: 'Dutch',
            name: 'Dutch',
            threeLetterISOLanguageName: 'nld',
            twoLetterISOLanguageName: 'nl',
          ),
        ]);
      case 'itemsItemIdExternalIdInfosGet':
        return _f<List<ExternalIdInfo>>([]);
      case 'itemsItemIdImagesGet':
        return _f<List<ImageInfo>>([]);
      case 'libraryVirtualFoldersGet':
        return _f<List<VirtualFolderInfo>>([
          for (final v in cat.views)
            VirtualFolderInfo(name: v.name, itemId: v.id, collectionType: null, locations: ['/media/${v.name}']),
        ]);
      case 'systemInfoStorageGet':
        return _f(const SystemStorageDto());
      case 'audioItemIdLyricsGet':
        return Future.value(chopper.Response<LyricDto>(http.Response('', 404), null));
    }
    if (unanswered.add(name)) {
      // ignore: avoid_print
      print('screens_render: unanswered endpoint $name');
    }
    if (invocation.isGetter || invocation.isSetter) return null;
    // Bottom-typed, so it stands in for whichever Future the caller expects.
    return Completer<Never>().future;
  }

  List<BaseItemDto> _programs() {
    final now = DateTime.now();
    final base = DateTime(now.year, now.month, now.day, now.hour);
    const titles = [
      'Evening News',
      'The Night Ferry',
      'Garden Hour',
      'Late Film: Northbound',
      'Quiz Night',
      'Match of the Week',
      'Wild Coast',
      'Top Tracks',
    ];
    return [
      for (var c = 0; c < 8; c++)
        for (var p = 0; p < 6; p++)
          BaseItemDto(
            id: 'prog-$c-$p',
            name: titles[(c + p) % titles.length],
            type: BaseItemKind.program,
            serverId: serverId,
            channelId: 'ch-$c',
            startDate: base.add(Duration(minutes: p * 60 + (c % 3) * 15 - 30)),
            endDate: base.add(Duration(minutes: (p + 1) * 60 + (c % 3) * 15 - 30)),
            overview: 'Tonight on ${titles[(c + p) % titles.length]}.',
          ),
    ];
  }
}

int get secondTicks => _tick;
