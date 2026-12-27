import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import 'package:clock/clock.dart' as time;
import 'package:logging/logging.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/screens/video_player/components/casting_placeholder.dart';
import 'package:chudder/wrappers/players/base_player.dart';
import 'package:chudder/wrappers/players/cast/awake_timer.dart';
import 'package:chudder/wrappers/players/cast/remote_stream.dart';
import 'package:chudder/wrappers/players/dlna_discovery.dart';
import 'package:chudder/wrappers/players/local_media_proxy.dart';
import 'package:chudder/wrappers/players/player_states.dart';
import 'package:chudder/wrappers/players/remote_device.dart';
import 'package:chudder/wrappers/players/upnp_xml.dart';

const _avTransport = 'urn:schemas-upnp-org:service:AVTransport:1';
const _renderingControl = 'urn:schemas-upnp-org:service:RenderingControl:1';

final _log = Logger('Cast.dlna');

/// A [BasePlayer] that drives a DLNA/UPnP MediaRenderer (LG/Samsung TVs, Sonos,
/// generic DLNA "play to" targets) via AVTransport SOAP actions. Playback happens
/// on the remote device; this class sends commands and polls the renderer's
/// transport/position state back into a [PlayerState] stream.
class DlnaPlayer extends BasePlayer implements RemotePlayer, RemoteStreamPlayer, FedPlayer {
  DlnaPlayer(this._renderer, this._streamBuilder,
      {this.image, this.castServerBase, this.onSessionEnded, RemoteStreamLadder? ladder})
      : _ladder = ladder ?? RemoteStreamLadder();

  DlnaRenderer get renderer => _renderer;
  DlnaRenderer _renderer;

  /// Looks for the television with an id: webOS starts its service again on
  /// another port after a crash, and refused every command at the old one.
  @visibleForTesting
  Future<DlnaRenderer?> Function(String id) find = DlnaDiscovery.find;
  Future<void>? _finding;
  DateTime? _soughtAt;

  /// Addresses a command was refused at: nothing listens there any more.
  final _refusedAt = <Uri>{};

  /// Where [url] is now, when its television refused the connection and is
  /// found at another address; null when it is not.
  Future<Uri?> _movedTo(Uri url) async {
    if (!_refusedAt.remove(url) || _disposed) return null;
    final before = _renderer;
    final sought = _soughtAt;
    if (_finding == null && (sought == null || time.clock.now().difference(sought) > const Duration(seconds: 10))) {
      _soughtAt = time.clock.now();
      _finding = find(before.id).then((found) {
        if (found == null || _disposed || found.avTransportControlUrl == _renderer.avTransportControlUrl) return;
        _log.info('"${found.name}" answers at port ${found.avTransportControlUrl.port} now');
        _renderer = found;
      }).whenComplete(() => _finding = null);
    }
    await _finding;
    if (_disposed || identical(before, _renderer)) return null;
    return url == before.avTransportControlUrl
        ? _renderer.avTransportControlUrl
        : url == before.renderingControlUrl
        ? _renderer.renderingControlUrl
        : null;
  }

  /// Item backdrop/poster shown behind the casting placeholder (same as the
  /// Chromecast path).
  final ImageProvider? image;

  /// Builds the URL for the *current* item, on demand at load time (see
  /// [RemoteStreamBuilder]). Lazy so connect-before-play and item/track switching
  /// work — uniform with the other cast paths.
  final RemoteStreamBuilder _streamBuilder;

  // Track/quality overrides; changing one rebuilds the stream and reloads (the
  // renderer can't switch tracks itself). Null = use the source defaults, which
  // lets the original file direct-play.
  int? _audioStreamIndex;
  int? _subtitleStreamIndex;
  bool _subtitlePicked = false;
  int? _maxBitrate;

  /// Whether the stream on the renderer is a server-side transcode, as the
  /// server decided for the current selection. A transcode stream is generated
  /// from the requested start position and its renderer-reported duration is
  /// unreliable, so the timeline is handled differently from a direct stream
  /// (a complete, fully-seekable file).
  ///
  /// Taken from what was actually built rather than guessed from the
  /// selection: a text subtitle goes out as a sidecar with the file
  /// direct-playing, and guessing "subtitle means transcode" made the renderer
  /// play from the start while the app showed the resume point.
  bool _isTranscoding = false;

  /// Media position the current stream begins at. For a transcode the server
  /// starts encoding here, so the renderer's RelTime is relative to it and we
  /// add it back to report the true position. Zero for a direct stream (the
  /// whole file, where RelTime is already absolute).
  Duration _streamStartOffset = Duration.zero;

  /// Optional power-user override: a plain-http, LAN-reachable Jellyfin base URL
  /// the renderer can fetch directly. When unset, the stream is proxied through
  /// the phone instead (the zero-config default).
  final String? castServerBase;

  // Hardly any of them does https, or finds the server by its name.
  @override
  late final ValueListenable<RemoteFeed?> feed = ValueNotifier(
    (castServerBase ?? '').isEmpty ? RemoteFeed.throughApp : RemoteFeed.direct,
  );

  /// Called when the renderer's session ends outside the app — it stopped, was
  /// taken over by another source, or went unreachable (turned off). Lets the
  /// app restore local playback instead of looking stuck "casting".
  final VoidCallback? onSessionEnded;

  @override
  String get deviceName => renderer.name;

  // DLNA renderers just pull a stream; the phone stays the session owner and
  // must keep reporting progress for watched-state to update.
  @override
  bool get reportsOwnProgress => false;

  final StreamController<PlayerState> _stateController = StreamController.broadcast();
  final HttpClient _http = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  final LocalMediaProxy _proxy = LocalMediaProxy();
  Timer? _statusPoll;

  /// A resume position to apply once the renderer reports it's actually playing.
  Duration? _pendingSeek;

  /// From where on a film that is gone on with is worth a seek at its start.
  static const worthSeeking = Duration(seconds: 5);

  /// Another place was picked between Play and the first picture; it may have
  /// been gone to by the time the load is done.
  bool _soughtOnStart = false;

  /// Where a resume was sent, until the renderer is seen to be there.
  Duration? _resumeCheck;

  /// The place it was last sent to in the file itself, and the first one it
  /// told of after that: until it is there or plays on from elsewhere, that is
  /// where a film handed over again goes on. webOS at times hangs seconds into
  /// a file and refuses the seek, all the while saying that it plays.
  Duration? _askedPlace;
  Duration? _seenSinceAsked;

  /// Whether this television tells how far it is, which not all do.
  bool _hasClock = false;

  /// Until this time, ignore polled play-state/position so a just-issued local
  /// command (play/pause/seek) isn't immediately undone by a lagging poll. After
  /// it expires the renderer's reported state is authoritative again, so changes
  /// made on the TV itself are reflected back.
  DateTime? _commandGuardUntil;

  /// True once the renderer has reported active playback — used to tell an
  /// external stop/takeover apart from never having started.
  bool _wasActive = false;

  /// When the renderer was last seen playing, to carry its position forward
  /// across a stretch in which the app was not polling it (phone locked).
  DateTime? _lastPlayingPollAt;

  /// The clock behind [_lastPlayingPollAt]; replaced in tests.
  @visibleForTesting
  DateTime Function() clock = () => time.clock.now();
  DateTime Function() get _clock => clock;
  int _consecutivePollFailures = 0;
  DateTime? _unansweredSince;

  /// When it last answered again after some seconds out of reach.
  DateTime? _backInReachAt;

  /// How long the renderer may be out of reach before it counts as gone: a
  /// phone that changes access point is away for some seconds.
  @visibleForTesting
  Duration unreachableLimit = const Duration(seconds: 20);

  final _retries = RemoteStreamRetries();
  Timer? _breakDelay;

  /// Since when the renderer has waited for more of a stream that played.
  DateTime? _stalledSince;
  static const _stallLimit = Duration(seconds: 45);

  /// webOS says it plays on when it has run dry, with its clock standing still:
  /// a phone that slept for longer than it had film left it like that for good.
  final _standstill = StandstillWatch(const Duration(seconds: 20));

  /// Where the stream began to play, for how long it has.
  Duration? _playedFrom;

  /// A pause the renderer refused, as it does while it still starts: owed to
  /// it once it plays.
  bool _pauseOwed = false;

  /// How often it said no to this pause: some never pause what the server
  /// converts.
  int _pausesRefused = 0;
  DateTime? _commandedAt;
  int _seeks = 0;
  bool _endedSignaled = false;

  /// One-shot guard for a *natural* end of the item, kept separate from
  /// [_endedSignaled]: a finish must advance the episode, an external stop must
  /// hand playback back to the phone, and neither may fire twice.
  bool _completedSignaled = false;

  /// Set while [loadVideo] is mid-flight (track/quality reload). The reload
  /// sends its own Stop, which the poll would otherwise read as an external
  /// stop and tear the whole session down — so we suppress that during a load.
  bool _loading = false;

  /// Whether a URI has ever been set on the renderer this session — Play
  /// before that only produces UPnP 701 errors.
  bool _hasMedia = false;

  /// Guards the resume-refused → rebuild-stream recovery from recursing
  /// (loadVideo calls play() again).
  bool _resumeRebuildInProgress = false;

  /// Where a live transcode is about to be restarted, after a seek. A
  /// transcode has no seek of its own: the television takes a UPnP Seek on one
  /// with a 200 and stays where it was (or answers 710/711), so the stream is
  /// rebuilt from the target instead. Owns the shown position until it lands.
  Duration? _restartTarget;

  /// Lets a burst of skips settle into one restart; each costs seconds.
  Timer? _restartTimer;

  /// A restart is loading — a second one waits for it rather than racing it.
  bool _restartInFlight = false;

  /// A status poll is waiting on the renderer; the next tick is skipped
  /// rather than stacked behind a television that is slow to answer.
  bool _polling = false;

  /// The address the renderer was last handed, to tell this stream from one
  /// somebody else has since put on it.
  Uri? _handedOver;

  /// Whether the renderer names a stream that is not the one it was handed.
  /// Only a different host, port or path counts: renderers are free to write
  /// the same address their own way, and one that reports none says nothing.
  bool _playingSomethingElse(String? positionInfo) {
    final ours = _handedOver;
    final reported = positionInfo == null ? null : _tag(positionInfo, 'TrackURI');
    if (ours == null || reported == null || reported.isEmpty) return false;
    final theirs = Uri.tryParse(reported);
    if (theirs == null || !theirs.hasAuthority) return false;
    return theirs.host != ours.host || theirs.port != ours.port || theirs.path != ours.path;
  }

  /// The item's real runtime, for transcodes: the renderer reports a bogus
  /// growing TrackDuration for a live transcode, and without a duration the
  /// UI has no end time and looks stuck loading.
  Duration? Function()? _knownDuration;

  /// The current item, for the renderer's own now-playing display.
  RemoteMedia? Function()? _media;

  /// Which stream of the current item the renderer gets, and what it could
  /// not play before.
  final RemoteStreamLadder _ladder;

  /// When the renderer was told to play a stream it has not begun yet; null
  /// once it plays.
  DateTime? _startAskedAt;

  /// Whether it has shown any sign of working on it (TRANSITIONING).
  bool _startTransitioned = false;

  /// Since when it has said STOPPED while it should be starting. Some say so
  /// for a moment on their way to PLAYING, and after a finished item.
  DateTime? _startStoppedSince;
  Duration _startPosition = Duration.zero;

  /// How long a renderer gets to start the file, and a transcode, which the
  /// server has to begin first.
  @visibleForTesting
  Duration startLimit = const Duration(seconds: 30);
  @visibleForTesting
  Duration transcodeStartLimit = const Duration(seconds: 60);

  /// Points the next load at the item's selected subtitle (called by the
  /// wrapper before loadVideo when the played item changes — the connect-time
  /// selection belongs to whatever was playing then, or to nothing at all
  /// when the cast started idle).
  @override
  void updateTrackSelection({int? audioStreamIndex, int? subtitleStreamIndex, int? maxBitrate}) {
    _audioStreamIndex = audioStreamIndex;
    _maxBitrate = maxBitrate;
    _subtitleStreamIndex = subtitleStreamIndex;
    _subtitlePicked = false;
    _gotStuck = false;
    _ladder.newItem();
    _retries.newItem();
  }

  /// Resolves a text subtitle stream to an SRT URL on the Jellyfin server, or
  /// null when the selected track can't be served as a sidecar (image subs).
  /// With a sidecar the video direct-plays and the TV renders the subs itself
  /// (CaptionInfoEx) — instead of a burned-in live transcode webOS often
  /// refuses to start.
  RemoteSubtitleBuilder? _subtitleSidecarBuilder;

  /// Set in [dispose]. `loadVideo` awaits seconds of SOAP calls/retries, so the
  /// player can be torn down while a load is in flight; without this guard the
  /// trailing `_startStatusPoll()` spins a timer on a closed HTTP client and
  /// spams "Client is closed" forever.
  bool _disposed = false;

  /// It was seen to have nothing of ours on any more.
  bool _endedOnDevice = false;

  /// Whether the newest load has yet to hand its stream over. What is asked for
  /// meanwhile is only noted ([_wantsPlay]): the load carries it out.
  bool _handingOver = false;

  /// This item was handed over again already because the renderer hung on it,
  /// and it has not played since.
  bool _gotStuck = false;
  bool _wantsPlay = false;

  /// The last of the commands that change what the renderer does; see
  /// [_command].
  Future<void> _lastCommand = Future.value();

  /// Bumped on every [loadVideo]: an older load stops at its next step. A poll started for an earlier stream can still
  /// be awaiting its SOAP response when a reload swaps the stream out; comparing
  /// the generation lets that stale poll bail instead of, say, reading the old
  /// stream's STOPPED state and tearing the whole session down.
  int _loadGeneration = 0;

  @override
  Stream<PlayerState> get stateStream => _stateController.stream;

  /// Connects by issuing a no-op transport query so failures surface immediately.
  static Future<DlnaPlayer> connect(
    DlnaRenderer renderer, {
    required RemoteStreamBuilder streamBuilder,
    ImageProvider? image,
    String? castServerBase,
    VoidCallback? onSessionEnded,
    RemoteStreamLadder? ladder,
    int? initialAudioStreamIndex,
    int? initialSubtitleStreamIndex,
    int? initialMaxBitrate,
    Duration? Function()? knownDuration,
    RemoteMedia? Function()? media,
    RemoteSubtitleBuilder? subtitleSidecarBuilder,
  }) async {
    _log.info('Connecting to DLNA renderer "${renderer.name}" @ ${renderer.avTransportControlUrl}');
    final player = DlnaPlayer(renderer, streamBuilder,
        image: image, castServerBase: castServerBase, onSessionEnded: onSessionEnded, ladder: ladder)
      .._knownDuration = knownDuration
      .._media = media
      .._subtitleSidecarBuilder = subtitleSidecarBuilder
      // Start with the client's current track/quality selection so the first
      // stream matches what was playing locally.
      .._audioStreamIndex = initialAudioStreamIndex
      .._subtitleStreamIndex = initialSubtitleStreamIndex
      .._maxBitrate = initialMaxBitrate;
    final ok = await player._soap(renderer.avTransportControlUrl, _avTransport, 'GetTransportInfo',
        '<InstanceID>0</InstanceID>');
    if (ok == null) {
      await player.dispose();
      throw StateError('Could not reach ${renderer.name}');
    }
    _log.info('Connected to "${renderer.name}"');
    player._volumeMaxKnown = player._readVolumeRange();
    return player;
  }

  /// Resolves the URL the renderer should fetch: the configured LAN base if set,
  /// otherwise a local proxy URL on the phone so the renderer never has to deal
  /// with the app's HTTPS Jellyfin endpoint.
  Future<String> _resolveMediaUrl(String url) async {
    final base = castServerBase;
    if (base != null && base.isNotEmpty) {
      final original = Uri.tryParse(url);
      final baseUri = Uri.tryParse(base);
      if (original != null && baseUri != null && baseUri.host.isNotEmpty) {
        final rewritten = original.replace(scheme: baseUri.scheme, host: baseUri.host, port: baseUri.port).toString();
        _log.info('Using configured cast server base ${baseUri.scheme}://${baseUri.host}:${baseUri.port}');
        return rewritten;
      }
    }
    final proxied = await _proxy.start(
      url,
      rendererHost: renderer.avTransportControlUrl.host,
      rendererPort: renderer.avTransportControlUrl.port,
    );
    if (proxied != null) return proxied;
    _log.warning('Proxy unavailable — falling back to original URL (renderer may not fetch it)');
    return url;
  }

  @override
  Future<void> init(VideoPlayerSettingsModel settings) async {}

  @override
  Future<void> open(BuildContext context) async {}

  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async {
    // This player is reused for the next episode and for track/quality
    // reloads, so clear the one-shot end-of-stream guards and the previous
    // item's completed/error flags up front — before the slow stream
    // resolution below, whose awaits would otherwise let a stale `completed`
    // re-trigger the auto-advance for an item that is already gone.
    _endedSignaled = false;
    _endedOnDevice = false;
    _completedSignaled = false;
    final load = ++_loadGeneration;
    bool overtaken() => load != _loadGeneration || _disposed;
    _handingOver = true;
    _breakDelay?.cancel();
    _stalledSince = null;
    _standstill.reset();
    _playedFrom = null;
    _askedPlace = null;
    _pauseOwed = false;
    // Seeks from before are in [startPosition]; what is asked for from here on
    // comes after this load.
    _restartTimer?.cancel();
    _restartTarget = null;
    _pendingSeek = null;
    _soughtOnStart = false;
    _seeks++;
    _wantsPlay = play;
    _startPosition = startPosition;
    lastState = lastState.update(completed: false, error: false);

    // Ignore the app's local URL; resolve the renderer's URL lazily for the
    // current item with the active track/quality overrides applied.
    final found = await _ladder.open((step) => _streamBuilder(
          audioStreamIndex: _audioStreamIndex,
          subtitleStreamIndex: _subtitleStreamIndex,
          maxBitrate: _maxBitrate,
          startPosition: startPosition,
          step: step,
          subtitlePicked: _subtitlePicked,
        ));
    if (overtaken()) return;
    if (found == null) {
      final away = _retries.anyBegan && !_ladder.exhausted;
      if (away && _tryAgain(startPosition, 'the server gave no stream', away: true)) return;
      _handingOver = false;
      _loading = false;
      _hasMedia = false;
      _statusPoll?.cancel();
      _log.warning('No DLNA stream available for the current item; nothing to load.');
      lastState = lastState.update(buffering: false, playing: false, error: true);
      _stateController.add(lastState);
      return;
    }
    final resolved = await found.ready();
    if (overtaken()) return;
    _subtitleStreamIndex = resolved.subtitleStreamIndex ?? _subtitleStreamIndex;
    _log.info('loadVideo on "${renderer.name}" (start ${startPosition.inSeconds}s, play=$_wantsPlay, '
        '${resolved.transcoding ? 'transcode from ${resolved.startOffset.inSeconds}s' : 'original file'})');
    // Suspend polling and clear the "was playing" flag for the duration of the
    // (re)load: the Stop we send below makes the renderer report STOPPED, which
    // the poll would otherwise mistake for an external stop and tear down the
    // whole cast (dropping playback back to the phone).
    // An older load may have handed its stream over just now.
    // Or said yes to it, and is still getting it going.
    final overtakes = _loading || _startAskedAt != null;
    final wasActive = _wasActive || overtakes;
    _loading = true;
    _statusPoll?.cancel();
    _wasActive = false;
    _startAskedAt = null;
    _resumeCheck = null;
    _isTranscoding = resolved.transcoding;
    lastState = lastState.update(buffering: true, playing: _wantsPlay, position: _restartTarget ?? startPosition);
    _stateController.add(lastState);

    // The proxy serves one stream: changed under a television that is still
    // opening the last one, webOS never got out of its transition again and
    // refused everything after it. So first its answer, then its start, then
    // its stop.
    //
    // The stop also because it takes a new address only when STOPPED, and
    // answers 701 to one while playing. On an idle one it does nothing.
    await _lastCommand;
    if (overtakes) await _waitWhileStarting();
    if (overtaken()) return;
    await _command('Stop', '<InstanceID>0</InstanceID>');
    if (overtaken()) return;
    if (wasActive) await _waitUntilStopped();
    if (overtaken()) return;
    final mediaUrl = await _resolveMediaUrl(resolved.url);
    if (overtaken()) return;
    final mime = _proxy.isRunning ? _proxy.contentType : _mimeFor(mediaUrl);
    _log.fine('Renderer URL: $mediaUrl (mime $mime)');

    // Text subtitle selected: hand the TV an SRT sidecar next to the stream
    // (CaptionInfoEx) so the video can direct-play instead of burning subs
    // into a live transcode.
    String? subtitleUrl;
    _proxy.subtitleUpstreamUrl = null; // never carry the previous item's subs
    _proxy.subtitleText = null;
    final subIndex = _subtitleStreamIndex;
    if (!resolved.drawsSubtitle && subIndex != null && subIndex >= 0 && _subtitleSidecarBuilder != null) {
      final sidecar = await _subtitleSidecarBuilder!(subIndex);
      if (overtaken()) return;
      if (sidecar != null) {
        // A transcode begun at the resume point has its clock start there, so
        // its subtitles have to be shifted by the same amount or they run late.
        _proxy.subtitleStart = resolved.startOffset;
        subtitleUrl = _resolveSubtitleUrl(sidecar, mediaUrl);
        if (subtitleUrl != null) _log.info('Subtitle sidecar for renderer: $subtitleUrl');
      }
    }
    // How long the stream runs. A live transcode carries no length of its
    // own, and a television that isn't told one makes one up: webOS showed
    // "3 seconds", froze its clock there and refused Pause and Seek. A
    // transcode begun at the resume point only has the rest of the item left.
    final runtime = _knownDuration?.call();
    Duration? streamLength;
    if (runtime != null && runtime > Duration.zero) {
      streamLength = resolved.transcoding ? runtime - resolved.startOffset : runtime;
      if (streamLength <= Duration.zero) streamLength = null;
    }
    final media = _media?.call();
    String? artUrl;
    _proxy.artUpstreamUrl = null;
    if (media?.artUrl case final art?) {
      artUrl = _besideMedia(art, mediaUrl, viaProxy: (url) {
        _proxy.artUpstreamUrl = art;
        return _proxy.artUrlFor(url);
      });
    }
    final metadata = didlMetadata(
      mediaUrl,
      mime,
      subtitleUrl: subtitleUrl,
      title: media?.title ?? 'Chudder',
      artist: media?.artist,
      album: media?.album,
      artUrl: artUrl,
      audio: media?.audio ?? false,
      duration: streamLength,
    );

    _lastSoapErrors.remove('SetAVTransportURI');
    Future<String?> handOver() => _command(
          'SetAVTransportURI',
          '<InstanceID>0</InstanceID>'
              '<CurrentURI>${_escape(mediaUrl)}</CurrentURI>'
              '<CurrentURIMetaData>${_escape(metadata)}</CurrentURIMetaData>',
          timeout: _slowActionTimeout,
        );
    var accepted = await handOver();
    // A television still letting go of the stream before this one refuses the
    // next (701), for a quarter of a minute after it got stuck; a transcode the
    // server has only just started can be too slow for its first look at the
    // address (716). Asking again changes nothing for a file it does not play.
    bool busy() => _lastSoapErrors['SetAVTransportURI'] == '701';
    for (var retry = 1;
        accepted == null && !overtaken() && (busy() ? retry <= 9 : retry == 1);
        retry++) {
      if (!_isTranscoding && _refusedFormat('SetAVTransportURI')) break;
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      if (overtaken()) return;
      // The Stop from before got lost on a television that hung on the last
      // stream: it refuses every address until it has had one.
      if (busy() && await _transportState() == 'TRANSITIONING') {
        if (overtaken()) return;
        _log.warning('"${renderer.name}" still hangs on the last stream; stopping it again');
        await _command('Stop', '<InstanceID>0</InstanceID>');
        if (overtaken()) return;
        await _waitUntilStopped();
        if (overtaken()) return;
      }
      accepted = await handOver();
    }
    if (overtaken()) return;
    // Busy says nothing about the file: converting it would not help, and
    // would be remembered against it.
    if (accepted == null && !busy() && _lastSoapErrors['SetAVTransportURI'] != null) {
      final why = _turnedDown('SetAVTransportURI');
      if (why == StreamFailure.feed && _tryAgain(startPosition, 'it did not take it')) return;
      if (_convertAfterFailure(why)) {
        await loadVideo('', _wantsPlay, startPosition: _restartTarget ?? startPosition);
        return;
      }
    }
    _handingOver = false;
    if (accepted == null) {
      // Nothing to play: a Play now would only be refused, four times over,
      // and leaves webOS not answering anything for the next half minute.
      _log.warning('"${renderer.name}" would not take the stream; giving up on this load');
      _loading = false;
      _hasMedia = false;
      lastState = lastState.update(buffering: false, playing: false, error: true);
      _stateController.add(lastState);
      return;
    }
    _hasMedia = true;
    _handedOver = Uri.tryParse(mediaUrl);

    if (_wantsPlay) {
      await this.play();
    } else {
      // Handed over and waiting for play: nothing loads any more.
      lastState = lastState.update(buffering: false);
      _stateController.add(lastState);
    }
    // Overtaken; or refused at Play, and loaded again as a conversion from
    // there; or torn down, and there is nothing left to poll.
    if (overtaken()) return;

    _loading = false;

    if (_isTranscoding) {
      // The transcode is generated starting at this position, so the renderer
      // plays from its start — no UPnP seek (those fail on a non-seekable live
      // transcode: 710/711). RelTime is relative to here; the poll adds it back.
      _streamStartOffset = resolved.startOffset;
      _pendingSeek = null;
    } else {
      // Direct stream is the whole file: seek to the resume point once the
      // renderer reports PLAYING (seeking before it's prepared is rejected).
      _streamStartOffset = Duration.zero;
      // Nor for the first few seconds of it: a seek makes some televisions
      // load all over again, for less than anyone would miss.
      if (!_soughtOnStart) _pendingSeek ??= _restartTarget ?? (startPosition >= worthSeeking ? startPosition : null);
      _restartTarget = null;
    }

    _startStatusPoll();
  }

  @override
  Future<void> play() async {
    _wantsPlay = true;
    _commandedAt = time.clock.now();
    // From before a pause it says nothing of how far the film got since.
    if (!lastState.playing) _lastPlayingPollAt = null;
    _pauseOwed = false;
    if (_handingOver) {
      lastState = lastState.update(playing: true);
      _stateController.add(lastState);
      return;
    }
    // Nothing was ever loaded (stream resolution failed) — a Play would only
    // draw UPnP 701s from the renderer, and the retry loop would hammer it.
    if (!_hasMedia && lastState.error) {
      _retries.tryAfresh();
      return loadVideo('', true, startPosition: lastState.position);
    }
    if (!_hasMedia) {
      _log.warning('play() with no media loaded on "${renderer.name}" — ignoring');
      return;
    }
    // Reflect the action immediately so the UI is responsive, then guard against
    // the poll snapping it back before the renderer reports the transition.
    lastState = lastState.update(playing: true);
    _stateController.add(lastState);
    _commandGuardUntil = time.clock.now().add(const Duration(milliseconds: 2500));

    // A seek made while a transcode sat paused: resuming is restarting it there.
    if (_isTranscoding && _restartTarget != null && !_restartInFlight && !_resumeRebuildInProgress) {
      _restartTimer?.cancel();
      await _restartAtTarget();
      return;
    }

    // A freshly-set live transcode needs a moment to start producing bytes
    // before the renderer will leave the transitioning state, so retry Play a
    // few times. A complete file accepts the first attempt instantly.
    var resumed = false;
    const innerXml = '<InstanceID>0</InstanceID><Speed>1</Speed>';
    _lastSoapErrors.remove('Play');
    final load = _loadGeneration;
    // Or paused again while a television that refuses is asked once more.
    bool overtaken() => load != _loadGeneration || _disposed || !_wantsPlay;
    for (var attempt = 1; attempt <= 4 && !_disposed; attempt++) {
      final result =
          await _command(
            'Play',
            innerXml,
            // The server has nothing to start for the file itself.
            timeout: _isTranscoding ? _slowActionTimeout : fileActionTimeout,
            unless: overtaken,
          );
      // Another stream is on its way: what this one did no longer counts.
      if (overtaken()) return;
      // webOS now and then gets stuck on a stream it plays the next time: no
      // answer, and no way out of its transition. That says nothing about the
      // file, so the same goes out once more.
      if (result == null && _lastSoapErrors['Play'] == null && !_wasActive && !_gotStuck) {
        final state = await _transportState();
        if (overtaken()) return;
        if (state == 'TRANSITIONING') {
          _gotStuck = true;
          _log.warning('"${renderer.name}" is stuck on the stream; handing it over again');
          await loadVideo('', true, startPosition: _startPosition);
          return;
        }
      }
      if (result != null) {
        resumed = true;
        break;
      }
      // Some take any address and only look at the file when told to play it.
      if (!_wasActive && _refusedFormat('Play')) {
        if (_convertAfterFailure(_turnedDown('Play'))) {
          await loadVideo('', true, startPosition: _startPosition);
          return;
        }
        break;
      }
      if (attempt < 4) await Future<void>.delayed(Duration(milliseconds: 500 * attempt));
      if (overtaken()) return;
      // It can begin without having answered; asking again would restart it.
      if (const {'PLAYING', 'TRANSITIONING'}.contains(await _transportState())) {
        resumed = true;
        break;
      }
    }
    if (overtaken()) return;
    if (!_wasActive) {
      _startAskedAt = time.clock.now();
      _startTransitioned = false;
      _startStoppedSince = null;
    }

    // A live transcode that sat paused often can't restart at all — webOS
    // answers 501/701 forever because the stream it half-buffered is gone.
    // Rebuild the stream at the paused position instead (a pending paused-seek
    // wins as the resume point).
    if (!resumed && _isTranscoding && !_disposed && !_resumeRebuildInProgress) {
      final resumeAt = _restartTarget ?? _pendingSeek ?? lastState.position;
      _restartTarget = null;
      _pendingSeek = null;
      _log.info('Resume refused on live transcode — rebuilding stream at ${resumeAt.inSeconds}s');
      _resumeRebuildInProgress = true;
      try {
        await loadVideo('', true, startPosition: resumeAt);
      } finally {
        _resumeRebuildInProgress = false;
      }
      return;
    }

    // A seek parked while paused lands as soon as playback resumes; if the
    // renderer still refuses (not fully in PLAYING yet), the status poll
    // retries it on the next PLAYING report.
    final pending = _pendingSeek;
    if (pending != null && !_disposed) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      // The poll may have sent it meanwhile: a second one is refused.
      if (overtaken() || _pendingSeek != pending) return;
      _pendingSeek = null;
      if (!await _trySeek(pending)) {
        if (!overtaken()) _pendingSeek ??= pending;
      } else {
        lastState = lastState.update(position: pending);
        _commandGuardUntil = time.clock.now().add(const Duration(seconds: 3));
      }
    }
  }

  @override
  Future<void> pause() {
    _pausesRefused = 0;
    return _pause();
  }

  Future<void> _pause() async {
    _wantsPlay = false;
    _commandedAt = time.clock.now();
    lastState = lastState.update(playing: false);
    _stateController.add(lastState);
    _commandGuardUntil = time.clock.now().add(const Duration(milliseconds: 2500));
    if (_handingOver) return;
    final load = _loadGeneration;
    final paused = await _soap(renderer.avTransportControlUrl, _avTransport, 'Pause', '<InstanceID>0</InstanceID>');
    if (paused == null && load == _loadGeneration && !_wantsPlay) {
      _pausesRefused++;
      _pauseOwed = true;
    }
  }

  @override
  Future<void> playOrPause() async => lastState.playing ? pause() : play();

  @override
  Future<void> stop() async {
    _statusPoll?.cancel();
    _breakDelay?.cancel();
    // A renderer we left playing is not ours to stop any more.
    if (_disposed) return;
    final stopped = await _soap(renderer.avTransportControlUrl, _avTransport, 'Stop', '<InstanceID>0</InstanceID>');
    if (stopped != null && !_handingOver) unawaited(_ladder.conversions?.over());
  }

  @override
  Future<void> seek(Duration position) async {
    _resumeCheck = null;
    if (_isTranscoding || _handingOver) {
      // Show the target at once; the restart follows when the skipping stops,
      // or on resume when paused.
      _restartTarget = position;
      lastState = lastState.update(position: position);
      _stateController.add(lastState);
      _restartTimer?.cancel();
      if (lastState.playing) _restartTimer = Timer(_restartSettle, _restartAtTarget);
      return;
    }
    // Told to play, but not playing yet: the place it was to start at gives
    // way to this one.
    if (_loading) {
      _pendingSeek = position;
      _soughtOnStart = true;
      lastState = lastState.update(position: position);
      _stateController.add(lastState);
      return;
    }
    // Renderers refuse Seek while paused (LG answers 501): park it as the
    // pending seek — the status poll fires it the moment the renderer reports
    // PLAYING again — and show the target position optimistically meanwhile.
    if (!lastState.playing) {
      _log.info('Seek to ${position.inSeconds}s while paused — deferring until resume');
      _pendingSeek = position;
      lastState = lastState.update(position: position);
      _stateController.add(lastState);
      return;
    }
    // In a run of skips the last one counts: the second try of one before it
    // took the television back.
    final seek = ++_seeks;
    _pendingSeek = null;
    _askedPlace = position;
    _seenSinceAsked = null;
    var seeked = await _trySeek(position);
    if (seek != _seeks) return;
    // Renderers also reject seeks while still transitioning from a previous
    // seek/load (LG answers 501) — one settle-and-retry makes back-to-back
    // scrubs land instead of silently dropping.
    if (!seeked && !_disposed) {
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      if (seek != _seeks) return;
      seeked = await _trySeek(position);
      if (seek != _seeks) return;
      // It has yet to begin: the poll sends it once it plays.
      if (!seeked && !_wasActive) _pendingSeek = position;
    }
    if (seeked) {
      lastState = lastState.update(position: position);
      _stateController.add(lastState);
      // Trust the seeked position briefly so polling doesn't snap the UI back
      // while the renderer catches up.
      _commandGuardUntil = time.clock.now().add(const Duration(seconds: 3));
    }
  }

  /// How long a run of skips may go quiet before the transcode is restarted.
  static const _restartSettle = Duration(milliseconds: 700);

  /// Rebuilds the live transcode from [_restartTarget].
  Future<void> _restartAtTarget() async {
    if (_disposed || _restartTarget == null) return;
    // The previous restart is still loading; this one goes after it, with
    // whatever the target is by then.
    if (_restartInFlight || _loading) {
      _restartTimer?.cancel();
      _restartTimer = Timer(_restartSettle, _restartAtTarget);
      return;
    }
    // Paused since the seek: it lands on resume instead (see [play]).
    if (!lastState.playing) return;
    final target = _restartTarget!;
    _restartTarget = null;
    _restartInFlight = true;
    _log.info('Seek on a live transcode — rebuilding the stream at ${target.inSeconds}s');
    try {
      await loadVideo('', true, startPosition: target);
    } finally {
      _restartInFlight = false;
    }
  }

  /// Renderers disagree on seek units — try REL_TIME (absolute position from the
  /// track start) first, then ABS_TIME as a fallback.
  Future<bool> _trySeek(Duration position) async {
    final target = _formatTime(position);
    for (final unit in const ['REL_TIME', 'ABS_TIME']) {
      final result = await _soap(
        renderer.avTransportControlUrl,
        _avTransport,
        'Seek',
        '<InstanceID>0</InstanceID><Unit>$unit</Unit><Target>$target</Target>',
      );
      if (result != null) {
        _log.info('Seeked to $target via $unit on "${renderer.name}"');
        return true;
      }
    }
    _log.warning('Seek to $target rejected by "${renderer.name}"');
    return false;
  }

  /// The renderer's volume scale; most go to 100, others to 40, 50 or 255.
  int _volumeMax = 100;
  Future<void> _volumeMaxKnown = Future.value();

  Future<void> _readVolumeRange() async {
    final url = renderer.renderingControlDescriptionUrl;
    if (url == null) return;
    try {
      final request = await _http.getUrl(url)
        ..persistentConnection = false;
      final response = await request.close().timeout(_pollTimeout);
      final body = await response.transform(const Utf8Decoder(allowMalformed: true)).join().timeout(_pollTimeout);
      for (final variable in upnpBlocks(body, 'stateVariable')) {
        if (upnpTag(variable, 'name') != 'Volume') continue;
        final max = int.tryParse(upnpTag(variable, 'maximum') ?? '');
        if (max != null && max > 0) _volumeMax = max;
      }
      if (_volumeMax != 100) _log.info('"${renderer.name}" has a volume of 0 to $_volumeMax');
    } catch (error) {
      _log.fine('No volume range from "${renderer.name}": $error');
    }
  }

  /// One volume on its way at a time, then the latest: each command goes over
  /// a connection of its own, and those of a drag could land in any order.
  int? _volumeToSend;
  bool _sendingVolume = false;

  @override
  Future<void> setVolume(double volume) async {
    final control = renderer.renderingControlUrl;
    if (control == null) return;
    _volumeToSend = volume.clamp(0, 100).round();
    if (_sendingVolume) return;
    _sendingVolume = true;
    try {
      await _volumeMaxKnown;
      while (!_disposed) {
        final next = _volumeToSend;
        if (next == null) break;
        _volumeToSend = null;
        await _sendVolume(control, next);
      }
    } finally {
      _sendingVolume = false;
    }
  }

  Future<void> _sendVolume(Uri control, int clamped) async {
    var own = (clamped * _volumeMax / 100).round();
    // On a coarse scale a small step can round back to where it was.
    final before = _volumeLevel;
    if (before != null && clamped != before && own == (before * _volumeMax / 100).round()) {
      own = (own + (clamped > before ? 1 : -1)).clamp(0, _volumeMax);
    }
    _lastSoapErrors.remove('SetVolume');
    final set = await _soap(
      control,
      _renderingControl,
      'SetVolume',
      '<InstanceID>0</InstanceID><Channel>Master</Channel><DesiredVolume>$own</DesiredVolume>',
    );
    if (set != null) {
      _volumeLevel = clamped;
      _volumeControl.value = RemoteVolumeControl.adjustable;
    } else if (_volumeUnsupportedErrors.contains(_lastSoapErrors['SetVolume'])) {
      _log.info('"${renderer.name}" has no SetVolume (UPnP error ${_lastSoapErrors['SetVolume']}) - its volume is fixed');
      _volumeControl.value = RemoteVolumeControl.fixed;
    }
  }

  /// UPnP errors meaning the renderer has no such action at all: 401 Invalid
  /// Action, 602 Optional Action Not Implemented. Not 606 and the like: an LG
  /// refuses volume with 606 while nothing plays and takes it once it does.
  static const _volumeUnsupportedErrors = {'401', '602'};

  /// The UPnP error code each action was last refused with, if it gave one -
  /// per action, so a position poll failing meanwhile is not read as the
  /// volume's answer.
  final _lastSoapErrors = <String, String?>{};

  /// Fixed from the start for a renderer without RenderingControl; one that
  /// has it is taken as adjustable once a volume call goes through.
  late final ValueNotifier<RemoteVolumeControl> _volumeControl = ValueNotifier(
    renderer.renderingControlUrl == null ? RemoteVolumeControl.fixed : RemoteVolumeControl.unknown,
  );

  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => _volumeControl;

  /// The renderer's own volume, as last read or set. Without it the first
  /// press of a volume key stepped from a guessed 50, which on a television
  /// at 100 halved it.
  int? _volumeLevel;

  @override
  int? get remoteVolumeLevel => _volumeLevel;

  /// Status polls since the volume was last read; it is asked for every few.
  int _pollsSinceVolume = 0;

  /// Reads the renderer's volume, where it has one and will say (webOS only
  /// answers while something is on).
  Future<void> _readVolume() async {
    final control = renderer.renderingControlUrl;
    if (control == null || _disposed) return;
    final reply = await _soap(
      control,
      _renderingControl,
      'GetVolume',
      '<InstanceID>0</InstanceID><Channel>Master</Channel>',
      timeout: _pollTimeout,
      quiet: true,
    );
    final level = reply == null ? null : int.tryParse(_tag(reply, 'CurrentVolume') ?? '');
    if (level != null && !_disposed) _volumeLevel = (level * 100 / _volumeMax).round().clamp(0, 100);
    if (level != null && !_disposed && _volumeControl.value == RemoteVolumeControl.unknown) {
      _volumeControl.value = RemoteVolumeControl.adjustable;
    }
  }

  @override
  bool? get transcoding => _hasMedia ? _isTranscoding : null;

  // The renderer owns playback rate; leave as a no-op for v1.
  @override
  bool get supportsPlaybackRate => false;

  @override
  bool get canTurnAudioOff => false;

  @override
  void subtitlesRelisted({int? from, int? to}) {
    if (from != null && to != null && _subtitleStreamIndex == from) _subtitleStreamIndex = to;
  }

  @override
  Future<void> setSpeed(double speed) async {}

  @override
  Future<void> loop(bool loop) async {}

  // Switching a track rebuilds the stream with the new track baked in (the
  // renderer can't switch embedded tracks over UPnP) and reloads at the current
  // position — same model as the AirPlay player.
  @override
  Future<int> setAudioTrack(AudioStreamModel? model, PlaybackModel playbackModel) async {
    if (model == null) return _audioStreamIndex ?? -1;
    if (model.index == _audioStreamIndex) return model.index;
    _audioStreamIndex = model.index;
    await _reload();
    return model.index;
  }

  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async {
    if (model == null) return _subtitleStreamIndex ?? -1;
    final before = _subtitleStreamIndex ?? -1;
    if (model.index == before) return model.index;
    _subtitleStreamIndex = model.index;
    _subtitlePicked = true;
    if (model.index >= 0 || before >= 0) await _reload();
    return model.index;
  }

  /// Applies a quality cap from the in-player quality control. A null/very-high
  /// cap keeps the original file direct-playing; a real cap forces a transcode
  /// at that bitrate (see [_streamBuilder]).
  Future<void> setMaxBitrate(int? maxBitrate) async {
    if (_maxBitrate == maxBitrate) return;
    _maxBitrate = maxBitrate;
    await _reload();
  }

  /// Rebuilds the stream (current track/quality selection) and resumes at the
  /// current position.
  Future<void> _reload() async => loadVideo(
        '',
        _wantsPlay,
        startPosition: _restartTarget ?? (_handingOver ? _startPosition : lastState.position),
      );

  @override
  Future<Uint8List?> takeScreenshot() async => null;

  @override
  Widget? subtitles(bool showOverlay, {GlobalKey? controlsKey}) => null;

  @override
  Widget? videoWidget(Key key, BoxFit fit, {FilterQuality filterQuality = FilterQuality.low}) => CastingPlaceholder(key: key, deviceName: deviceName, image: image);

  /// A renderer fetching straight from the server plays on without us; one fed
  /// through this device's proxy loses its stream the moment we go.
  @override
  bool get canLeavePlaying => !_proxy.isRunning;

  @override
  Future<void> leave() => _end(stopRenderer: !canLeavePlaying);

  @override
  Future<void> dispose() => _end(stopRenderer: true);

  Future<void> _end({required bool stopRenderer}) async {
    if (_disposed) return;
    _disposed = true;
    _statusPoll?.cancel();
    _restartTimer?.cancel();
    _breakDelay?.cancel();
    // What it fetches from the server itself it may play on.
    var stopped = _proxy.isRunning || _endedOnDevice;
    // Close the renderer's session so the TV stops and returns to its home
    // screen instead of holding the (now orphaned) stream.
    if (stopRenderer) {
      try {
        final reply = await _soap(renderer.avTransportControlUrl, _avTransport, 'Stop', '<InstanceID>0</InstanceID>');
        stopped |= reply != null;
      } catch (_) {}
    }
    await _proxy.stop();
    try {
      _http.close(force: true);
    } catch (_) {}
    if (!_stateController.isClosed) await _stateController.close();
    await _ladder.conversions?.over(mayPlayOn: !stopped, close: true);
  }

  /// True when the renderer stopped at (or very near) the end of the item — a
  /// natural finish rather than an external stop. [lastState.duration] is the
  /// renderer's own figure for a direct stream and the item's known runtime for
  /// a transcode (whose reported TrackDuration is bogus), so it is right in
  /// both cases.
  ///
  /// Deliberately a tight absolute window (matching the local player's ~30s
  /// next-up window) with no percentage branch: someone stopping the TV at,
  /// say, 91% must get local playback back, not the next episode pushed onto
  /// the TV they just stopped. Watched-state does not depend on this either
  /// way — the server judges the reported stop position against its own resume
  /// threshold.
  bool _reachedEnd({Duration? reported}) {
    // A direct stream's renderer may not report a duration at all (NOT_IMPLEMENTED),
    // and then the item's own runtime is the only measure there is.
    var total = lastState.duration;
    if (total <= Duration.zero) total = _knownDuration?.call() ?? Duration.zero;
    if (total <= Duration.zero) return false;

    var position = lastState.position;
    // What the renderer says as it stops is the freshest figure; failing that,
    // carry the last one forward by the time since it was taken. A phone that
    // was locked while the TV finished the episode wakes up to a poll that is
    // minutes old, and judging the stop by that put the episode back on the
    // phone mid-way, unwatched.
    if (reported != null && reported > Duration.zero) {
      position = reported;
    } else if (lastState.playing && _lastPlayingPollAt != null) {
      // No further than that: this app feeds it, and asleep for long it fed
      // nothing.
      final since = _clock().difference(_lastPlayingPollAt!);
      if (since < LongStill.tooLong) position += since;
    }
    if (position <= Duration.zero) return false;
    return (total - position) <= const Duration(seconds: 30);
  }

  /// Signals a natural end of the item once, so the wrapper reports the stop at
  /// the end position (the server marks it watched from that) and rolls on to
  /// the next episode. Mutually exclusive with [_signalEnded].
  void _signalCompleted() {
    if (_completedSignaled || _endedSignaled) return;
    _completedSignaled = true;
    _log.info('DLNA reached the end of the item — signaling completion');
    _statusPoll?.cancel();
    // Snap to the real end: the poll samples once a second, and this position
    // is what the server judges against its watched threshold.
    final total = lastState.duration;
    lastState = lastState.update(
      playing: false,
      buffering: false,
      completed: true,
      position: total > Duration.zero ? total : null,
    );
    _stateController.add(lastState);
  }

  /// Fires [onSessionEnded] once when the renderer's session ends outside the
  /// app (external stop/takeover, or the device going unreachable).
  void _signalEnded(String why) {
    if (_completedSignaled) return;
    if (_endedSignaled) return;
    _endedSignaled = true;
    _log.info('DLNA session ended externally ($why)');
    _statusPoll?.cancel();
    onSessionEnded?.call();
  }

  /// The stream broke off under the renderer: the same again from [from],
  /// sooner or later. False when that was done often enough.
  bool _tryAgain(Duration from, String why, {bool away = false}) {
    final whole = _knownDuration?.call();
    // From the very end there is nothing to hand over: it is over.
    if (whole != null && whole - from < const Duration(seconds: 5)) {
      _loadGeneration++;
      _signalCompleted();
      return true;
    }
    final delay = _retries.next(from, began: _playedFrom != null, away: away);
    if (delay == null) return false;
    _log.info('$why - again from ${from.inSeconds}s in ${delay.inSeconds}s');
    _statusPoll?.cancel();
    _breakDelay?.cancel();
    // Nothing but the next load speaks for the renderer now, and what is asked
    // for meanwhile is noted for it.
    _loadGeneration++;
    _loading = true;
    _handingOver = true;
    _startPosition = _restartTarget ?? from;
    lastState = lastState.update(buffering: true, playing: _wantsPlay, position: _startPosition);
    _stateController.add(lastState);
    _breakDelay = Timer(delay, () => loadVideo('', _wantsPlay, startPosition: _restartTarget ?? _startPosition));
    return true;
  }

  /// Whether a renderer that stopped at [at] did so because the stream ended
  /// under it, and not because someone stopped it.
  bool _streamGaveOut(Duration at) {
    if (!_proxy.isRunning) return false;
    if (_proxy.upstreamBroke) return true;
    // The connection between the two went, as when the wifi drops: it plays
    // what it has and stops. Someone who stops it has it hang up only then.
    // Out of reach for a while says the same, where nobody hung up.
    final back = _backInReachAt;
    if (_isTranscoding && back != null && time.clock.now().difference(back) < const Duration(minutes: 2)) {
      _backInReachAt = null;
      return true;
    }
    final hungUp = _proxy.rendererHungUpAt;
    final played = _lastPlayingPollAt;
    if (_isTranscoding && hungUp != null && played != null && played.difference(hungUp) > const Duration(seconds: 10)) {
      return true;
    }
    // All there was has gone out: well before the end of the film the server
    // broke its conversion off. Later it can be the rest of the film, already
    // on the renderer when someone stopped it.
    final total = _knownDuration?.call();
    return _proxy.upstreamRanOut && _isTranscoding && total != null && total - at > const Duration(minutes: 5);
  }

  /// The stream handed over was refused or dropped: from here on the item
  /// goes out at the next step. False when nothing is left to try.
  bool _convertAfterFailure(StreamFailure why) {
    final tried = _ladder.current;
    if (!_ladder.failed(why)) return false;
    _log.info('"${renderer.name}" cannot play this (${tried?.format ?? 'unknown format'}, ${tried?.step.name}) - '
        'having the server change more of it');
    return true;
  }

  /// Whether [action] was last answered with 704 or 714: not a kind of file
  /// the renderer plays.
  bool _refusedFormat(String action) => const {'704', '714'}.contains(_lastSoapErrors[action]);

  /// Why it does not play, when the renderer does not say. Only what went
  /// through this app was seen to arrive.
  StreamFailure get _unexplained =>
      _proxy.isRunning && _proxy.delivered && !_proxy.upstreamBroke ? StreamFailure.refused : StreamFailure.feed;

  /// The same for an [action] it turned down. A server that gives an error page
  /// is not a kind of file it plays either.
  StreamFailure _turnedDown(String action) =>
      _refusedFormat(action) && !_proxy.upstreamBroke ? StreamFailure.format : _unexplained;

  /// The renderer is not playing yet and says [state]. Decides whether it is
  /// still starting; when it has given up, the server converts the file, and
  /// a conversion that will not start either is reported as an error rather
  /// than left as an endless spinner.
  Future<void> _checkStart(String? state) async {
    final asked = _startAskedAt;
    if (asked == null) return;
    final now = time.clock.now();
    if (state == 'TRANSITIONING') _startTransitioned = true;
    final stopped = state == 'STOPPED' || state == 'NO_MEDIA_PRESENT';
    _startStoppedSince = stopped ? _startStoppedSince ?? now : null;

    final limit = _isTranscoding ? transcodeStartLimit : startLimit;
    final droppedIt = _startTransitioned &&
        _startStoppedSince != null &&
        now.difference(_startStoppedSince!) >= const Duration(seconds: 3);
    final neverBegan = !_startTransitioned && stopped && now.difference(asked) >= limit ~/ 3;
    if (!droppedIt && !neverBegan && now.difference(asked) < limit) return;

    _startAskedAt = null;
    _log.warning('"${renderer.name}" did not start the ${_isTranscoding ? 'transcode' : 'file'} (last said $state)');
    // Not the file: the server was not there to give it, or this renderer has
    // played its like before.
    final slow = !droppedIt && !neverBegan;
    final why = switch (_unexplained) {
      StreamFailure.refused when slow => StreamFailure.slow,
      final other => other,
    };
    if ((_proxy.upstreamBroke || (_ladder.hasPlayed && (!slow || _retries.slowStart())) || _ladder.onceMore(why)) &&
        _tryAgain(_startPosition, 'it did not start')) {
      return;
    }
    if (_convertAfterFailure(why)) {
      await loadVideo('', true, startPosition: _startPosition);
      return;
    }
    _statusPoll?.cancel();
    _hasMedia = false;
    await _soap(renderer.avTransportControlUrl, _avTransport, 'Stop', '<InstanceID>0</InstanceID>');
    if (_disposed) return;
    lastState = lastState.update(buffering: false, playing: false, error: true);
    _stateController.add(lastState);
  }

  Future<String?> _transportState() async {
    final reply = await _soap(renderer.avTransportControlUrl, _avTransport, 'GetTransportInfo',
        '<InstanceID>0</InstanceID>', timeout: _pollTimeout, quiet: true);
    return _stateIn(reply);
  }

  /// The transport state in [reply]. webOS says LG_TRANSITIONING: not taken
  /// for a television that is starting, it was given the next stream in the
  /// middle of it, and got stuck.
  static String? _stateIn(String? reply) {
    final state = reply == null ? null : _tag(reply, 'CurrentTransportState');
    return state != null && state.endsWith('_TRANSITIONING') ? 'TRANSITIONING' : state;
  }

  /// Renderers answer Stop before they have stopped, and refuse the next
  /// address until they have.
  Future<void> _waitUntilStopped() async {
    final waited = time.clock.stopwatch()..start();
    while (!_disposed && waited.elapsed < const Duration(seconds: 2)) {
      final state = await _transportState();
      if (state == null || state == 'STOPPED' || state == 'NO_MEDIA_PRESENT') return;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  /// Gives the renderer time to finish starting what it was told to play. No
  /// longer than it should need: it may be hanging on it.
  Future<void> _waitWhileStarting() async {
    final waited = time.clock.stopwatch()..start();
    while (!_disposed && waited.elapsed < const Duration(seconds: 8)) {
      if (await _transportState() != 'TRANSITIONING') return;
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }

  void _startStatusPoll() {
    _statusPoll?.cancel();
    _statusPoll = Timer.periodic(const Duration(seconds: 1), (_) => _pollStatus());
  }

  Future<void> _pollStatus() async {
    // A reload is in flight (it sends its own Stop) or the player is gone —
    // either way the renderer's reported state isn't meaningful right now.
    if (_loading || _handingOver || _disposed || _polling) return;
    _polling = true;
    try {
      await _readStatus();
    } finally {
      _polling = false;
    }
  }

  Future<void> _readStatus() async {
    final generation = _loadGeneration;

    // Both reads at once. Asked in turn, a slow television's two replies
    // took longer than the second between polls.
    // Not the position in the last seconds of the file: Samsung sets stop
    // answering anything for ten seconds when asked it there, which read as
    // the television being gone just as the next episode was due.
    final left = lastState.duration - lastState.position;
    final ending = _wasActive &&
        lastState.playing &&
        !_isTranscoding &&
        lastState.duration > Duration.zero &&
        left <= const Duration(seconds: 3);
    final replies = await Future.wait([
      _soap(renderer.avTransportControlUrl, _avTransport, 'GetTransportInfo', '<InstanceID>0</InstanceID>',
          timeout: _pollTimeout, quiet: true),
      if (ending)
        Future<String?>.value()
      else
        _soap(renderer.avTransportControlUrl, _avTransport, 'GetPositionInfo', '<InstanceID>0</InstanceID>',
            timeout: _pollTimeout, quiet: true),
    ]);
    final transport = replies[0];

    // A reload started (and possibly finished) while we awaited the response —
    // this status belongs to a stream that's no longer current; discard it.
    if (_loading || _handingOver || _disposed || generation != _loadGeneration) return;

    // The renderer went unreachable (e.g. turned off): a few failures in a row
    // while a stream was active means the session is gone.
    if (transport == null) {
      _consecutivePollFailures++;
      final since = _unansweredSince ??= time.clock.now();
      if ((_wasActive || _startAskedAt != null) &&
          _consecutivePollFailures >= 3 &&
          time.clock.now().difference(since) >= unreachableLimit) {
        _signalEnded('renderer unreachable');
      }
      return;
    }
    if (_consecutivePollFailures >= 3) _backInReachAt = time.clock.now();
    _consecutivePollFailures = 0;
    _unansweredSince = null;

    final positionInfo = replies[1];

    // Someone else's stream is on the television now - another phone, the
    // TV's own media player. Its clock is not this item's: followed, it was
    // shown as the position here and saved as how far the film had been
    // watched. The cast is over; the position stays where this stream was.
    if ((_wasActive || !_wantsPlay) && _playingSomethingElse(positionInfo)) {
      _endedOnDevice = true;
      _signalEnded('the renderer is playing something else');
      return;
    }

    bool? playing;
    bool? buffering;
    final transportState = _stateIn(transport);
    if (transportState == 'PLAYING' || transportState == 'PAUSED_PLAYBACK') _startAskedAt = null;
    switch (transportState) {
      case 'PLAYING':
        playing = true;
        buffering = false;
        _wasActive = true;
        _lastPlayingPollAt = _clock();
        break;
      case 'PAUSED_PLAYBACK':
        playing = false;
        buffering = false;
        _wasActive = true;
        break;
      case 'TRANSITIONING':
        buffering = true;
        break;
      case 'STOPPED':
      case 'NO_MEDIA_PRESENT':
        playing = false;
        // The film ran out just as somebody went back in it: that brings it on
        // again in a moment.
        if (_restartTimer?.isActive ?? false) return;
        // The renderer stopped on its own. Near the end that is a natural
        // finish (mark watched + advance); anywhere else the user stopped it
        // from the TV or another source took over, so hand playback back to
        // the phone.
        if (_wasActive) {
          final stoppedAt = positionInfo == null ? null : _parseTime(_tag(positionInfo, 'RelTime'));
          // Back at 0:00 once stopped, which says nothing: added to where a
          // conversion began it put the end of a film a minute short, and the
          // cast was over instead of on to the next episode.
          final reported = stoppedAt == null || stoppedAt == Duration.zero ? null : _streamStartOffset + stoppedAt;
          final played = _lastPlayingPollAt;
          if (_reachedEnd(reported: reported) &&
              lastState.playing &&
              played != null &&
              LongStill.endedLongAgo(lastState.position, lastState.duration, _clock().difference(played))) {
            // Over long before this phone woke: nobody is there for the next.
            _endedOnDevice = true;
            _signalEnded('it was over long ago');
          } else if (_reachedEnd(reported: reported)) {
            _signalCompleted();
            unawaited(_ladder.conversions?.over());
          } else if ((played == null || _clock().difference(played) < LongStill.tooLong || !lastState.playing) &&
              _streamGaveOut(reported ?? lastState.position) &&
              _tryAgain(lastState.position, 'the stream broke off')) {
            return;
          } else {
            _endedOnDevice = true;
            _signalEnded('renderer reported $transportState');
          }
          return;
        }
        // Paused before it began, and it gave up on the stream since: nothing
        // loads until play.
        if (!_wantsPlay) buffering = false;
        break;
    }

    if (_startAskedAt != null) {
      await _checkStart(transportState);
      return;
    }

    // Refused because it stood still already.
    if (transportState == 'PAUSED_PLAYBACK') _pauseOwed = false;
    if (transportState == 'PLAYING' && _pauseOwed) {
      _pauseOwed = false;
      if (_pausesRefused < 3) {
        _log.info('"${renderer.name}" would not pause before - now');
        unawaited(_pause());
      } else {
        // It plays on, and the app has to say so and see the end of it.
        _log.info('"${renderer.name}" does not pause this');
        _wantsPlay = true;
        _commandGuardUntil = null;
      }
    }
    if (transportState != 'TRANSITIONING' || !_wasActive) {
      _stalledSince = null;
    } else if (time.clock.now().difference(_stalledSince ??= time.clock.now()) > _stallLimit &&
        _tryAgain(lastState.position, 'it waits for more of the stream')) {
      return;
    }

    // The volume, now and then: the TV's own remote moves it too.
    if ((transportState == 'PLAYING' || transportState == 'PAUSED_PLAYBACK') && _pollsSinceVolume++ % 5 == 0) {
      unawaited(_readVolume());
    }

    // Apply a pending resume seek as soon as the renderer is playing.
    if (transportState == 'PLAYING' && _pendingSeek != null) {
      final pending = _pendingSeek!;
      _pendingSeek = null;
      // The renderer is playing again — mark it so before seeking, else the
      // paused-seek deferral in seek() would just re-park the position.
      lastState = lastState.update(playing: true);
      final sent = _seeks + 1;
      await seek(pending);
      // Unless another place was picked while that one was on its way.
      if (sent == _seeks) _resumeCheck = pending;
      return;
    }

    Duration? position;
    Duration? duration;
    if (positionInfo != null) {
      final relTime = _parseTime(_tag(positionInfo, 'RelTime'));
      // For a transcode the renderer's RelTime is relative to the stream's
      // start position; add it back so the timeline shows the true position.
      position = relTime == null ? null : _streamStartOffset + relTime;
      if (transportState == 'PLAYING' && relTime != null && relTime > const Duration(seconds: 1)) {
        _ladder.played();
        _gotStuck = false;
      }
      // A transcode reports a bogus (tiny, growing) TrackDuration — use the
      // real duration we know from the item instead of collapsing the
      // timeline. A direct stream's duration is the real file length.
      duration = _isTranscoding ? _knownDuration?.call() : _parseTime(_tag(positionInfo, 'TrackDuration'));
      // A renderer with no TrackDuration (NOT_IMPLEMENTED) leaves a direct
      // stream's length to the item itself.
      // And one that has yet to read the file can say it is seconds long, which
      // read as the end being near, where the position is not asked for: the
      // place then counted on from 0:03 for the rest of the film.
      final known = _knownDuration?.call();
      if (duration == null || duration <= Duration.zero || (known != null && duration < known ~/ 2)) {
        duration = known ?? duration;
      }
    } else if (ending && playing == true) {
      final next = lastState.position + const Duration(seconds: 1);
      position = next < lastState.duration ? next : lastState.duration;
    }

    // While a just-issued local command settles, trust the optimistic state;
    // once it expires the renderer is authoritative again, so play/seek done on
    // the TV itself is reflected back here.
    final guard = _commandGuardUntil;
    if (guard != null && time.clock.now().isBefore(guard)) {
      position = null;
      playing = null;
    }
    // Paused or resumed with the television's own remote: that is what counts
    // from then on, or the next load undid it.
    final sent = _commandedAt;
    if (playing != null && _wasActive && (sent == null || time.clock.now().difference(sent) > const Duration(seconds: 8))) {
      _wantsPlay = playing;
    }
    // Some answer a resume with OK and play on from the start: once more.
    final resumed = _resumeCheck;
    if (resumed != null && position != null && playing == true) {
      _resumeCheck = null;
      if (resumed - position > const Duration(seconds: 10)) {
        _log.info('"${renderer.name}" is at ${position.inSeconds}s after a seek to ${resumed.inSeconds}s - again');
        await seek(resumed);
        return;
      }
    }
    // A parked paused-seek owns the shown position until it's applied on
    // resume — the renderer still reports the pre-seek position while paused
    // and would snap the scrubber back.
    // One that has not begun says 0:00, or the keyframe before the place: a
    // film changed while paused went back some seconds each time.
    if (_pendingSeek != null || _restartTarget != null || !_wasActive) {
      position = null;
    }

    if (transportState == 'PLAYING' && position != null) {
      final from = _playedFrom ??= position;
      _retries.played(_ladder.current?.step, position - from);
      final asked = _askedPlace;
      if (asked != null) {
        final seen = _seenSinceAsked ??= position;
        final there = (position - asked).abs() < const Duration(seconds: 10);
        if (there || position - seen >= const Duration(seconds: 3)) _askedPlace = null;
      }
      // One whose clock has never left the start, whatever played, may simply
      // have none.
      _hasClock |= position != from || position > _streamStartOffset;
      if (_wantsPlay && _hasClock && _standstill.stands(position)) {
        _standstill.reset();
        if (_tryAgain(_askedPlace ?? position, 'it stands still while it says it plays')) return;
      }
    } else if (transportState != 'PLAYING') {
      _standstill.reset();
    }

    lastState = lastState.update(
      playing: playing,
      buffering: buffering,
      position: position,
      duration: duration,
    );
    _stateController.add(lastState);

    // A place chosen while a conversion stood still, and then resumed with the
    // television's own remote.
    if (transportState == 'PLAYING' && lastState.playing && _restartTarget != null && !_restartInFlight) {
      if (!(_restartTimer?.isActive ?? false)) _restartTimer = Timer(_restartSettle, _restartAtTarget);
    }
  }

  /// A command the television answers at once, or not at all.
  static const _actionTimeout = Duration(seconds: 8);

  /// SetAVTransportURI and Play: the television fetches and probes the stream
  /// before it answers, which for a transcode that is just starting takes
  /// several seconds.
  static const _slowActionTimeout = Duration(seconds: 20);

  /// The same for playing a file as it is.
  @visibleForTesting
  Duration fileActionTimeout = const Duration(seconds: 12);

  /// A status read. Three in a row unanswered is a television that is gone.
  static const _pollTimeout = Duration(seconds: 5);

  /// One AVTransport/RenderingControl call; null when the renderer refused it,
  /// could not be reached, or did not answer within [timeout]. A television
  /// that has hung (webOS does, after commands it could not carry out) would
  /// otherwise hold the caller, and the player's spinner, for good.
  /// Sends an AVTransport command that changes what the renderer does, after the
  /// one before it was answered: a television given the next stream while it is
  /// still taking the last answers nothing for seconds and then refuses both.
  /// Not sent when [unless] says so once it is its turn.
  Future<String?> _command(
    String action,
    String innerXml, {
    Duration timeout = _actionTimeout,
    bool Function()? unless,
  }) {
    final reply = _lastCommand.then(
      (_) async => (unless?.call() ?? false)
          ? null
          : await _soap(renderer.avTransportControlUrl, _avTransport, action, innerXml, timeout: timeout),
    );
    _lastCommand = reply;
    return reply;
  }

  Future<String?> _soap(
    Uri controlUrl,
    String serviceType,
    String action,
    String innerXml, {
    Duration timeout = _actionTimeout,
    bool quiet = false,
  }) async {
    try {
      final reply = await _soapCall(controlUrl, serviceType, action, innerXml, quiet: quiet).timeout(timeout);
      if (reply != null) return reply;
      final moved = await _movedTo(controlUrl);
      if (moved == null) return null;
      return await _soapCall(moved, serviceType, action, innerXml, quiet: quiet).timeout(timeout);
    } on TimeoutException {
      if (!_disposed) {
        final message = '$action on "${renderer.name}" went unanswered for ${timeout.inSeconds}s';
        quiet ? _log.fine(message) : _log.warning(message);
      }
      return null;
    }
  }

  Future<String?> _soapCall(
    Uri controlUrl,
    String serviceType,
    String action,
    String innerXml, {
    bool quiet = false,
  }) async {
    try {
      final envelope = '<?xml version="1.0" encoding="utf-8"?>'
          '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
          's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
          '<s:Body><u:$action xmlns:u="$serviceType">$innerXml</u:$action></s:Body></s:Envelope>';

      final request = await _http.postUrl(controlUrl);
      request.headers.set(HttpHeaders.contentTypeHeader, 'text/xml; charset="utf-8"');
      request.headers.set('SOAPACTION', '"$serviceType#$action"');
      // A connection per command. Many renderers (libupnp) close theirs after
      // each answer without saying so, and a command sent into one kept for
      // reuse was lost: a pause or a resume that never arrived.
      request.persistentConnection = false;
      final bytes = utf8.encode(envelope);
      request.contentLength = bytes.length;
      request.add(bytes);
      final response = await request.close();
      final text = await response.transform(const Utf8Decoder(allowMalformed: true)).join();
      // Some renderers send their refusals with a 200.
      if (response.statusCode >= 400 || _tag(text, 'errorCode') != null) {
        final errorCode = _tag(text, 'errorCode');
        _lastSoapErrors[action] = errorCode;
        final errorDescription = _tag(text, 'errorDescription');
        final message = '$action failed (${response.statusCode}) on "${renderer.name}": '
                'UPnP error ${errorCode ?? '?'} ${errorDescription ?? ''}'
            .trim();
        quiet ? _log.fine(message) : _log.warning(message);
        return null;
      }
      return text;
    } catch (error) {
      // Linux, Apple and Windows each have their own number for it.
      if (error is SocketException && const {111, 61, 10061, 1225}.contains(error.osError?.errorCode)) {
        _refusedAt.add(controlUrl);
      }
      _log.warning('$action request to "${renderer.name}" threw: $error');
      return null;
    }
  }

  /// Rewrites the Jellyfin subtitle URL the same way the media URL went out:
  /// via the configured cast server base, else through the local proxy's
  /// `/sub.srt` route on the same host:port the renderer is already fetching
  /// the media from. Falls back to the raw URL (may be HTTPS — some TVs cope).
  ///
  /// A corrected subtitle only goes through the proxy - the server has only
  /// the file as it is; without the proxy the renderer gets that.
  String? _resolveSubtitleUrl(RemoteSubtitle sidecar, String resolvedMediaUrl) {
    final upstream = sidecar.url;
    if (sidecar.text != null && _proxy.isRunning) {
      _proxy.subtitleText = sidecar.text;
      final media = Uri.tryParse(resolvedMediaUrl);
      if (media != null) return _proxy.subtitleUrlFor(media);
    }
    return _besideMedia(upstream, resolvedMediaUrl, viaProxy: (media) {
      _proxy.subtitleUpstreamUrl = upstream;
      return _proxy.subtitleUrlFor(media);
    });
  }

  /// [upstream], a file that goes with the stream, by the way the stream
  /// itself went out: the configured cast server base, else the proxy.
  String _besideMedia(String upstream, String resolvedMediaUrl, {required String Function(Uri media) viaProxy}) {
    final base = castServerBase;
    if (base != null && base.isNotEmpty) {
      final original = Uri.tryParse(upstream);
      final baseUri = Uri.tryParse(base);
      if (original != null && baseUri != null && baseUri.host.isNotEmpty) {
        return original.replace(scheme: baseUri.scheme, host: baseUri.host, port: baseUri.port).toString();
      }
    }
    if (_proxy.isRunning) {
      final media = Uri.tryParse(resolvedMediaUrl);
      if (media != null) return viaProxy(media);
    }
    return upstream;
  }

  /// The DIDL-Lite item handed over with the stream. A subtitle sidecar is
  /// offered every way renderers look for one, as Kodi does — each takes the
  /// form it understands and skips the rest:
  /// - `sec:CaptionInfoEx` / `sec:CaptionInfo`: Samsung (and some LG);
  /// - `pv:subtitleFileUri` on the video resource: Panasonic, and others that
  ///   copied it;
  /// - a `text/srt` resource: the standard form, and the one Kodi, VLC and
  ///   webOS read;
  /// - a `smi/caption` resource: older Samsung and LG sets.
  @visibleForTesting
  static String didlMetadata(
    String url,
    String mime, {
    String? subtitleUrl,
    String title = 'Chudder',
    String? artist,
    String? album,
    String? artUrl,
    bool audio = false,
    Duration? duration,
  }) {
    final length = duration == null ? '' : ' duration="${_didlDuration(duration)}"';
    final sub = subtitleUrl == null ? null : _escape(subtitleUrl);
    final subtitleAttributes = sub == null ? '' : ' pv:subtitleFileUri="$sub" pv:subtitleFileType="srt"';
    final caption = sub == null
        ? ''
        : '<sec:CaptionInfoEx sec:type="srt">$sub</sec:CaptionInfoEx>'
            '<sec:CaptionInfo sec:type="srt">$sub</sec:CaptionInfo>'
            '<res protocolInfo="http-get:*:text/srt:*">$sub</res>'
            '<res protocolInfo="http-get:*:smi/caption:*">$sub</res>';
    return '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
        'xmlns:dc="http://purl.org/dc/elements/1.1/" '
        'xmlns:sec="http://www.sec.co.kr/" '
        'xmlns:pv="http://www.pv.com/pvns/" '
        'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
        '<item id="0" parentID="-1" restricted="1">'
        '<dc:title>${_escape(title)}</dc:title>'
        '${artist == null || artist.isEmpty ? '' : '<dc:creator>${_escape(artist)}</dc:creator><upnp:artist>${_escape(artist)}</upnp:artist>'}'
        '${album == null || album.isEmpty ? '' : '<upnp:album>${_escape(album)}</upnp:album>'}'
        '${artUrl == null ? '' : '<upnp:albumArtURI>${_escape(artUrl)}</upnp:albumArtURI>'}'
        '<upnp:class>${audio ? 'object.item.audioItem.musicTrack' : 'object.item.videoItem'}</upnp:class>'
        '<res protocolInfo="http-get:*:$mime:$dlnaOrgContentFeatures"$length$subtitleAttributes>${_escape(url)}</res>'
        '$caption'
        '</item></DIDL-Lite>';
  }

  /// A DIDL-Lite `res@duration`: `H:MM:SS.mmm`.
  static String _didlDuration(Duration d) {
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    final ms = (d.inMilliseconds % 1000).toString().padLeft(3, '0');
    return '${d.inHours}:$m:$s.$ms';
  }

  /// Best-effort MIME from the Jellyfin stream URL's `container=` param (or HLS).
  static String _mimeFor(String url) {
    final lower = url.toLowerCase();
    if (lower.contains('.m3u8')) return 'application/vnd.apple.mpegurl';
    final container = Uri.tryParse(url)?.queryParameters['container']?.toLowerCase();
    return switch (container) {
      'mp4' || 'm4v' => 'video/mp4',
      'mkv' => 'video/x-matroska',
      'webm' => 'video/webm',
      'ts' => 'video/mp2t',
      'avi' => 'video/x-msvideo',
      _ => 'video/mp4',
    };
  }

  static String _escape(String input) => escapeXml(input);

  static String? _tag(String xml, String tag) => upnpTag(xml, tag);

  static String _formatTime(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final s = d.inSeconds % 60;
    return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  static Duration? _parseTime(String? value) {
    if (value == null || value.isEmpty || value == 'NOT_IMPLEMENTED') return null;
    final parts = value.split(':');
    if (parts.length != 3) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final s = int.tryParse(parts[2].split('.').first);
    if (h == null || m == null || s == null) return null;
    return Duration(hours: h, minutes: m, seconds: s);
  }
}
