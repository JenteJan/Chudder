import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/widgets.dart' show WidgetsBinding, WidgetsBindingObserver;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:pgs_subtitles/pgs_subtitles.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/offline_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/tv_playback_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/track_selection.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/background_work.dart';
import 'package:chudder/util/recent_cache.dart';

// Lands in cast_log.txt (the crash-log filter forwards Playback), where how
// long a picture track took to read can be read back after a session.
final _log = Logger('Playback');

/// A PGS track read away from the UI thread: in an isolate, or on the web a
/// segment at a time with frames let in between (see [runSteppedWork]). A
/// film's track is tens of megabytes, a second and more of work in one go.
Future<PgsTimeline> parsePgsTimelineInBackground(Uint8List bytes) =>
    _parsePgs(BackgroundBytes([bytes]));

Future<PgsTimeline> _parsePgs(BackgroundBytes bytes) =>
    runSteppedWork(() => _PgsRead(bytes.take()), debugName: 'PGS track');

PgsTimeline _readDvd(BackgroundBytes bytes) => parseVobSub(bytes.take());

PgsTimeline _readDvdStart(BackgroundBytes bytes) => parseVobSubPrefix(bytes.take());

/// A whole picture track read in the background ([dvd]: a DVD track's
/// Matroska, otherwise a .sup).
Future<PgsTimeline> _parseInBackground(BackgroundBytes bytes, {required bool dvd}) =>
    dvd ? runInBackground(_readDvd, bytes) : _parsePgs(bytes);

/// What can be drawn of the start of a picture track still being downloaded
/// ([dvd]: a DVD track's Matroska, otherwise a .sup), read in the
/// background: only the lines that are whole and have ended.
Future<PgsTimeline> _parseStartInBackground(BackgroundBytes bytes, {required bool dvd}) async =>
    dvd ? await runInBackground(_readDvdStart, bytes) : (await _parsePgs(bytes)).settled;

/// Told how a download is getting on: how many bytes are in, and the pieces
/// they came in. Throwing stops the download.
typedef PgsReadProgress = void Function(int received, List<Uint8List> soFar);

class _PgsRead extends SteppedWork<PgsTimeline> {
  _PgsRead(Uint8List bytes) : _parse = PgsParse(bytes);
  final PgsParse _parse;

  @override
  Iterable<void> steps() => _parse.steps();

  @override
  PgsTimeline get result => _parse.result;
}

/// The names a Blu-ray PGS track goes by: the server's and FFmpeg's.
const _pgsCodecs = {'pgssub', 'pgs', 'hdmv_pgs_subtitle'};

bool isPgsSubtitleCodec(String codec) => _pgsCodecs.contains(codec.toLowerCase());

bool _isDvd(String codec) => const {'dvdsub', 'dvd_subtitle', 'vobsub'}.contains(codec.toLowerCase());

/// Where a PGS track is read from: the .sup itself.
class PgsSource {
  const PgsSource(this.key, this.location, this.read, {this.fromServer = false, this.touch});

  /// Which track of which video this is.
  final String key;

  /// The file's path or the server's address - which carries the access
  /// token, so it is not for the log.
  final String location;

  /// Reads the whole track, in the pieces it came in, telling
  /// [PgsReadProgress] of a download as it does.
  final Future<List<Uint8List>> Function([PgsReadProgress? progress]) read;

  /// The server's copy of a track of what it streams: one it can draw into
  /// the video instead.
  final bool fromServer;

  /// Has the server get the track ready without reading it (see
  /// [PgsSubtitlesNotifier.warmUp]); null for a file on this device.
  final Future<void> Function()? touch;
}

/// The PGS track the app is drawing, if it is drawing one.
class PgsSubtitles {
  const PgsSubtitles({this.itemId, this.key, this.timeline, this.complete = true, this.unseenMeanwhile = false});

  final String? itemId;

  /// The track picked, drawn by the app once it is read; null while the
  /// player draws whatever is on.
  final String? key;

  /// The track's pictures; null while they are read. While [complete] is
  /// false, only those of the part downloaded so far.
  final PgsTimeline? timeline;

  /// Whether [timeline] is the whole track.
  final bool complete;

  /// Whether nothing draws the track while the app reads it: a player that
  /// shows no picture subtitle of its own (a television's direct output, a
  /// browser), rather than one that draws it until the app takes over. The
  /// app then draws what it has read so far, and says it is reading it.
  final bool unseenMeanwhile;

  /// The app draws the track: it is read. Until then the player draws it.
  bool get active => key != null && timeline != null;

  /// The track is picked and being read; the player draws it meanwhile.
  bool get loading => key != null && timeline == null;

  /// The track is picked and being read, and nothing shows it yet.
  bool get waiting => loading && unseenMeanwhile;

  /// How far into the film the lines read so far go, while only the start
  /// of the track is in; null once it is all in, or nothing is.
  Duration? get readUntil {
    final sets = timeline?.sets;
    if (complete || sets == null) return null;
    return sets.isEmpty ? Duration.zero : sets.last.end ?? sets.last.start;
  }
}

final pgsSubtitlesProvider = StateNotifierProvider<PgsSubtitlesNotifier, PgsSubtitles>(
  (ref) => PgsSubtitlesNotifier(ref),
);

/// Picture subtitles from Blu-rays, drawn by the app rather than the player.
///
/// mpv draws PGS into the picture it renders itself - which on a television,
/// where the video goes straight to a hardware surface, is never: the track
/// was on and nothing showed. On a computer it drew them stretched over the
/// picture rather than the frame they were authored on, too high on any
/// encode with the black bars cropped off. So every player is told "no
/// subtitle" for a PGS track and the app reads the track itself and draws it
/// over the picture (see SubtitleLayer), the same way everywhere.
///
/// On a direct MediaCodec surface we also draw DVD subpictures, delivered
/// by Jellyfin as a subtitle-only Matroska stream - and in a browser, whose
/// video shows no picture subtitle: there the server hands both kinds over
/// as files rather than drawing them into a transcode (see webProfile), and
/// nothing shows while the track is read. One that cannot be read is drawn
/// into the video by the server after all: the stream is asked for again
/// with that track burned in, from where it plays ([serverDraws]).
///
/// Reading the track can take a while: the first time a track of a video is
/// asked for, the server extracts every subtitle track from the whole video
/// (half a minute for a Blu-ray remux). The player draws the track
/// meanwhile, from the video it is playing, and the app takes over once the
/// track is read; before, the first pick showed nothing for all that time.
/// Where the player cannot draw it (a television), nothing shows until the
/// first lines are in: those are drawn as the download goes, a "reading"
/// notice shows meanwhile, and the server is asked to extract the tracks
/// early in the film ([warmUp]) so that a pick later finds them ready.
///
/// Should the track not be readable - no server to ask, a download error -
/// the player keeps drawing it. A server that only failed this once (busy,
/// or a proxy that gave up on a long extraction) is asked again while the
/// track stays picked.
class PgsSubtitlesNotifier extends StateNotifier<PgsSubtitles> with WidgetsBindingObserver {
  PgsSubtitlesNotifier(this.ref) : super(const PgsSubtitles()) {
    // Another video: its tracks are picked again as it loads.
    ref.listen(playBackModel.select((playback) => playback?.item.id), (previous, next) {
      if (state.key != null && next != state.itemId) _clear();
      if (next == null) return _playbackMayHaveEnded();
      _goesOn();
      // What was read ahead for another video is not coming up any more.
      _ahead.removeWhere((_, itemId) => itemId != next);
    });
    // Another account, a new sign-in or another server: what was refused
    // before may be allowed now.
    ref.listen(
      userProvider.select((user) => (user?.id, user?.credentials.serverId, user?.credentials.token)),
      (_, _) => _forgetFailures(),
    );
    ref.listen(serverUrlProvider, (_, _) => _forgetFailures());
  }

  final Ref ref;

  /// The tracks read, the last two: switching back and forth between two
  /// languages does not download either again.
  final RecentCache<String, PgsTimeline> _cache = RecentCache(2);

  /// Tracks read ahead of their pick (see [readAhead]), read or still being
  /// read, with the video each is for: kept until that video's subtitle is
  /// picked, or another one plays.
  final Map<String, String> _ahead = {};

  /// How long nothing has to be playing before playback has ended. In a group
  /// every load passes through "nothing playing", the next episode's too.
  @visibleForTesting
  static Duration endedAfter = const Duration(seconds: 10);
  Timer? _ending;

  /// Playback has ended: a read that comes in now is not kept.
  bool _ended = false;

  void _playbackMayHaveEnded() {
    if (_cache.isEmpty && _reading.isEmpty && _ahead.isEmpty) return;
    _ending?.cancel();
    _ending = Timer(endedAfter, () {
      // A television still has the film, or is between two: it comes back to
      // this device with its subtitle.
      if (_casting) return _playbackMayHaveEnded();
      _ended = true;
      _ahead.clear();
      _cache.clear();
    });
  }

  void _goesOn() {
    _ending?.cancel();
    _ended = false;
  }

  bool get _casting => ref.read(videoPlayerProvider).isCasting;

  /// A film's track is tens of megabytes: only the one drawn and the ones read
  /// ahead are worth that while memory is short.
  @override
  void didHaveMemoryPressure() {
    for (final key in _cache.keys.toList()) {
      if (key != state.key && !_ahead.containsKey(key)) _cache.remove(key);
    }
  }

  @override
  void dispose() {
    if (_hearsMemory) WidgetsBinding.instance.removeObserver(this);
    _ending?.cancel();
    super.dispose();
  }

  void _keep(String key, PgsTimeline timeline) {
    if (!mounted || _ended) return;
    _cache[key] = timeline;
    if (_hearsMemory) return;
    _hearsMemory = true;
    WidgetsBinding.instance.addObserver(this);
  }

  /// Whether [didHaveMemoryPressure] is listened for: once there is a track
  /// to let go of.
  bool _hearsMemory = false;

  /// Tracks that could not be read, which the player draws instead - until
  /// the account or the server changes.
  final Set<String> _failed = {};

  /// Tracks the server is to draw into the video, by [_serverKey]: picture
  /// tracks a browser could not read. Kept with [_failed].
  final Set<String> _serverDraws = {};

  void _forgetFailures() {
    _failed.clear();
    _serverDraws.clear();
  }

  static String _serverKey(String itemId, String mediaSourceId, int index) => '$itemId|$mediaSourceId|$index';

  /// Whether the server is to draw track [index] of [itemId]'s version
  /// [mediaSourceId] into the video: a picture track the app could not read
  /// in a browser, which shows none of its own (see [take]'s
  /// serverFallback). The stream is asked for with that track burned in.
  bool serverDraws(String itemId, String mediaSourceId, int? index) =>
      index != null && _serverDraws.contains(_serverKey(itemId, mediaSourceId, index));

  int _load = 0;

  /// Reads under way, by track: a track picked again while it is read, or
  /// picked away from and back, waits for the same read.
  final Map<String, Future<PgsTimeline>> _reading = {};

  /// Whether the app draws [sub] of [playback] now - and so the player
  /// should not. A PGS track the app can get at and has not read yet is read
  /// in the background, and false is the answer until it is: the player
  /// draws it meanwhile, and the track is picked again once it is in
  /// ([PlaybackModel]'s current subtitle through the player), which hands it
  /// to the app. False for anything that is not a PGS track the app can
  /// read.
  ///
  /// [serverFallback]: nothing else can draw the track here (a browser).
  /// Should the server's copy not be readable, the server draws it into the
  /// video instead: the track is picked again, which asks for the stream
  /// with it burned in ([serverDraws]) - once per track of an item, or for
  /// that pick only when the read timed out.
  ///
  /// [unseenMeanwhile]: the player cannot draw the track while it is read
  /// (see [PgsSubtitles.unseenMeanwhile]); what is read of it so far is
  /// drawn then.
  bool take(
    PlaybackModel playback,
    SubStreamModel? sub, {
    bool includeDvd = false,
    bool serverFallback = false,
    bool unseenMeanwhile = false,
  }) {
    // The video's subtitle is picked: what was read ahead for it has served.
    _ahead.removeWhere((_, itemId) => itemId == playback.item.id);
    final source = sub == null ? null : sourceFor(playback, sub, includeDvd: includeDvd);
    if (source == null || _failed.contains(source.key)) {
      _clear();
      return false;
    }
    if (state.key == source.key) return state.active;
    _goesOn();
    final load = ++_load;
    final cached = _cache.get(source.key);
    final start = cached == null && unseenMeanwhile ? _started[source.key] : null;
    _picked = sub;
    state = PgsSubtitles(
      itemId: playback.item.id,
      key: source.key,
      timeline: cached ?? start,
      complete: cached != null,
      unseenMeanwhile: unseenMeanwhile,
    );
    if (cached == null) unawaited(_read(source, load, sub!, playback, serverFallback: serverFallback));
    return state.active;
  }

  /// The track picked last through [take], for the hand-over of its first
  /// lines (see [_showStart]).
  SubStreamModel? _picked;

  /// Reads [sub] of [playback] before it is picked, and draws nothing: the
  /// next episode's track, while the one playing ends (see
  /// [PlaybackModelHelper.prepareNext]). The pick at the switch then finds it
  /// read and the app draws it from the first line. Read only at the pick,
  /// the next episode waited out the server's extraction of its subtitles
  /// with nothing on screen - for good on a television, whose player cannot
  /// draw a picture subtitle in the meantime. A read that fails here is not
  /// held against the track: the pick reads it again.
  ///
  /// [includeDvd] as for [take].
  void readAhead(PlaybackModel playback, SubStreamModel? sub, {bool includeDvd = false}) {
    final source = sub == null ? null : sourceFor(playback, sub, includeDvd: includeDvd);
    if (source == null || _failed.contains(source.key)) return;
    _goesOn();
    // One video comes next.
    _ahead
      ..removeWhere((_, itemId) => itemId != playback.item.id)
      ..[source.key] = playback.item.id;
    if (_cache.containsKey(source.key) || _reading.containsKey(source.key)) return;
    _log.info('PGS #${sub!.index} of ${playback.item.id} read ahead of its pick');
    unawaited(_readShared(source, sub).then((timeline) {
      _keep(source.key, timeline);
    }, onError: (Object error) {
      if (error is _NotWanted) return;
      _log.warning('PGS #${sub.index} could not be read ahead: $error');
    }));
  }

  /// Versions whose picture tracks the server was asked to extract (see
  /// [warmUp]), by item and version.
  final Set<String> _warmed = {};

  /// Has the server get [playback]'s picture tracks ready while it plays,
  /// so that one picked later is read at once: for a player that cannot
  /// draw one while the app reads it ([PgsSubtitles.unseenMeanwhile]).
  ///
  /// The first time any track inside a video is asked for, Jellyfin
  /// extracts every subtitle track of it, reading the whole file, and only
  /// then answers: half a minute and more for a film on a disc, all of it
  /// with nothing on screen on a television. One track is asked for here,
  /// and the answer let go of once it starts to come: the extraction is done
  /// by then. Never cut short before that - the server may stop extracting
  /// when the request goes away.
  ///
  /// Once per version, and not when a track of it is read or being read
  /// already. Tracks the server keeps as files of their own (a .sup next to
  /// the film) need no extracting.
  void warmUp(PlaybackModel playback, {bool includeDvd = false}) {
    final sources = [
      for (final sub in playback.subStreams ?? const <SubStreamModel>[])
        if (!sub.isExternal) sourceFor(playback, sub, includeDvd: includeDvd),
    ].nonNulls.where((source) => source.touch != null).toList();
    if (sources.isEmpty) return;
    if (sources.any((source) => _cache.containsKey(source.key) || _reading.containsKey(source.key))) return;
    final version = '${playback.item.id}|${playback.mediaSourceId}';
    if (!_warmed.add(version)) return;
    _log.info('Picture subtitles of ${playback.item.id}: the server is asked to extract them ahead of a pick');
    final watch = Stopwatch()..start();
    unawaited(sources.first.touch!().then((_) {
      _log.info('Picture subtitles of ${playback.item.id} extracted after ${watch.elapsedMilliseconds} ms');
    }, onError: (Object error) {
      // Asked again on the next play.
      _warmed.remove(version);
      _log.warning('Picture subtitles of ${playback.item.id} could not be extracted ahead: $error');
    }));
  }

  /// Track [index] of [itemId]'s version [mediaSourceId] from the server,
  /// when it is read already or being read - for the timing check, which
  /// then does not download it again. Null when it is neither.
  Future<PgsTimeline>? readAlready(String itemId, String? mediaSourceId, int index) {
    final prefix = '$itemId|$mediaSourceId|$index|';
    for (final key in _cache.keys) {
      if (key.startsWith(prefix)) return Future.value(_cache.peek(key)!);
    }
    for (final MapEntry(:key, :value) in _reading.entries) {
      if (!key.startsWith(prefix)) continue;
      _awaited.add(key);
      return value;
    }
    return null;
  }

  /// Whether the app draws [sub] of [playback] at this moment.
  bool drawing(PlaybackModel playback, SubStreamModel sub) {
    if (!state.active) return false;
    return sourceFor(playback, sub, includeDvd: true)?.key == state.key;
  }

  /// Leaves the subtitles to the player again: a cast device, or a player
  /// in a screen of its own, draws its own. Always false, for [take]'s
  /// callers to use alike.
  bool release() {
    _clear();
    return false;
  }

  void _clear() {
    _load++;
    if (state.key != null) state = const PgsSubtitles();
  }

  Future<void> _read(
    PgsSource source,
    int load,
    SubStreamModel sub,
    PlaybackModel playback, {
    required bool serverFallback,
  }) async {
    final watch = Stopwatch()..start();
    _log.info(
      'PGS #${sub.index} picked: ${state.unseenMeanwhile ? 'nothing draws it' : 'the player draws it'} '
      'while the app reads it',
    );
    for (var attempt = 0;; attempt++) {
      try {
        final timeline = await _readShared(source, sub);
        _keep(source.key, timeline);
        if (load != _load || !mounted) return;
        _log.info('PGS #${sub.index} drawn by the app ${watch.elapsedMilliseconds} ms after the pick');
        // Its first lines may be the app's already (see [_showStart]).
        final handedOver = state.active;
        state = PgsSubtitles(
          itemId: state.itemId,
          key: state.key,
          timeline: timeline,
          unseenMeanwhile: state.unseenMeanwhile,
        );
        // The player still draws it: the pick again, which now finds it read
        // and tells the player to stop.
        if (!handedOver) await _handOver(sub);
        return;
      } on _NotWanted {
        return;
      } catch (error) {
        if (serverFallback && source.fromServer) {
          await _serverDrawsInstead(error, source, load, sub, playback);
          return;
        }
        // The server busy, or a proxy in front of it that gave up waiting on
        // a long extraction: asked again while it is still the pick, rather
        // than leaving it blank until it is picked again.
        if (!_permanent(error) && attempt < retryDelays.length && watch.elapsed < _retryWindow) {
          _log.warning('PGS #${sub.index} not read yet, asked again in ${retryDelays[attempt].inSeconds} s: $error');
          await Future<void>.delayed(retryDelays[attempt]);
          if (load != _load || !mounted) return;
          continue;
        }
        _log.warning('PGS #${sub.index} could not be read, the player draws it: $error');
        // A slow first extraction may succeed on the next pick; a track the
        // server refused or that cannot be read will not.
        if (_permanent(error)) _failed.add(source.key);
        if (load != _load || !mounted) return;
        _clear();
        return;
      }
    }
  }

  /// How long after the pick a read that failed for now is still tried
  /// again: each try can wait minutes for the server's answer, and each one
  /// that timed out is still open on the server.
  static const _retryWindow = Duration(minutes: 5);

  /// How long a read that failed for now waits before it is tried again,
  /// each time: some two minutes in all, about as long as a slow server
  /// takes to extract a film's tracks.
  @visibleForTesting
  static List<Duration> retryDelays = const [
    Duration(seconds: 3),
    Duration(seconds: 10),
    Duration(seconds: 30),
    Duration(seconds: 60),
  ];

  /// [sub] could not be read in a browser, where nothing else draws it: the
  /// server draws it into the video.
  Future<void> _serverDrawsInstead(
    Object error,
    PgsSource source,
    int load,
    SubStreamModel sub,
    PlaybackModel playback,
  ) async {
    _log.warning('PGS #${sub.index} could not be read, the server draws it into the video: $error');
    // A read that timed out may go through later: drawn in for this pick
    // only (not read again while it is picked again for that), and read
    // again on the next.
    final thisPickOnly = _timedOut(error);
    final serverKey = _serverKey(playback.item.id, playback.mediaSourceId, sub.index);
    _failed.add(source.key);
    _serverDraws.add(serverKey);
    try {
      if (load != _load || !mounted) return;
      _clear();
      await _drawOnServer(sub, playback.item.id);
    } finally {
      if (thisPickOnly) {
        _failed.remove(source.key);
        _serverDraws.remove(serverKey);
      }
    }
  }

  /// Picks [sub] of [itemId] again, now that the server is to draw it: the
  /// stream is asked for with the track burned in, from where it plays, as
  /// for any track switch (local-only in a SyncPlay group). Only while it
  /// is still the pick ([_read] checks) of what plays; a later pick of the
  /// track asks for it burned in by itself.
  Future<void> _drawOnServer(SubStreamModel sub, String itemId) async {
    if (ref.read(playBackModel)?.item.id != itemId) return;
    try {
      await selectSubtitleTrack(ref.read, sub, again: true);
    } catch (error) {
      _log.warning('PGS #${sub.index}: the stream with it burned in could not be loaded: $error');
    }
  }

  /// Whether reading again would fail the same way: the server refused the
  /// track, or what it sent is not a track this can read. A timeout (408)
  /// or a busy server (429) is not a refusal.
  static bool _permanent(Object error) =>
      error is FormatException ||
      (error is _HttpStatus && error.code >= 400 && error.code < 500 && error.code != 408 && error.code != 429);

  /// Whether the read ran out of time, here or at the server (408, or 429:
  /// too busy to answer now), rather than being refused or failing.
  static bool _timedOut(Object error) =>
      error is TimeoutException || (error is _HttpStatus && (error.code == 408 || error.code == 429));

  /// The read of [source], shared with any other under way for it.
  Future<PgsTimeline> _readShared(PgsSource source, SubStreamModel sub) {
    final underWay = _reading[source.key];
    if (underWay != null) return underWay;
    late final Future<PgsTimeline> read;
    read = _parse(source, sub).whenComplete(() {
      // One given up may have been asked for again by now.
      if (identical(_reading[source.key], read)) _forgetRead(source.key);
    });
    return _reading[source.key] = read;
  }

  void _forgetRead(String key) {
    _reading.remove(key);
    _started.remove(key);
    _awaited.remove(key);
  }

  /// Reads under way that the timing check waits for too (see
  /// [readAlready]).
  final Set<String> _awaited = {};

  /// How long a track that is coming in goes on without anyone wanting it. A
  /// pick away and back within it joins the same download.
  @visibleForTesting
  static Duration unwantedFor = const Duration(seconds: 5);

  /// Whether anything is to be drawn from track [key] yet. While casting it
  /// always is: the film comes back to this device with its subtitle.
  bool _wanted(String key) =>
      state.key == key || _ahead.containsKey(key) || _awaited.contains(key) || _casting;

  /// The lines of tracks still downloading, as far as they have come (see
  /// [_readStart]), by track.
  final Map<String, PgsTimeline> _started = {};

  /// How much of a download is in when its start is first read, if it has
  /// taken [startAfter] by then; each read after waits for four times as
  /// much. A track that comes in at once is read once, whole.
  @visibleForTesting
  static int startBytes = 256 * 1024;
  @visibleForTesting
  static Duration startAfter = const Duration(milliseconds: 400);

  Future<PgsTimeline> _parse(PgsSource source, SubStreamModel sub) async {
    final watch = Stopwatch()..start();
    final dvd = _isDvd(sub.codec);
    var next = startBytes;
    var reading = false;
    final unwanted = Stopwatch();
    void progress(int received, List<Uint8List> soFar) {
      if (!mounted) throw const _NotWanted();
      // Only here, as the bytes come in: the server has the track ready by
      // then, and nothing it did for it is lost (see [_ask]). Not in a
      // browser, where all of it is in already.
      if (!kIsWeb) {
        if (_wanted(source.key)) {
          unwanted
            ..stop()
            ..reset();
        } else {
          unwanted.start();
          if (unwanted.elapsed >= unwantedFor) {
            _log.info('PGS #${sub.index}: nobody wants it any more, its download stopped at $received bytes');
            // At once, so that a pick from here on starts afresh.
            _forgetRead(source.key);
            throw const _NotWanted();
          }
        }
      }
      // Not in a browser: its client hands the body over whole, and a read
      // of all of it there runs on the page's own thread, beside the full one.
      if (kIsWeb || reading || received < next || watch.elapsed < startAfter) return;
      // Only for a pick that nothing draws meanwhile: elsewhere the player
      // draws the track until it is read whole.
      if (state.key != source.key || !state.unseenMeanwhile || state.complete && state.timeline != null) return;
      reading = true;
      next = received * 4;
      unawaited(_readStart(source.key, BackgroundBytes(soFar), dvd: dvd).whenComplete(() => reading = false));
    }

    final pieces = await source.read(progress);
    final length = pieces.fold(0, (sum, piece) => sum + piece.length);
    final bytes = BackgroundBytes(pieces);
    // Not held on to while they are read.
    pieces.clear();
    final timeline = await _parseInBackground(bytes, dvd: dvd);
    // Keep the original track selected if no pictures could be read.
    if (timeline.isEmpty) throw const FormatException('no subtitles in the stream');
    _log.info(
      'PGS #${sub.index} read: $length bytes, ${timeline.sets.length} lines, '
      'canvas ${timeline.canvasSize}, ${watch.elapsedMilliseconds} ms',
    );
    return timeline;
  }

  /// Reads the start of track [key], [bytes] of it so far, and draws its
  /// lines while it is still the pick and the rest is not in: a long film's
  /// track takes a while to come over a television's wifi.
  Future<void> _readStart(String key, BackgroundBytes bytes, {required bool dvd}) async {
    final PgsTimeline start;
    try {
      start = await _parseStartInBackground(bytes, dvd: dvd);
    } catch (error) {
      // The whole track's read says what is wrong with it.
      return;
    }
    if (start.isEmpty || !_reading.containsKey(key)) return;
    _started[key] = start;
    _showStart(key, start);
  }

  /// Draws [start], the lines of the track picked that are in so far, until
  /// the rest is.
  void _showStart(String key, PgsTimeline start) {
    if (!mounted || state.key != key || !state.unseenMeanwhile) return;
    final timeline = state.timeline;
    if (timeline != null && (state.complete || timeline.sets.length >= start.sets.length)) return;
    _log.info('PGS: ${start.sets.length} lines drawn while the rest of the track is read');
    state = PgsSubtitles(
      itemId: state.itemId,
      key: key,
      timeline: start,
      complete: false,
      unseenMeanwhile: true,
    );
    final sub = _picked;
    if (timeline == null && sub != null) unawaited(_handOver(sub));
  }

  /// Gives the drawing of [sub] to the app. It is still the pick: any other
  /// goes through [take] or [release], and the read's result would not have
  /// been kept.
  Future<void> _handOver(SubStreamModel sub) async {
    final playback = ref.read(playBackModel);
    if (playback == null) return;
    final player = ref.read(videoPlayerProvider);
    // A cast began while it was being read: the device shows its subtitles
    // itself, and has the pick already.
    if (player.isCasting) return;
    await player.setSubtitleTrack(sub, playback);
  }

  /// Where [sub] of [playback] can be read from, if it is a PGS track the
  /// app can read: a .sup on this device for a download or a local file,
  /// and the server's copy of the track for anything streamed. Not live TV,
  /// whose subtitles are part of the broadcast.
  PgsSource? sourceFor(PlaybackModel playback, SubStreamModel sub, {bool includeDvd = false}) {
    final dvd = includeDvd && _isDvd(sub.codec);
    if (sub.index == SubStreamModel.no().index || (!dvd && !isPgsSubtitleCodec(sub.codec))) return null;
    final itemId = playback.item.id;
    final url = sub.url ?? '';
    if (url.isNotEmpty && !url.contains('://')) {
      if (dvd || !url.toLowerCase().endsWith('.sup')) return null;
      final file = File(url);
      if (!file.existsSync()) return null;
      return PgsSource('$itemId|file|$url', url, ([_]) async => [await file.readAsBytes()]);
    }
    if (playback is OfflinePlaybackModel || playback is TvPlaybackModel) return null;
    final mediaSourceId = playback.mediaSourceId;
    // Drawn into the picture by the server already (a transcode the server
    // was told to draw it into, or one a browser started on such a track):
    // drawn again on top, it would show twice.
    if (_burnedIn(playback, sub)) return null;
    // Ask for the original bitmap codec. Jellyfin packages DVD in Matroska.
    final address = subtitleStreamUrl(
      ref,
      itemId: itemId,
      mediaSourceId: mediaSourceId,
      index: sub.index,
      extension: dvd ? 'dvdsub' : 'pgssub',
    );
    if (address.isEmpty) return null;
    final key = '$itemId|$mediaSourceId|${sub.index}|${sub.path}';
    return PgsSource(
      dvd ? 'dvd|$key' : key,
      address,
      ([progress]) => _download(address, progress),
      fromServer: true,
      touch: () => _touch(address),
    );
  }

  /// Whether the server draws [sub] into the video of [playback]: the
  /// transcode's address asks for the subtitle encoded, and for this track
  /// (an address without a track index names none other).
  static bool _burnedIn(PlaybackModel playback, SubStreamModel sub) {
    final params = Uri.tryParse(playback.media?.url ?? '')?.queryParameters;
    if (params == null) return false;
    String? param(String name) =>
        params.entries.firstWhereOrNull((e) => e.key.toLowerCase() == name)?.value.toLowerCase();
    if (param('subtitlemethod') != 'encode') return false;
    final index = int.tryParse(param('subtitlestreamindex') ?? '');
    return index == null || index == sub.index;
  }

  /// How long the server's answer is waited for. The first time a track is
  /// asked for the server extracts it from the whole video before it
  /// answers, which for a Blu-ray remux takes a while.
  static const _answerTimeout = Duration(minutes: 3);

  /// How long a download may go without a byte before it is given up (and
  /// tried again): a television's wifi can drop a connection without
  /// closing it, and the track then stayed "being read" for good, a pick
  /// again joining the same stuck read.
  @visibleForTesting
  static Duration stallTimeout = const Duration(seconds: 30);

  /// Asks the server for [address], and waits for its answer to start.
  /// The request is never dropped before that: a server that sees it go
  /// may stop the extraction it waits on. One not answered in
  /// [_answerTimeout] is left to finish by itself, its answer unread.
  static Future<(http.Client, http.StreamedResponse)> _ask(String address) async {
    final client = http.Client();
    final sent = client.send(http.Request('GET', Uri.parse(address)));
    final http.StreamedResponse response;
    try {
      response = await sent.timeout(_answerTimeout);
    } on TimeoutException {
      unawaited(sent.then((_) {}, onError: (_) {}).whenComplete(client.close));
      rethrow;
    } catch (_) {
      client.close();
      rethrow;
    }
    if (response.statusCode == 200) return (client, response);
    client.close();
    throw _HttpStatus(response.statusCode);
  }

  static Future<List<Uint8List>> _download(String address, [PgsReadProgress? progress]) async {
    final (client, response) = await _ask(address);
    try {
      final pieces = <Uint8List>[];
      var received = 0;
      await for (final chunk in response.stream.timeout(stallTimeout)) {
        pieces.add(chunk is Uint8List ? chunk : Uint8List.fromList(chunk));
        received += chunk.length;
        progress?.call(received, pieces);
      }
      return pieces;
    } finally {
      client.close();
    }
  }

  /// Asks the server for [address] and lets go of the answer as it starts:
  /// the server has the track ready by then (see [warmUp]).
  static Future<void> _touch(String address) async {
    final (client, _) = await _ask(address);
    client.close();
  }
}

/// A download stopped because nobody wants the track any more.
class _NotWanted implements Exception {
  const _NotWanted();
}

class _HttpStatus implements Exception {
  const _HttpStatus(this.code);
  final int code;

  @override
  String toString() => 'HTTP $code';
}
