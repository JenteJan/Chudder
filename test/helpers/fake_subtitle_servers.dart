// A Bazarr and a Jellyfin over one folder of files, for the subtitle
// actions' tests. Bazarr answers over HTTP in its own shapes (the API the
// real BazarrClient speaks: searches, movies, series, episodes, history and
// the subtitle tools), so the client's request building, redirects and JSON
// reading all run; Jellyfin is a FakeJellyfinOpenApi for the item and its
// streams plus the subtitle download over HTTP. Both see the same files: what
// Bazarr writes is what Jellyfin serves once it lists it.
//
// The requests go through an in-memory http.Client rather than a socket, so
// a test can run on fake time: every wait the service makes - its polls, its
// limits, Bazarr's own working time here - passes in an instant.
//
// Scriptable per test: which films and episodes Bazarr knows and which files
// it lists, how long Bazarr takes to answer and to do a job, after how many
// history reads a sync shows up, errors and hangs per request, whether
// Jellyfin's refresh fails and whether it notices new files on its own.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/misc.dart';

import 'package:chopper/chopper.dart' as chopper;
import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:chudder/fake/fake_jellyfin_open_api.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/bazarr_credentials_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/subtitles/bazarr_client.dart';
import 'package:chudder/providers/subtitles/subtitle_finder_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';
import 'package:chudder/providers/user_provider.dart';

const fakeBazarrUrl = 'http://bazarr.test';
const fakeJellyfinUrl = 'http://jellyfin.test';

/// A film or an episode, as both servers know it.
class FakeVideo {
  FakeVideo.movie({
    required this.itemId,
    required this.title,
    required this.folder,
    required this.baseName,
    this.year = 2008,
    this.imdbId = 'tt0000001',
    this.bazarrId = 1,
    this.inBazarr = true,
    this.embedded = const [],
  }) : seriesItemId = null,
       seriesId = null,
       season = null,
       episode = null,
       tvdbId = null;

  FakeVideo.episode({
    required this.itemId,
    required this.title,
    required this.folder,
    required this.baseName,
    required String this.seriesItemId,
    required int this.season,
    required int this.episode,
    this.seriesId = 10,
    this.tvdbId = '4242',
    this.bazarrId = 100,
    this.inBazarr = true,
    this.embedded = const [],
  }) : year = 2020,
       imdbId = null;

  final String itemId;

  /// The film's title, or the show's for an episode.
  final String title;
  final String folder;
  final String baseName;
  final int? year;
  final String? imdbId;

  /// Radarr's id for a film, Sonarr's episode id for an episode.
  final int bazarrId;
  final bool inBazarr;

  /// Languages of the subtitle tracks inside the video (three letters).
  final List<String> embedded;

  final String? seriesItemId;
  final int? seriesId;
  final String? tvdbId;
  final int? season;
  final int? episode;

  bool get isEpisode => seriesItemId != null;
  String get videoPath => '$folder/$baseName.mkv';
  String get sourceId => 'source-$itemId';

  /// How long the video runs, as the server says; unknown when null.
  Duration? runtime;

  /// The tracks inside the video are Blu-ray pictures (PGS), not text.
  bool embeddedPictures = false;

  /// The subtitle files Bazarr has in its database for this video.
  final Set<String> bazarrKnows = {};

  /// The subtitle files Jellyfin lists for it, in its order.
  final List<String> jellyfinLists = [];

  final List<_HistoryEntry> _history = [];
}

/// What a request scripted to fail does.
class FakeFailure {
  const FakeFailure.status(this.status, [this.message]) : hang = false;
  const FakeFailure.hang() : status = 0, message = null, hang = true;

  final int status;
  final String? message;

  /// Never answers.
  final bool hang;
}

/// One request Bazarr was sent.
class BazarrCall {
  BazarrCall(this.method, this.path, this.query, this.fields);
  final String method;
  final String path;
  final Map<String, List<String>> query;
  final Map<String, String> fields;

  String? get action => query['action']?.firstOrNull;

  @override
  String toString() => '$method $path ${query.isEmpty ? '' : query} ${fields.isEmpty ? '' : fields}';
}

class _HistoryEntry {
  _HistoryEntry(this.json, this.hiddenReads);
  final Map<String, dynamic> json;
  int hiddenReads;
}

class FakeSubtitleServers {
  FakeSubtitleServers(this.videos);

  final List<FakeVideo> videos;

  /// The files on disk, by path.
  final Map<String, String> disk = {};

  // Bazarr's script.

  /// How long Bazarr takes to answer any request, and, by request
  /// ('PATCH subtitles', ...), one kind of request.
  Duration latency = Duration.zero;
  final Map<String, Duration> latencyFor = {};

  /// How long a subtitle tool takes to land after Bazarr answered (its file
  /// written, its history entry made). Zero: done before the answer.
  Duration jobTime = Duration.zero;

  /// A sync's history entry shows only on this many-th history read after
  /// the job is done.
  int historyAfterReads = 0;

  /// Bazarr answers the tools and never does the work.
  bool jobsDoNothing = false;

  /// Bazarr does the job - a sync writes its history entry - and the file
  /// comes out as it went in.
  bool jobsChangeNothing = false;

  /// No translator set up in Bazarr: a translation is taken and never made.
  bool translatorSetUp = true;

  /// Bazarr has a job queue to ask (1.5 and later); an older one answers
  /// `system/jobs` with a 404. A tool that takes [jobTime] is a job in it,
  /// running until the work is done; one done at once leaves none.
  bool jobsQueue = true;

  /// Bazarr's queue reports the tool's job failed, with [jobError], and
  /// nothing is written.
  bool jobsFail = false;
  String jobError = 'The tool failed on this file';

  /// A job counts its lines as it goes (a translation does): from 0 to all
  /// of them over [jobTime]. Off, it stays at 0 until it is done - a
  /// translator that does not answer - saying [jobRetrying] meanwhile.
  bool jobsCount = false;
  String jobRetrying = '';

  /// Bazarr 1.5 rejecting a sync: its job ends "completed", renamed
  /// `Sync failed <file>` with [syncRejection] as its message, and nothing
  /// is written - no file, no history entry.
  bool syncRejected = false;
  String syncRejection = 'English subtitles synchronization was rejected, original subtitles left untouched.';

  /// A sync writes no history entry; the file is changed all the same.
  bool syncWritesNoHistory = false;

  /// Bazarr 1.6 rejecting a sync with its own settings - a file made for
  /// another release, more than its offset limit off - and taking one asked
  /// with [BazarrClient.wideSyncOptions].
  bool syncRejectedUnlessWide = false;

  /// The text of the tracks inside each video, by item and by place in
  /// [FakeVideo.embedded]: what the server extracts and hands out. A track
  /// without one is not readable (404).
  final Map<String, Map<int, String>> embeddedText = {};

  /// Tracks inside each video as raw bytes - a Blu-ray .sup - by item and
  /// place, in place of [embeddedText].
  final Map<String, Map<int, List<int>>> embeddedBytes = {};

  /// How often a track inside a video was read: the server extracting it,
  /// the slow part.
  int embeddedReads = 0;

  /// How long the server takes to extract a track from a video before it
  /// answers.
  Duration embeddedDelay = Duration.zero;

  /// The tool's work - file and history entry - lands this long after its
  /// job says it is completed.
  Duration workAfterJob = Duration.zero;

  /// A sync writes its result to the subtitle's name with this ending
  /// (`en.synced.srt`) instead of over the file, and lists it.
  String? syncWritesTo;

  /// Jobs in the queue, oldest first.
  final List<Map<String, dynamic>> jobs = [];

  /// By request - 'PATCH subtitles', 'GET movies/history', ... - what goes
  /// wrong; [failFor] limits it to that many requests.
  final Map<String, FakeFailure> failures = {};
  final Map<String, int> failFor = {};

  /// The key Bazarr takes; the app always sends 'key'.
  String apiKey = 'key';

  // Jellyfin's script.

  /// The refresh an admin's fix asks for fails.
  bool refreshFails = false;

  /// Jellyfin lists new files without a refresh (its library monitor).
  bool listsWithoutRefresh = false;

  /// The next this many subtitle uploads fail with a 500.
  int uploadFailures = 0;

  // What happened.

  final List<BazarrCall> bazarrCalls = [];

  /// What Jellyfin was asked to do with files, in order: `delete <path>`,
  /// `upload <path>`.
  final List<String> jellyfinFileCalls = [];
  int refreshes = 0;
  int downloads = 0;

  /// The subtitle tools Bazarr was asked to run, in order.
  List<BazarrCall> get toolCalls => bazarrCalls.where((c) => c.method == 'PATCH' && c.path == 'subtitles').toList();

  FakeVideo video(String itemId) => videos.firstWhere((v) => v.itemId == itemId);

  /// Puts a subtitle file next to [video], named `<video>.<suffix>`, known to
  /// Bazarr and listed by Jellyfin unless said otherwise. Its path.
  String addSubtitle(FakeVideo video, String suffix, String text, {bool bazarrKnows = true, bool listed = true}) {
    final path = '${video.folder}/${video.baseName}.$suffix';
    disk[path] = text;
    if (bazarrKnows) video.bazarrKnows.add(path);
    if (listed) video.jellyfinLists.add(path);
    return path;
  }

  late final http.Client client = MockClient(_handle);

  BazarrClient bazarrClient() => BazarrClient(
    const BazarrCredentialsModel(serverUrl: fakeBazarrUrl, apiKey: 'key'),
    client: client,
  );

  late final FakeJellyfin jellyfin = FakeJellyfin(this);

  /// A signed-in account with this Bazarr, Jellyfin at [fakeJellyfinUrl].
  /// [admin] may refresh items and delete files; [manageSubtitles] may hand
  /// the server new files (admins always may).
  ///
  /// Without [bazarrConnected] the account has no Bazarr of its own.
  List<Override> overrides({bool admin = true, bool manageSubtitles = false, bool bazarrConnected = true}) {
    final bazarr = bazarrConnected ? bazarrClient() : null;
    return [
      userProvider.overrideWith(
        () => FakeSignedIn(admin: admin, manageSubtitles: manageSubtitles, bazarrConnected: bazarrConnected),
      ),
      jellyApiProvider.overrideWith(() => FakeJellyApi(jellyfin)),
      bazarrClientProvider.overrideWithValue(bazarr),
      serverUrlProvider.overrideWith((ref) => fakeJellyfinUrl),
    ];
  }

  /// Runs [body] with package:http's top-level calls (the subtitle download)
  /// going to these servers.
  R run<R>(R Function() body) => http.runWithClient(body, () => client);

  /// The subtitle at [path] the way the player hands it to the fix service.
  SubtitleFileRef fileRef(FakeVideo video, String path) {
    final stream = streamsOf(video).firstWhere((s) => s.path == path);
    return SubtitleFileRef(
      itemId: video.itemId,
      mediaSourceId: video.sourceId,
      index: stream.index!,
      path: path,
      codec: stream.codec,
      language: stream.language,
      forced: stream.isForced ?? false,
      hearingImpaired: stream.isHearingImpaired ?? false,
    );
  }

  // Jellyfin's view.

  int _firstExternalIndex(FakeVideo video) => 1 + video.embedded.length;

  List<MediaStream> streamsOf(FakeVideo video) {
    if (listsWithoutRefresh) _relist(video);
    return [
      const MediaStream(type: MediaStreamType.video, index: 0, codec: 'h264', isExternal: false),
      for (final (i, language) in video.embedded.indexed)
        MediaStream(
          type: MediaStreamType.subtitle,
          index: 1 + i,
          codec: video.embeddedPictures ? 'PGSSUB' : 'subrip',
          language: language,
          displayTitle: '${language.toUpperCase()} - ${video.embeddedPictures ? 'PGSSUB' : 'SUBRIP'}',
          isExternal: false,
        ),
      for (final (i, path) in video.jellyfinLists.indexed)
        MediaStream(
          type: MediaStreamType.subtitle,
          index: _firstExternalIndex(video) + i,
          codec: 'subrip',
          path: path,
          language: _language3(path),
          displayTitle: '${_language3(path)?.toUpperCase() ?? 'UND'} - SUBRIP - External',
          isExternal: true,
          isForced: path.contains('.forced.'),
          isHearingImpaired: RegExp(r'\.(hi|sdh|cc)\.').hasMatch(path),
        ),
    ];
  }

  MediaSourceInfo sourceOf(FakeVideo video) =>
      MediaSourceInfo(
        id: video.sourceId,
        path: video.videoPath,
        name: video.baseName,
        mediaStreams: streamsOf(video),
        runTimeTicks: video.runtime == null ? null : video.runtime!.inMicroseconds * 10,
      );

  /// Lists what is on disk next to [video] now, keeping the order of what
  /// was listed already (its numbers stay).
  void _relist(FakeVideo video) {
    final there = disk.keys.where((p) => p.startsWith('${video.folder}/')).toList();
    video.jellyfinLists.removeWhere((p) => !there.contains(p));
    for (final path in there) {
      if (!video.jellyfinLists.contains(path)) video.jellyfinLists.add(path);
    }
  }

  void refresh(String itemId) {
    refreshes++;
    if (refreshFails) throw http.ClientException('refresh failed');
    final video = videos.firstWhereOrNull((v) => v.itemId == itemId);
    if (video != null) _relist(video);
  }

  // HTTP.

  Future<http.Response> _handle(http.Request request) async {
    if (request.url.host == Uri.parse(fakeJellyfinUrl).host) return _jellyfinHttp(request);
    return _bazarrHttp(request);
  }

  Future<http.Response> _jellyfinHttp(http.Request request) async {
    // Videos/{item}/{source}/Subtitles/{index}/0/Stream.{ext}
    final segments = request.url.pathSegments;
    final at = segments.indexOf('Subtitles');
    if (segments.firstOrNull == 'Videos' && at == 3 && segments.length >= 5) {
      final video = videos.firstWhereOrNull((v) => v.itemId == segments[1]);
      final index = int.tryParse(segments[4]);
      if (video != null && index != null && index >= 1 && index <= video.embedded.length) {
        final bytes = embeddedBytes[video.itemId]?[index - 1];
        final text = embeddedText[video.itemId]?[index - 1];
        if (bytes == null && text == null) return http.Response('', 404);
        embeddedReads++;
        if (embeddedDelay > Duration.zero) await Future<void>.delayed(embeddedDelay);
        return http.Response.bytes(bytes ?? utf8.encode(text!), 200);
      }
      if (video != null && index != null) {
        final listed = video.jellyfinLists.elementAtOrNull(index - _firstExternalIndex(video));
        final text = listed == null ? null : disk[listed];
        if (text != null) {
          downloads++;
          return http.Response.bytes(utf8.encode(text), 200);
        }
      }
    }
    return http.Response('', 404);
  }

  Future<http.Response> _bazarrHttp(http.Request request) async {
    final path = request.url.path.replaceFirst(RegExp(r'^/api/'), '');
    final fields = _fields(request);
    final call = BazarrCall(request.method, path, request.url.queryParametersAll, fields);
    bazarrCalls.add(call);
    if (request.headers['X-API-KEY'] != apiKey) return http.Response('', 401);

    final key = '${request.method} $path';
    final failure = failures[key];
    if (failure != null) {
      final left = failFor[key];
      if (left != null) {
        if (left <= 1) failures.remove(key);
        failFor[key] = left - 1;
      }
      if (failure.hang) return Completer<http.Response>().future;
      await _answerDelay(key);
      return http.Response(jsonEncode({'message': failure.message ?? 'Bazarr failed'}), failure.status);
    }
    await _answerDelay(key);

    final query = request.url.queryParametersAll;
    int? first(String name) => int.tryParse(query[name]?.firstOrNull ?? '');
    List<int> all(String name) => (query[name] ?? const <String>[]).map(int.tryParse).nonNulls.toList();

    Object? body;
    switch (key) {
      case 'GET system/status':
        body = {
          'data': {'bazarr_version': '1.5.3'},
        };
      case 'GET system/searches':
        // One hit per film or show whose title has the words.
        final needle = (query['query']?.firstOrNull ?? '').toLowerCase();
        final hits = <String, Map<String, dynamic>>{};
        for (final v in videos.where((v) => v.inBazarr && v.title.toLowerCase().contains(needle))) {
          hits[v.isEpisode ? 's${v.seriesId}' : 'm${v.bazarrId}'] = v.isEpisode
              ? {'title': v.title, 'sonarrSeriesId': v.seriesId}
              : {'title': v.title, 'radarrId': v.bazarrId, 'year': '${v.year}'};
        }
        body = hits.values.toList();
      case 'GET movies':
        final ids = all('radarrid[]');
        body = {
          'data': [
            for (final v in _movies)
              if (ids.contains(v.bazarrId)) _movieJson(v),
          ],
        };
      case 'GET series':
        final ids = all('seriesid[]');
        body = {
          'data': [
            for (final id in ids.toSet())
              if (_episodes.firstWhereOrNull((v) => v.seriesId == id) case final v?)
                {'sonarrSeriesId': id, 'title': v.title, 'tvdbId': int.tryParse(v.tvdbId ?? ''), 'imdbId': ''},
          ],
        };
      case 'GET episodes':
        final series = all('seriesid[]');
        final episodes = all('episodeid[]');
        body = {
          'data': [
            for (final v in _episodes)
              if (series.contains(v.seriesId) || episodes.contains(v.bazarrId)) _episodeJson(v),
          ],
        };
      case 'GET movies/history':
        body = {'data': _readHistory(_movies.firstWhereOrNull((v) => v.bazarrId == first('radarrid')))};
      case 'GET episodes/history':
        body = {'data': _readHistory(_episodes.firstWhereOrNull((v) => v.bazarrId == first('episodeid')))};
      case 'GET system/jobs':
        if (!jobsQueue) return http.Response('', 404);
        for (final job in jobs.where((j) => j['status'] == 'running' && jobsCount)) {
          final share = clock.now().difference(job['started'] as DateTime).inMilliseconds / jobTime.inMilliseconds;
          job['progress_value'] = ((job['progress_max'] as int) * share.clamp(0, 1)).floor();
        }
        body = {
          'data': [
            for (final job in jobs.reversed) {...job}..remove('started'),
          ],
        };
      case 'PATCH subtitles':
        return _tool(call);
      case 'PATCH movies' || 'PATCH series':
        return http.Response('', 204);
      default:
        return http.Response(jsonEncode({'message': 'no such endpoint: $key'}), 404);
    }
    return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
  }

  Future<void> _answerDelay(String key) async {
    final delay = latencyFor[key] ?? latency;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
  }

  Iterable<FakeVideo> get _movies => videos.where((v) => v.inBazarr && !v.isEpisode);
  Iterable<FakeVideo> get _episodes => videos.where((v) => v.inBazarr && v.isEpisode);

  List<Map<String, dynamic>> _subtitlesJson(FakeVideo video) => [
    for (final path in video.bazarrKnows)
      {
        'code2': _language2(path) ?? 'en',
        'code3': _language3(path),
        'path': path,
        'forced': path.contains('.forced.'),
        'hi': RegExp(r'\.(hi|sdh|cc)\.').hasMatch(path),
      },
    // An embedded track: Bazarr lists it without a path.
    for (final language in video.embedded) {'code2': language.substring(0, 2), 'path': null},
  ];

  Map<String, dynamic> _movieJson(FakeVideo video) => {
    'radarrId': video.bazarrId,
    'title': video.title,
    'imdbId': video.imdbId,
    'year': '${video.year}',
    'path': video.videoPath,
    'sceneName': '${video.baseName}.1080p.BluRay.x264-GRP',
    'subtitles': _subtitlesJson(video),
  };

  Map<String, dynamic> _episodeJson(FakeVideo video) => {
    'sonarrSeriesId': video.seriesId,
    'sonarrEpisodeId': video.bazarrId,
    'season': video.season,
    'episode': video.episode,
    'title': 'Episode ${video.episode}',
    'path': video.videoPath,
    'sceneName': null,
    'subtitles': _subtitlesJson(video),
  };

  List<Map<String, dynamic>> _readHistory(FakeVideo? video) {
    if (video == null) return const [];
    final shown = <Map<String, dynamic>>[];
    for (final entry in video._history) {
      if (entry.hiddenReads > 0) {
        entry.hiddenReads--;
      } else {
        shown.add(entry.json);
      }
    }
    // Newest first, as Bazarr lists it.
    return shown.reversed.toList();
  }

  var _clock = 0;

  /// Runs one of Bazarr's subtitle tools the way Bazarr does: on a file it
  /// lists for that film or episode, an .srt for the mods.
  Future<http.Response> _tool(BazarrCall call) async {
    final type = call.fields['type'];
    final id = int.tryParse(call.fields['id'] ?? '');
    final video = (type == 'movie' ? _movies : _episodes).firstWhereOrNull((v) => v.bazarrId == id);
    final path = call.fields['path'];
    if (video == null || path == null || !video.bazarrKnows.contains(path) || !disk.containsKey(path)) {
      return http.Response(jsonEncode({'message': 'Subtitles file not found'}), 404);
    }
    final action = call.action ?? '';
    Map<String, dynamic>? job;
    final lines = (disk[path] ?? '').split('\n').where(_isText).length;
    final wide = call.fields['max_offset_seconds'] == '300' && call.fields['no_fix_framerate'] == 'False';
    final rejected = (syncRejected || (syncRejectedUnlessWide && !wide)) && action == 'sync';
    void work() {
      final running = job;
      if (running != null) {
        running['status'] = jobsFail ? 'failed' : 'completed';
        running['progress_message'] = jobsFail ? jobError : (rejected ? syncRejection : '');
        if (!jobsFail) running['progress_value'] = running['progress_max'];
        if (rejected) running['job_name'] = 'Sync failed $path';
      }
      if (jobsDoNothing || jobsFail || rejected) return;
      void apply() => _apply(video, path, action, language: call.fields['language'] ?? '');
      if (workAfterJob == Duration.zero) {
        apply();
      } else {
        Timer(workAfterJob, apply);
      }
    }

    if (jobTime == Duration.zero && !jobsFail && !rejected) {
      work();
    } else {
      job = {
        'job_id': jobs.length + 1,
        'job_name': switch (action) {
          'translate' => 'Translating from EN to ${call.fields['language']?.toUpperCase()} using Google Translate',
          'sync' => 'Syncing ${path.split('/').last}',
          _ => '$action ${path.split('/').last}',
        },
        'status': 'running',
        'started': clock.now(),
        'progress_value': 0,
        // A sync counts too, to its end: the notice read 100% for minutes.
        'progress_max': action == 'translate' || action == 'sync' ? lines : 0,
        'progress_message': jobRetrying,
      };
      jobs.add(job);
      Timer(jobTime, work);
    }
    return http.Response('', 204);
  }

  void _apply(FakeVideo video, String path, String action, {required String language}) {
    final text = disk[path];
    if (text == null) return;
    if (jobsChangeNothing) {
      if (action == 'sync' && !syncWritesNoHistory) {
        video._history.add(_HistoryEntry({'action': 5, 'subtitles_path': path, 'timestamp': '${++_clock}'}, 0));
      }
      return;
    }
    void history(int code, String written) => video._history.add(
      _HistoryEntry({
        'action': code,
        'provider': code == 5 ? null : 'opensubtitlescom',
        'subs_id': code == 5 ? null : 'subs-${++_clock}',
        'subtitles_path': written,
        'language': {'code2': _language2(written)},
        'timestamp': '2026-12-14 20:00:${(_clock++).toString().padLeft(2, '0')}',
        'parsed_timestamp': '14/12/26 20:00:$_clock',
        'blacklisted': false,
      }, code == 5 ? historyAfterReads : 0),
    );

    switch (action) {
      case 'sync':
        final written = syncWritesTo == null ? path : path.replaceFirst(RegExp(r'[a-z]{2}\.srt$'), syncWritesTo!);
        disk[written] = shiftSrt(text, const Duration(milliseconds: 1500));
        if (written != path) video.bazarrKnows.add(written);
        if (!syncWritesNoHistory) history(5, written);
      case 'translate':
        if (!translatorSetUp) return;
        final target = path.replaceFirst(RegExp(r'\.[a-z]{2}(\.(hi|sdh|cc|forced))?\.srt$'), '.$language.srt');
        disk[target] = text.split('\n').map((l) => _isText(l) ? '[$language] $l' : l).join('\n');
        video.bazarrKnows.add(target);
        history(6, target);
      case 'remove_HI':
        final target = path.replaceFirst(RegExp(r'\.(hi|sdh|cc)\.srt$'), '.srt');
        disk[target] = text.split('\n').where((l) => !RegExp(r'^\s*\[.*\]\s*$').hasMatch(l)).join('\n');
        if (target != path) {
          disk.remove(path);
          video.bazarrKnows
            ..remove(path)
            ..add(target);
        }
      case 'OCR_fixes':
        disk[path] = text.split('\n').map((l) => _isText(l) ? l.replaceAll(RegExp(r'\bl\b'), 'I') : l).join('\n');
      case 'common':
        disk[path] = text
            .split('\n')
            .map(
              (l) => _isText(l)
                  ? l.replaceAll(RegExp(r' {2,}'), ' ').replaceAllMapped(RegExp(r' +([,.!?])'), (m) => m[1]!)
                  : l,
            )
            .join('\n');
      case 'fix_uppercase':
        disk[path] = text
            .split('\n')
            .map((l) {
              if (!_isText(l) || l.toUpperCase() != l || !RegExp('[A-Z]').hasMatch(l)) return l;
              final lower = l.toLowerCase();
              return lower[0].toUpperCase() + lower.substring(1);
            })
            .join('\n');
      default:
        final shift = RegExp(r'^shift_offset\(h=(-?\d+),m=(-?\d+),s=(-?\d+),ms=(-?\d+)\)$').firstMatch(action);
        final fps = RegExp(r'^change_FPS\(from=([\d.]+),to=([\d.]+)\)$').firstMatch(action);
        if (shift != null) {
          final [h, m, s, ms] = [for (var i = 1; i <= 4; i++) int.parse(shift.group(i)!)];
          disk[path] = shiftSrt(text, Duration(hours: h, minutes: m, seconds: s, milliseconds: ms));
        } else if (fps != null) {
          final factor = double.parse(fps.group(1)!) / double.parse(fps.group(2)!);
          disk[path] = _mapTimes(text, (d) => Duration(milliseconds: (d.inMilliseconds * factor).round()));
        }
    }
  }
}

/// [FakeSubtitleServers]' Jellyfin: the items and their streams.
class FakeJellyfin extends FakeJellyfinOpenApi {
  FakeJellyfin(this.servers);
  final FakeSubtitleServers servers;

  @override
  Future<chopper.Response<BaseItemDto>> itemsItemIdGet({String? userId, required String? itemId}) async {
    final video = servers.videos.firstWhereOrNull((v) => v.itemId == itemId);
    if (video == null) {
      final episode = servers.videos.firstWhereOrNull((v) => v.seriesItemId == itemId);
      if (episode == null) return chopper.Response(http.Response('', 404), null);
      return chopper.Response(
        http.Response('', 200),
        BaseItemDto(id: itemId, name: episode.title, type: BaseItemKind.series, providerIds: {'Tvdb': episode.tvdbId}),
      );
    }
    return chopper.Response(
      http.Response('', 200),
      BaseItemDto(
        id: video.itemId,
        name: video.isEpisode ? 'Episode ${video.episode}' : video.title,
        type: video.isEpisode ? BaseItemKind.episode : BaseItemKind.movie,
        productionYear: video.year,
        providerIds: {if (video.imdbId != null) 'Imdb': video.imdbId},
        seriesId: video.seriesItemId,
        seriesName: video.isEpisode ? video.title : null,
        parentIndexNumber: video.season,
        indexNumber: video.episode,
        path: video.videoPath,
        mediaSources: [servers.sourceOf(video)],
      ),
    );
  }

  @override
  Future<chopper.Response<PlaybackInfoResponse>> itemsItemIdPlaybackInfoPost({
    required String? itemId,
    String? userId,
    int? maxStreamingBitrate,
    int? startTimeTicks,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    int? maxAudioChannels,
    String? mediaSourceId,
    String? liveStreamId,
    bool? autoOpenLiveStream,
    bool? enableDirectPlay,
    bool? enableDirectStream,
    bool? enableTranscoding,
    bool? allowVideoStreamCopy,
    bool? allowAudioStreamCopy,
    required PlaybackInfoDto? body,
  }) async {
    final video = servers.video(itemId!);
    return chopper.Response(http.Response('', 200), PlaybackInfoResponse(mediaSources: [servers.sourceOf(video)]));
  }

  /// Jellyfin deletes the file and stops listing it.
  @override
  Future<chopper.Response> videosItemIdSubtitlesIndexDelete({required String? itemId, required int? index}) async {
    final video = servers.video(itemId!);
    final path = servers.streamsOf(video).firstWhereOrNull((s) => s.index == index && s.isExternal == true)?.path;
    if (path == null) return chopper.Response(http.Response('', 404), null);
    servers.jellyfinFileCalls.add('delete $path');
    servers.disk.remove(path);
    video.jellyfinLists.remove(path);
    return chopper.Response(http.Response('', 204), null);
  }

  /// Jellyfin writes `<video>.<language>[.forced][.sdh].<format>` next to
  /// the video, the language as sent; it never writes over a file, the
  /// next free name instead. Listed straight after.
  @override
  Future<chopper.Response> videosItemIdSubtitlesPost({
    required String? itemId,
    required UploadSubtitleDto? body,
  }) async {
    if (servers.uploadFailures > 0) {
      servers.uploadFailures--;
      return chopper.Response(http.Response('', 500), null);
    }
    final video = servers.video(itemId!);
    final dto = body!;
    final base =
        '${video.folder}/${video.baseName}.${dto.language.toLowerCase()}'
        '${dto.isForced ? '.forced' : ''}${dto.isHearingImpaired ? '.sdh' : ''}';
    var path = '$base.${dto.format}';
    for (var n = 1; servers.disk.containsKey(path); n++) {
      path = '$base.$n.${dto.format}';
    }
    servers.jellyfinFileCalls.add('upload $path');
    servers.disk[path] = utf8.decode(base64Decode(dto.data));
    video.jellyfinLists.add(path);
    return chopper.Response(http.Response('', 204), null);
  }

  @override
  Future<chopper.Response> itemsItemIdRefreshPost({
    required String? itemId,
    ItemsItemIdRefreshPostMetadataRefreshMode? metadataRefreshMode,
    ItemsItemIdRefreshPostImageRefreshMode? imageRefreshMode,
    bool? replaceAllMetadata,
    bool? replaceAllImages,
    bool? regenerateTrickplay,
  }) async {
    servers.refresh(itemId!);
    return chopper.Response(http.Response('', 204), null);
  }
}

class _FakeJellyService extends JellyService {
  _FakeJellyService(Ref ref, this.fake) : super(ref, fake);
  final JellyfinOpenApi fake;
  @override
  JellyfinOpenApi get api => fake;
}

class FakeJellyApi extends JellyApi {
  FakeJellyApi(this.fake);
  final JellyfinOpenApi fake;
  @override
  JellyService build() => _FakeJellyService(ref, fake);
}

/// A signed-in account connected to the fake Bazarr.
class FakeSignedIn extends User {
  FakeSignedIn({required this.admin, this.manageSubtitles = false, this.bazarrConnected = true});
  final bool admin;
  final bool manageSubtitles;
  final bool bazarrConnected;

  @override
  AccountModel? build() => AccountModel(
    name: 'viewer',
    id: 'user',
    avatar: '',
    lastUsed: DateTime(2026),
    credentials: CredentialsModel(url: fakeJellyfinUrl, token: 'token'),
    bazarrCredentials: bazarrConnected ? const BazarrCredentialsModel(serverUrl: fakeBazarrUrl, apiKey: 'key') : null,
    policy: UserPolicy(
      isAdministrator: admin,
      enableSubtitleManagement: manageSubtitles,
      authenticationProviderId: '',
      passwordResetProviderId: '',
    ),
  );
}

// Subtitle text.

/// A short .srt: an OCR slip, stray spaces, a line in capitals and a
/// hearing-impaired line, so every tool has something to do.
const sampleSrt =
    '1\n'
    '00:00:01,000 --> 00:00:03,000\n'
    'l think  so , friend.\n'
    '\n'
    '2\n'
    '00:00:05,000 --> 00:00:07,000\n'
    '[DOOR SLAMS]\n'
    'WHO IS THERE?\n';

final _time = RegExp(r'(\d{2}):(\d{2}):(\d{2}),(\d{3})');

bool _isText(String line) => line.trim().isNotEmpty && !line.contains('-->') && int.tryParse(line.trim()) == null;

String _mapTimes(String srt, Duration Function(Duration) map) => srt.replaceAllMapped(_time, (m) {
  final at = map(
    Duration(
      hours: int.parse(m[1]!),
      minutes: int.parse(m[2]!),
      seconds: int.parse(m[3]!),
      milliseconds: int.parse(m[4]!),
    ),
  );
  final ms = at.isNegative ? 0 : at.inMilliseconds;
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(ms ~/ 3600000)}:${two(ms ~/ 60000 % 60)}:${two(ms ~/ 1000 % 60)},'
      '${(ms % 1000).toString().padLeft(3, '0')}';
});

String shiftSrt(String srt, Duration by) => _mapTimes(srt, (d) => d + by);

/// An .srt with a line starting at each of [starts] (seconds), each shown
/// for a second and a half.
String srtAt(Iterable<double> starts) {
  String time(double seconds) {
    final ms = (seconds * 1000).round();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(ms ~/ 3600000)}:${two(ms ~/ 60000 % 60)}:${two(ms ~/ 1000 % 60)},${(ms % 1000).toString().padLeft(3, '0')}';
  }

  return [
    for (final (i, start) in starts.indexed) '${i + 1}\n${time(start)} --> ${time(start + 1.5)}\nLine ${i + 1}\n',
  ].join('\n');
}

/// A Blu-ray PGS track (.sup) with a one-pixel picture at each of [starts],
/// each taken down 1.5 s later.
List<int> supAt(Iterable<double> starts) {
  final out = <int>[];
  void segment(int type, double seconds, List<int> body) {
    final pts = (seconds * 90000).round();
    out.addAll([
      0x50, 0x47, (pts >> 24) & 0xff, (pts >> 16) & 0xff, (pts >> 8) & 0xff, pts & 0xff, 0, 0, 0, 0, //
      type, (body.length >> 8) & 0xff, body.length & 0xff, ...body,
    ]);
  }

  for (final start in starts) {
    // Presentation: 1920x1080, epoch start, palette 0, one object at 100,900.
    segment(0x16, start, [7, 128, 4, 56, 0x10, 0, 0, 0x80, 0, 0, 1, 0, 0, 0, 0, 0, 100, 3, 132]);
    segment(0x14, start, [0, 0, 1, 235, 128, 128, 255]);
    // One pixel of colour 1, then the end of the line.
    segment(0x15, start, [0, 0, 0, 0xc0, 0, 0, 7, 0, 1, 0, 1, 1, 0, 0]);
    segment(0x80, start, const []);
    segment(0x16, start + 1.5, [7, 128, 4, 56, 0x10, 0, 1, 0x00, 0, 0, 0]);
    segment(0x80, start + 1.5, const []);
  }
  return out;
}

/// [lines] line starts of a film, as a track inside the video has them:
/// one every few seconds, never two closer than 0.8 s, the same for a seed.
List<double> filmLineStarts({int seed = 1, int lines = 600, double from = 60}) {
  var state = seed;
  double next() => (state = (state * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff;
  final starts = <double>[];
  var t = from;
  for (var i = 0; i < lines; i++) {
    starts.add(t);
    t += 0.8 + next() * 6;
  }
  return starts;
}

/// When the first line of [srt] starts.
Duration firstCueStart(String srt) {
  final m = _time.firstMatch(srt)!;
  return Duration(
    hours: int.parse(m[1]!),
    minutes: int.parse(m[2]!),
    seconds: int.parse(m[3]!),
    milliseconds: int.parse(m[4]!),
  );
}

const _languages = {'en': 'eng', 'nl': 'dut', 'de': 'ger', 'fr': 'fre'};

String? _language2(String path) => RegExp(r'\.([a-z]{2})(\.(hi|sdh|cc|forced))?\.srt$').firstMatch(path)?.group(1);

String? _language3(String path) => _languages[_language2(path)];

/// The fields of a multipart form (what BazarrClient sends): a small reader,
/// enough for plain text fields.
Map<String, String> _fields(http.Request request) {
  final type = request.headers['content-type'] ?? '';
  final boundary = RegExp(r'boundary=(.+)$').firstMatch(type)?.group(1);
  if (boundary == null) return const {};
  final fields = <String, String>{};
  for (final part in request.body.split('--$boundary')) {
    final name = RegExp(r'name="([^"]+)"').firstMatch(part)?.group(1);
    final split = part.indexOf('\r\n\r\n');
    if (name == null || split < 0) continue;
    var value = part.substring(split + 4);
    if (value.endsWith('\r\n')) value = value.substring(0, value.length - 2);
    fields[name] = value;
  }
  return fields;
}
