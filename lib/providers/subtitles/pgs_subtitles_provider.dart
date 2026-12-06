import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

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
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';

final _log = Logger('PgsSubtitles');

/// The names a Blu-ray PGS track goes by: the server's and FFmpeg's.
const _pgsCodecs = {'pgssub', 'pgs', 'hdmv_pgs_subtitle'};

bool isPgsSubtitleCodec(String codec) => _pgsCodecs.contains(codec.toLowerCase());

/// Where a PGS track is read from: the .sup itself.
class PgsSource {
  const PgsSource(this.key, this.location, this.read);

  /// Which track of which video this is.
  final String key;

  /// The file's path or the server's address - which carries the access
  /// token, so it is not for the log.
  final String location;
  final Future<Uint8List> Function() read;
}

/// The PGS track the app is drawing, if it is drawing one.
class PgsSubtitles {
  const PgsSubtitles({this.itemId, this.key, this.timeline});

  final String? itemId;

  /// The track being drawn; null while the player draws whatever is on.
  final String? key;

  /// The track's pictures; null while they are read.
  final PgsTimeline? timeline;

  bool get active => key != null;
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
/// Should the track not be readable - no server to ask, a download error -
/// the player is given it back and draws it as before.
class PgsSubtitlesNotifier extends StateNotifier<PgsSubtitles> {
  PgsSubtitlesNotifier(this.ref) : super(const PgsSubtitles()) {
    // Another video: its tracks are picked again as it loads.
    ref.listen(playBackModel.select((playback) => playback?.item.id), (previous, next) {
      if (state.active && next != state.itemId) _clear();
    });
  }

  final Ref ref;

  /// The tracks read, the last two: switching back and forth between two
  /// languages does not download either again.
  final LinkedHashMap<String, PgsTimeline> _cache = LinkedHashMap();
  static const _cacheSize = 2;

  /// Tracks that could not be read, which the player draws instead.
  final Set<String> _failed = {};

  int _load = 0;

  /// Whether the app draws [sub] of [playback] - and so the player should
  /// not - reading it if it is not read yet. False for anything that is not
  /// a PGS track the app can get at.
  bool take(PlaybackModel playback, SubStreamModel? sub) {
    final source = sub == null ? null : sourceFor(playback, sub);
    if (source == null || _failed.contains(source.key)) {
      _clear();
      return false;
    }
    if (state.key == source.key) return true;
    final load = ++_load;
    final cached = _cache.remove(source.key);
    if (cached != null) _cache[source.key] = cached;
    state = PgsSubtitles(itemId: playback.item.id, key: source.key, timeline: cached);
    if (cached == null) unawaited(_read(source, load, sub!));
    return true;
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
    if (state.active) state = const PgsSubtitles();
  }

  Future<void> _read(PgsSource source, int load, SubStreamModel sub) async {
    final watch = Stopwatch()..start();
    try {
      final bytes = await source.read();
      final timeline = await parsePgsInBackground(bytes);
      // Something that is not a PGS stream reads as nothing at all.
      if (timeline.isEmpty) throw const FormatException('no subtitles in the stream');
      _log.info(
        'PGS #${sub.index} read: ${bytes.length} bytes, ${timeline.sets.length} lines, '
        'canvas ${timeline.canvasSize}, ${watch.elapsedMilliseconds} ms',
      );
      _cache[source.key] = timeline;
      while (_cache.length > _cacheSize) {
        _cache.remove(_cache.keys.first);
      }
      if (load != _load || !mounted) return;
      state = PgsSubtitles(itemId: state.itemId, key: state.key, timeline: timeline);
    } catch (error) {
      _log.warning('PGS #${sub.index} could not be read, the player draws it: $error');
      _failed.add(source.key);
      if (load != _load || !mounted) return;
      _clear();
      final playback = ref.read(playBackModel);
      final current = playback?.mediaStreams?.currentSubStream ?? sub;
      if (playback != null && current.index == sub.index) {
        await ref.read(videoPlayerProvider).setSubtitleTrack(current, playback);
      }
    }
  }

  /// Where [sub] of [playback] can be read from, if it is a PGS track the
  /// app can read: a .sup on this device for a download or a local file,
  /// and the server's copy of the track for anything streamed. Not live TV,
  /// whose subtitles are part of the broadcast.
  PgsSource? sourceFor(PlaybackModel playback, SubStreamModel sub) {
    if (sub.index == SubStreamModel.no().index || !isPgsSubtitleCodec(sub.codec)) return null;
    final itemId = playback.item.id;
    final url = sub.url ?? '';
    if (url.isNotEmpty && !url.contains('://')) {
      if (!url.toLowerCase().endsWith('.sup')) return null;
      final file = File(url);
      if (!file.existsSync()) return null;
      return PgsSource('$itemId|file|$url', url, file.readAsBytes);
    }
    if (playback is OfflinePlaybackModel || playback is TvPlaybackModel) return null;
    final token = ref.read(userProvider)?.credentials.token;
    final mediaSourceId = playback.mediaSourceId;
    // The server hands a track over untouched when it is asked for in its
    // own format: the .sup as the disc had it, extracted from the video (or
    // the file next to it, for one that is not inside).
    final address = buildServerUrl(
      ref,
      pathSegments: ['Videos', itemId, mediaSourceId, 'Subtitles', '${sub.index}', '0', 'Stream.pgssub'],
      queryParameters: authQueryParameters(token),
    );
    if (address.isEmpty) return null;
    return PgsSource('$itemId|$mediaSourceId|${sub.index}|${sub.path}', address, () => _download(address));
  }

  static Future<Uint8List> _download(String address) async {
    // The first time a track is asked for the server extracts it from the
    // whole video, which for a Blu-ray remux takes a while.
    final response = await http.get(Uri.parse(address)).timeout(const Duration(minutes: 3));
    if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}');
    return response.bodyBytes;
  }
}
