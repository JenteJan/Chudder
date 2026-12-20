import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show compute;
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

final _log = Logger('PgsSubtitles');

/// A PGS track read away from the UI thread: in an isolate, or on the web a
/// segment at a time with frames let in between (see [runSteppedWork]). A
/// film's track is tens of megabytes, a second and more of work in one go.
Future<PgsTimeline> parsePgsTimelineInBackground(Uint8List bytes) =>
    runSteppedWork(() => _PgsRead(bytes), debugName: 'PGS track');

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
  const PgsSource(this.key, this.location, this.read, {this.fromServer = false});

  /// Which track of which video this is.
  final String key;

  /// The file's path or the server's address - which carries the access
  /// token, so it is not for the log.
  final String location;
  final Future<Uint8List> Function() read;

  /// The server's copy of a track of what it streams: one it can draw into
  /// the video instead.
  final bool fromServer;
}

/// The PGS track the app is drawing, if it is drawing one.
class PgsSubtitles {
  const PgsSubtitles({this.itemId, this.key, this.timeline});

  final String? itemId;

  /// The track picked, drawn by the app once it is read; null while the
  /// player draws whatever is on.
  final String? key;

  /// The track's pictures; null while they are read.
  final PgsTimeline? timeline;

  /// The app draws the track: it is read. Until then the player draws it.
  bool get active => key != null && timeline != null;

  /// The track is picked and being read; the player draws it meanwhile.
  bool get loading => key != null && timeline == null;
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
///
/// Should the track not be readable - no server to ask, a download error -
/// the player keeps drawing it.
class PgsSubtitlesNotifier extends StateNotifier<PgsSubtitles> {
  PgsSubtitlesNotifier(this.ref) : super(const PgsSubtitles()) {
    // Another video: its tracks are picked again as it loads.
    ref.listen(playBackModel.select((playback) => playback?.item.id), (previous, next) {
      if (state.key != null && next != state.itemId) _clear();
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
  bool take(PlaybackModel playback, SubStreamModel? sub, {bool includeDvd = false, bool serverFallback = false}) {
    final source = sub == null ? null : sourceFor(playback, sub, includeDvd: includeDvd);
    if (source == null || _failed.contains(source.key)) {
      _clear();
      return false;
    }
    if (state.key == source.key) return state.active;
    final load = ++_load;
    final cached = _cache.get(source.key);
    state = PgsSubtitles(itemId: playback.item.id, key: source.key, timeline: cached);
    if (cached == null) unawaited(_read(source, load, sub!, playback, serverFallback: serverFallback));
    return cached != null;
  }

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
    if (_cache.containsKey(source.key) || _reading.containsKey(source.key)) return;
    _log.info('PGS #${sub!.index} of ${playback.item.id} read ahead of its pick');
    unawaited(_readShared(source, sub).then((timeline) {
      _cache[source.key] = timeline;
    }, onError: (Object error) {
      _log.warning('PGS #${sub.index} could not be read ahead: $error');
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
      if (key.startsWith(prefix)) return value;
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
    _log.info('PGS #${sub.index} picked: the player draws it while the app reads it');
    try {
      final timeline = await _readShared(source, sub);
      _cache[source.key] = timeline;
      if (load != _load || !mounted) return;
      _log.info('PGS #${sub.index} drawn by the app ${watch.elapsedMilliseconds} ms after the pick');
      state = PgsSubtitles(itemId: state.itemId, key: state.key, timeline: timeline);
      // The player still draws it: the pick again, which now finds it read
      // and tells the player to stop.
      await _handOver(sub);
    } catch (error) {
      if (serverFallback && source.fromServer) {
        _log.warning('PGS #${sub.index} could not be read, the server draws it into the video: $error');
        // A read that timed out may go through later: drawn in for this
        // pick only (not read again while it is picked again for that), and
        // read again on the next.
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
        return;
      }
      _log.warning('PGS #${sub.index} could not be read, the player draws it: $error');
      // A slow first DVD extraction may succeed on the next pick; a track
      // the server refused or that cannot be read will not.
      if (!_isDvd(sub.codec) || _permanent(error)) _failed.add(source.key);
      if (load != _load || !mounted) return;
      _clear();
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
  Future<PgsTimeline> _readShared(PgsSource source, SubStreamModel sub) =>
      _reading[source.key] ??= _parse(source, sub).whenComplete(() {
        _reading.remove(source.key);
      });

  static Future<PgsTimeline> _parse(PgsSource source, SubStreamModel sub) async {
    final watch = Stopwatch()..start();
    final bytes = await source.read();
    final timeline = _isDvd(sub.codec) ? await compute(parseVobSub, bytes) : await parsePgsTimelineInBackground(bytes);
    // Keep the original track selected if no pictures could be read.
    if (timeline.isEmpty) throw const FormatException('no subtitles in the stream');
    _log.info(
      'PGS #${sub.index} read: ${bytes.length} bytes, ${timeline.sets.length} lines, '
      'canvas ${timeline.canvasSize}, ${watch.elapsedMilliseconds} ms',
    );
    return timeline;
  }

  /// Gives the drawing of [sub] to the app. It is still the pick: any other
  /// goes through [take] or [release], and the read's result would not have
  /// been kept.
  Future<void> _handOver(SubStreamModel sub) async {
    final playback = ref.read(playBackModel);
    if (playback == null) return;
    await ref.read(videoPlayerProvider).setSubtitleTrack(sub, playback);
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
      return PgsSource('$itemId|file|$url', url, file.readAsBytes);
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
    return PgsSource(dvd ? 'dvd|$key' : key, address, () => _download(address), fromServer: true);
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

  static Future<Uint8List> _download(String address) async {
    // The first time a track is asked for the server extracts it from the
    // whole video, which for a Blu-ray remux takes a while.
    final response = await http.get(Uri.parse(address)).timeout(const Duration(minutes: 3));
    if (response.statusCode != 200) throw _HttpStatus(response.statusCode);
    return response.bodyBytes;
  }
}

class _HttpStatus implements Exception {
  const _HttpStatus(this.code);
  final int code;

  @override
  String toString() => 'HTTP $code';
}
