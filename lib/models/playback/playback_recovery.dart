import 'dart:async';

/// Why a playback could not start or carry on, as far as the player's own
/// messages tell.
enum PlaybackFailureKind {
  /// The server could not be reached at all. Asking the server for another
  /// stream would fail the same way; the player's own reopening waits it out.
  network,

  /// The server turned the stream down: signed out, not allowed, gone. Any
  /// other stream of it would be turned down too.
  rejected,

  /// The server failed to send the file as it is (an HTTP 5xx).
  serverError,

  /// The file reached the player but could not be read as a film: the
  /// container or the demuxer gave up.
  container,

  /// No decoder here can play the picture. Repackaging leaves the picture as
  /// it is, so only a conversion can help.
  videoDecoder,

  /// No decoder here can play the sound; as [videoDecoder].
  audioDecoder,

  /// The sound device or passthrough would not open. Fixed here, by the
  /// player (see MpvAudioReturn), never by the server.
  audioOutput,

  /// The picture could not be drawn the way it was tried: the film goes on
  /// with sound alone. Opened again another way here, never by the server.
  videoOutput,

  /// A failed open the messages say nothing more about.
  unknown,
}

class PlaybackFailure {
  const PlaybackFailure(
    this.kind, {
    this.httpStatus,
    this.detail = '',
    this.position,
    this.nothingOpen = false,
    this.gaveUp = false,
    this.streamBroke = false,
    this.cleanEnd = false,
  });

  /// The connection to the server broke with the film going: what was read
  /// ahead has been played, and nothing more is coming.
  const PlaybackFailure.brokeOff({this.position, this.detail = '', this.cleanEnd = false})
      : kind = PlaybackFailureKind.network,
        httpStatus = null,
        nothingOpen = false,
        gaveUp = false,
        streamBroke = true;

  final PlaybackFailureKind kind;
  final int? httpStatus;

  /// The message it was told from, for the log.
  final String detail;

  /// Where the film stood when it failed, when the player knows; null for a
  /// file that never opened (it failed at the start it was opened at).
  final Duration? position;

  /// The player has nothing open: the file did not open at all, rather than
  /// one of its tracks failing while the rest plays.
  final bool nothingOpen;

  /// The player has stopped trying to open it (see LibMPV's reopening).
  final bool gaveUp;

  /// See [PlaybackFailure.brokeOff]: the film is asked for again where it
  /// stands, as it was, once the server answers (see StreamReturn).
  final bool streamBroke;

  /// With [streamBroke]: the player read the file to an end, and nothing was
  /// said of the network. Only such an end can be where the file really stops.
  final bool cleanEnd;

  /// Whether playback is over unless something else is tried: the player
  /// gave up, or has nothing open for a reason another reopen will not mend.
  /// A network failure is waited out by the player's own reopening, until it
  /// gives up.
  bool get endsPlayback => gaveUp || (nothingOpen && kind != PlaybackFailureKind.network);

  PlaybackFailure _with({bool? nothingOpen, bool? gaveUp}) => PlaybackFailure(
        kind,
        httpStatus: httpStatus,
        detail: detail,
        position: position,
        nothingOpen: nothingOpen ?? this.nothingOpen,
        gaveUp: gaveUp ?? this.gaveUp,
        streamBroke: streamBroke,
      );

  /// This failure, as the player giving up on the open.
  PlaybackFailure asGivenUp() => _with(nothingOpen: true, gaveUp: true);

  @override
  String toString() =>
      'PlaybackFailure(${kind.name}${httpStatus != null ? ' $httpStatus' : ''}: $detail'
      '${streamBroke ? ', broke off' : gaveUp ? ', gave up' : nothingOpen ? ', nothing open' : ''})';
}

final _httpStatus = RegExp(r'HTTP error (\d{3})');

/// libcurl's own words for a server that could not be reached or stopped
/// answering.
const _curlNetwork = [
  'Could not connect to server',
  'Could not resolve',
  'Timeout was reached',
  'SSL connect error',
  'Server returned nothing',
  'Failure when receiving data from the peer',
  'Failed sending data to the peer',
  'Transferred a partial file',
];

/// What a single error line from mpv says about a failed playback, or null
/// for one that says nothing (a warning, a line from a part that does not
/// stop playback). [prefix] and [level] are mpv's own.
PlaybackFailureKind? classifyMpvLine(String prefix, String level, String text) {
  // FFmpeg writes the server's answer ("HTTP error 404 Not Found") as a
  // warning, and what follows from it ("Failed to open") says nothing of
  // the status: taken at either level.
  final status = int.tryParse(_httpStatus.firstMatch(text)?.group(1) ?? '');
  if (status != null && status >= 400 && (level == 'warn' || level == 'error' || level == 'fatal')) {
    // Not there just now, rather than unable to send this file: a server
    // that is starting, or the proxy in front of one that is down. Taken for
    // the file's fault it cost the rest of the film its quality.
    if (status >= 502 && status <= 504) return PlaybackFailureKind.network;
    return status >= 500 ? PlaybackFailureKind.serverError : PlaybackFailureKind.rejected;
  }
  if (level != 'error' && level != 'fatal') return null;
  if (text.startsWith('Could not open/initialize audio device') || prefix == 'ao') {
    return PlaybackFailureKind.audioOutput;
  }
  // Only once every decoder, software included, has been tried: a hardware
  // decoder that will not open ("Could not open codec") falls back by itself.
  // mpv names the stream's codec here ('eac3'), never the decoder: with
  // passthrough on, its spdif wrapper failing reads the same, and as
  // nothing on this side plays the track then, it is the server's to
  // convert like any other.
  if (text.startsWith('Failed to initialize a decoder')) {
    return switch (prefix) {
      'vd' => PlaybackFailureKind.videoDecoder,
      'ad' => PlaybackFailureKind.audioDecoder,
      _ => null,
    };
  }
  if (text.startsWith('tcp:') ||
      text.contains('Failed to resolve hostname') ||
      text.contains('Connection refused') ||
      text.contains('Connection timed out') ||
      text.contains('Network is unreachable') ||
      text.contains('TLS handshake') ||
      text.contains('Connection reset') ||
      text.contains('Stream ends prematurely') ||
      // The same from curl, which reads the network on Windows.
      _curlNetwork.any(text.contains)) {
    return PlaybackFailureKind.network;
  }
  if (text.startsWith('Failed to recognize file format') ||
      text.contains('Invalid data found when processing input') ||
      text.contains('EBML header parsing failed') ||
      text.contains('moov atom not found') ||
      prefix == 'demux' ||
      prefix == 'lavf' ||
      prefix == 'ffmpeg/demuxer') {
    return PlaybackFailureKind.container;
  }
  if (text.startsWith('Failed to open')) return PlaybackFailureKind.unknown;
  return null;
}

/// Whether the line alone ends playback of its track, without waiting for
/// the open to stall: mpv has tried every decoder it has, software
/// included, by the time it says so.
bool isTrackFatal(PlaybackFailureKind? kind) =>
    kind == PlaybackFailureKind.videoDecoder || kind == PlaybackFailureKind.audioDecoder;

/// The one failure that best explains a stalled open from the error lines
/// mpv wrote while it tried, in order. What the server said wins over what
/// followed from it ("Failed to open" after an HTTP 500 is the 500).
PlaybackFailure classifyStalledOpen(Iterable<({PlaybackFailureKind kind, String text})> lines) {
  const precedence = [
    PlaybackFailureKind.rejected,
    PlaybackFailureKind.serverError,
    PlaybackFailureKind.network,
    PlaybackFailureKind.videoDecoder,
    PlaybackFailureKind.audioDecoder,
    PlaybackFailureKind.container,
    PlaybackFailureKind.audioOutput,
  ];
  for (final kind in precedence) {
    final line = lines.where((l) => l.kind == kind).firstOrNull;
    if (line == null) continue;
    return PlaybackFailure(
      kind,
      httpStatus: int.tryParse(_httpStatus.firstMatch(line.text)?.group(1) ?? ''),
      detail: line.text,
    );
  }
  return PlaybackFailure(PlaybackFailureKind.unknown, detail: lines.lastOrNull?.text ?? 'no error message');
}

/// The failure to tell at a reopen of a load that has not come in, or null
/// when it is no failure the player can vouch for. Only once mpv itself says
/// it has nothing open ([idleActive] `yes`): a player that cannot be asked
/// (the web build, a property read that failed) reopens on a slow start as
/// well, and that is no reason to ask the server for another stream.
PlaybackFailure? stalledOpenFailure({
  required String? idleActive,
  required Iterable<({PlaybackFailureKind kind, String text})> lines,
}) =>
    idleActive == 'yes' ? classifyStalledOpen(lines)._with(nothingOpen: true) : null;

/// A step down from playing the file as it is.
enum RecoveryRung {
  /// The server repackages the file (direct play off). Same picture and
  /// sound, another container.
  remux,

  /// The server converts the file (direct stream off too).
  transcode,
}

/// What to ask the server for on a step of the ladder: the same item,
/// version, tracks, quality and position as the playback that failed, only
/// with less of it played as it is.
class RecoveryRequest {
  const RecoveryRequest(this.rung, {this.allowVideoStreamCopy, this.allowAudioStreamCopy});

  final RecoveryRung rung;

  /// False when the picture has to be converted: a decoder here could not
  /// play it, so a copy of it would fail again. Null leaves it to the server.
  final bool? allowVideoStreamCopy;
  final bool? allowAudioStreamCopy;

  bool get enableDirectPlay => false;
  bool get enableDirectStream => rung == RecoveryRung.remux;

  @override
  bool operator ==(Object other) =>
      other is RecoveryRequest &&
      other.rung == rung &&
      other.allowVideoStreamCopy == allowVideoStreamCopy &&
      other.allowAudioStreamCopy == allowAudioStreamCopy;

  @override
  int get hashCode => Object.hash(rung, allowVideoStreamCopy, allowAudioStreamCopy);

  @override
  String toString() =>
      'RecoveryRequest(${rung.name}'
      '${allowVideoStreamCopy == false ? ', no video copy' : ''}'
      '${allowAudioStreamCopy == false ? ', no audio copy' : ''})';
}

/// The steps left for one item. Each rung is tried at most once per item
/// start, and nothing puts a rung back mid-file - not even a long stretch of
/// good playback (Jellyfin's Android TV app forgives its count after 30 s; a
/// file that fails again after that here gets the error, not a loop).
class PlaybackRecoveryLadder {
  final Set<RecoveryRung> _spent = {};

  /// The last step taken, which further reloads of this item keep to (a
  /// track switch after a fall back to the server stays on the server).
  RecoveryRequest? floor;

  bool spent(RecoveryRung rung) => _spent.contains(rung);

  /// The next step for [failure], or null for none. [throughServer] says the
  /// failed playback was already the server's stream (a transcode or remux),
  /// not the file as it is.
  RecoveryRequest? next(PlaybackFailure failure, {required bool throughServer}) {
    final request = _choose(failure, throughServer: throughServer);
    if (request != null) {
      _spent.add(request.rung);
      floor = request;
    }
    return request;
  }

  /// Takes back [request], which loaded nothing (the server could not be
  /// asked, or the person moved on while it was): its rung can be tried
  /// again and the floor goes back to [floorBefore]. No loop: a failure
  /// comes once per load, and this loaded nothing.
  void giveBack(RecoveryRequest request, RecoveryRequest? floorBefore) {
    _spent.remove(request.rung);
    floor = floorBefore;
  }

  RecoveryRequest? _choose(PlaybackFailure failure, {required bool throughServer}) {
    switch (failure.kind) {
      case PlaybackFailureKind.network:
      case PlaybackFailureKind.rejected:
      case PlaybackFailureKind.audioOutput:
      case PlaybackFailureKind.videoOutput:
        return null;
      case PlaybackFailureKind.videoDecoder:
      case PlaybackFailureKind.audioDecoder:
        // A remux hands the decoder the same stream: straight to a
        // conversion of the track that failed, once.
        if (spent(RecoveryRung.transcode)) return null;
        return RecoveryRequest(
          RecoveryRung.transcode,
          allowVideoStreamCopy: failure.kind == PlaybackFailureKind.videoDecoder ? false : null,
          allowAudioStreamCopy: failure.kind == PlaybackFailureKind.audioDecoder ? false : null,
        );
      case PlaybackFailureKind.serverError:
      case PlaybackFailureKind.container:
      case PlaybackFailureKind.unknown:
        // A server stream the app was handed from the start has nothing to
        // step down to: asking again gives the same stream.
        if (throughServer && !spent(RecoveryRung.remux)) return null;
        if (!spent(RecoveryRung.remux) && !spent(RecoveryRung.transcode)) {
          return const RecoveryRequest(RecoveryRung.remux);
        }
        if (!spent(RecoveryRung.transcode)) return const RecoveryRequest(RecoveryRung.transcode);
        return null;
    }
  }
}

/// The query parameters that change between two answers for the same plan.
const _volatileParameters = {'playsessionid', 'apikey', 'api_key', 'starttimeticks', 'deviceid', 'tag'};

/// [url] without what differs between two answers for the same plan (the
/// session, the key, the start): equal for the same stream asked for twice.
String planSignature(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return url;
  final kept =
      uri.queryParametersAll.entries
          .where((e) => !_volatileParameters.contains(e.key.toLowerCase()))
          .map((e) => '${e.key.toLowerCase()}=${[...e.value]..sort()}')
          .toList()
        ..sort();
  return '${uri.path.toLowerCase()}?${kept.join('&')}';
}

/// How a step of the ladder went.
enum RecoveryOutcome {
  /// The server's stream is loading.
  reloaded,

  /// The server answered with the plan that just failed; the next rung is
  /// tried, if any.
  samePlan,

  /// The server had nothing to offer, or could not be asked.
  unavailable,

  /// The person moved on (another item, the player closed) while the server
  /// was asked; nothing was loaded.
  cancelled,
}

/// Whether [failure] leaves the player with nothing to show but an error,
/// rather than loading on for ever. [serverCanHelp] says the item is the
/// server's to step down for (see [PlaybackRecovery]); a file on this
/// device, a download or live TV has no such step, and its error shows at
/// once. For the server's items [outcome] is how the recovery went, and
/// [stepUnderWay] says a step was already loading when the failure came (it
/// is most likely that step's stream, which the step sees to).
bool failureShowsError(
  PlaybackFailure failure, {
  required bool serverCanHelp,
  RecoveryOutcome? outcome,
  bool stepUnderWay = false,
}) {
  if (!failure.endsPlayback) return false;
  if (!serverCanHelp) return true;
  if (stepUnderWay) return false;
  return outcome == null || outcome == RecoveryOutcome.unavailable || outcome == RecoveryOutcome.samePlan;
}

/// One step for [PlaybackRecovery.reload] to carry out.
class RecoveryAttempt {
  const RecoveryAttempt({required this.request, required this.position, required this.isCurrent});

  final RecoveryRequest request;

  /// Where to start the server's stream: where the failed one stood.
  final Duration position;

  /// Whether the attempt still stands; checked after every wait, and before
  /// anything is loaded.
  final bool Function() isCurrent;
}

/// Plays on through the server when the player could not play a file as it
/// is. Bounded: each rung once per item start, one step at a time, nothing
/// asked of the server before a classified failure, and nothing loaded once
/// the person has moved on.
class PlaybackRecovery {
  PlaybackRecovery({required this.reload, this.onStep, this.onSettled});

  /// Asks the server for [RecoveryAttempt.request] and loads its stream.
  final Future<RecoveryOutcome> Function(RecoveryAttempt attempt) reload;

  /// Told of the first step taken for a failure, for the notice.
  final void Function(RecoveryRequest request)? onStep;

  /// Told how each failure that was seen to ended, a failure that waited for
  /// a step included, for the error to show once nothing more is tried.
  final void Function(PlaybackFailure failure, RecoveryOutcome? outcome)? onSettled;

  PlaybackRecoveryLadder _ladder = PlaybackRecoveryLadder();
  String? _itemId;
  int _generation = 0;
  int _reloadTurn = 0;
  bool _busy = false;
  Future<RecoveryOutcome?> Function()? _pending;

  /// The step later reloads of [itemId] keep to, if one was taken.
  RecoveryRequest? floorFor(String itemId) => itemId == _itemId ? _ladder.floor : null;

  bool get busy => _busy;

  /// A load is starting. One the recovery made itself changes nothing; any
  /// other cancels a step under way, and one of another item starts its
  /// ladder afresh.
  void beginLoad(String itemId, {bool recovering = false}) {
    if (recovering) return;
    _generation++;
    if (itemId != _itemId) {
      _itemId = itemId;
      _ladder = PlaybackRecoveryLadder();
    }
  }

  /// A reload of the playing item (a track or quality switch, a recovery
  /// step) is asking the server. The check it gets fails once a later
  /// reload has asked, a load of anything else has started or the player
  /// was set up again ([reset]): only the latest answer may be loaded. A
  /// close is the reload's own to see (the model is let go of).
  bool Function() beginReload() {
    final turn = ++_reloadTurn;
    final generation = _generation;
    return () => turn == _reloadTurn && generation == _generation;
  }

  /// The player was closed or set up for a new play: nothing under way
  /// carries on, and the next play starts from the file as it is.
  void reset() {
    _generation++;
    _pending = null;
    _itemId = null;
    _ladder = PlaybackRecoveryLadder();
  }

  /// Handles [failure] of [itemId]. [startedAt] is where the failed load was
  /// opened, used when the failure has no position of its own. Returns how
  /// it went, or null when no step was taken.
  Future<RecoveryOutcome?> onFailure(
    PlaybackFailure failure, {
    required String itemId,
    required bool throughServer,
    required Duration startedAt,
  }) async {
    if (itemId != _itemId) return null;
    if (_busy) {
      // Most likely the stream the step is loading, failing as it opens:
      // seen to once the step is done, if it still stands.
      _pending = () => onFailure(failure, itemId: itemId, throughServer: throughServer, startedAt: startedAt);
      return null;
    }
    final generation = _generation;
    final ladder = _ladder;
    bool isCurrent() => generation == _generation && identical(ladder, _ladder);
    final position = failure.position != null && failure.position! > Duration.zero ? failure.position! : startedAt;

    _busy = true;
    _pending = null;
    RecoveryOutcome? outcome;
    try {
      var server = throughServer;
      while (true) {
        final floorBefore = ladder.floor;
        final request = ladder.next(failure, throughServer: server);
        if (request == null) return outcome;
        // One notice per failure, however many rungs it takes.
        if (outcome == null) onStep?.call(request);
        outcome = await reload(RecoveryAttempt(request: request, position: position, isCurrent: isCurrent));
        if (!isCurrent()) outcome = RecoveryOutcome.cancelled;
        if (outcome == RecoveryOutcome.cancelled || outcome == RecoveryOutcome.unavailable) {
          ladder.giveBack(request, floorBefore);
          return outcome;
        }
        if (outcome != RecoveryOutcome.samePlan) return outcome;
        // The same plan: step down once more if there is a rung left; the
        // ladder runs out, so this ends.
        server = true;
      }
    } finally {
      _busy = false;
      onSettled?.call(failure, isCurrent() ? outcome : RecoveryOutcome.cancelled);
      final pending = _pending;
      _pending = null;
      if (pending != null && outcome == RecoveryOutcome.reloaded && isCurrent()) unawaited(pending());
    }
  }
}

/// Collects the error lines of one open, for [classifyStalledOpen]. Bounded,
/// so a file that logs an error per frame costs nothing.
class OpenErrorLog {
  static const _limit = 24;
  final List<({PlaybackFailureKind kind, String text})> _lines = [];

  List<({PlaybackFailureKind kind, String text})> get lines => List.unmodifiable(_lines);

  void clear() => _lines.clear();

  /// Whether the network or the server was at fault in any of it.
  bool get namesTheNetwork => _lines.any(
        (line) => switch (line.kind) {
          PlaybackFailureKind.network || PlaybackFailureKind.serverError || PlaybackFailureKind.rejected => true,
          _ => false,
        },
      );

  /// Keeps the line when it says something; returns what it says.
  PlaybackFailureKind? add(String prefix, String level, String text) {
    final kind = classifyMpvLine(prefix, level, text);
    if (kind == null) return null;
    if (_lines.length >= _limit) _lines.removeAt(0);
    _lines.add((kind: kind, text: text));
    return kind;
  }
}
