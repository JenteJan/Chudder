import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:logging/logging.dart';

import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/profiles/format_choices.dart';
import 'package:chudder/wrappers/players/base_player.dart';
import 'package:chudder/wrappers/players/cast/remote_stream.dart';

final _log = Logger('FormatTest');

enum FormatTestPhase { idle, running, done, nothingPlayed, noSound }

/// What the viewer says about a clip's sound, which no device reports.
enum HeardAnswer { yes, no, again }

/// Finds out what a device plays by playing it: a few seconds of every
/// format through the very player that casts films to it. What a device
/// says of itself is a list somebody typed in; this is not.
///
/// A plain H.264 clip goes first. A television that does not even play that
/// is off or out of reach, and says nothing about the rest; and when its
/// tone is not heard the volume is down, so the sounds are left untested.
class FormatTester extends ChangeNotifier {
  FormatTester({
    required this.open,
    this.settings,
    this.check,
    this.asksSound = true,
    Duration? limit,
    AssetBundle? assets,
  }) : _assets = assets ?? rootBundle,
       limit = limit ?? const Duration(seconds: 35);

  /// What the player is set up with; its defaults for a cast device.
  final VideoPlayerSettingsModel? settings;

  /// A look at a clip that plays: whether its picture is there and keeps up,
  /// for a player that can say.
  final Future<bool> Function(BasePlayer player)? check;

  /// Whether the tone has to be asked about: not where the app decodes every
  /// sound itself.
  final bool asksSound;

  /// The player the clips play on, for one whose picture is shown here.
  BasePlayer? player;

  /// Opens the device to play the streams it is given.
  final Future<BasePlayer> Function(RemoteStreamBuilder streams, VoidCallback onEnded) open;
  final AssetBundle _assets;

  FormatTestPhase phase = FormatTestPhase.idle;

  /// The clip that plays; null for the plain one.
  PlaybackFormat? current;

  /// Whether the viewer is asked about the tone that plays now.
  bool asking = false;

  /// What came of it, the formats tested so far.
  final Map<PlaybackFormat, bool> results = {};

  /// Clips played of all there are.
  int done = 0;
  int get total => PlaybackFormat.values.length + 1;

  bool get running => phase == FormatTestPhase.running;

  /// Playing on this far shows that a clip plays: past the moment a device
  /// that has no picture for it is found out, and before the clip ends.
  @visibleForTesting
  Duration enough = const Duration(milliseconds: 3500);

  /// How long a clip may take to get there; televisions take ten seconds to
  /// begin.
  @visibleForTesting
  Duration limit;

  _ClipServer? _server;
  Completer<HeardAnswer>? _answer;
  bool _cancelled = false;
  bool _disposed = false;
  String _clip = _plainClip;

  static const _plainClip = 'h264';

  void answer(HeardAnswer heard) {
    final waiting = _answer;
    _answer = null;
    if (waiting != null && !waiting.isCompleted) waiting.complete(heard);
  }

  void cancel() {
    _cancelled = true;
    answer(HeardAnswer.no);
  }

  @override
  void dispose() {
    _disposed = true;
    cancel();
    super.dispose();
  }

  void _tell() {
    if (!_disposed) notifyListeners();
  }

  /// Runs through every format. True when [results] can be kept.
  Future<bool> run() async {
    if (running) return false;
    results.clear();
    done = 0;
    current = null;
    _cancelled = false;
    phase = FormatTestPhase.running;
    _tell();
    BasePlayer? opened;
    try {
      final clips = _server = await _ClipServer.start(_assets);
      final player = opened = await open(
        ({audioStreamIndex, subtitleStreamIndex, maxBitrate, startPosition, step = CastStreamStep.original, subtitlePicked = false}) async =>
            // There is no conversion to fall back on: refused is refused.
            step == CastStreamStep.original
                ? RemoteStream(clips.urlOf(_clip), transcoding: false)
                : throw const NoSuchStream(),
        cancel,
      );
      await player.init(settings ?? VideoPlayerSettingsModel());
      // Nobody is asked about the tone, so nobody has to hear it.
      if (!asksSound) await player.setVolume(0);
      this.player = player;
      _tell();

      // A hitch of the network is not the format's, nor is a device that was
      // still waking up: twice is.
      Future<bool> plays(String clip) async =>
          await _plays(player, clip) || (!_cancelled && await _plays(player, clip));

      if (!await plays(_plainClip)) return _finish(FormatTestPhase.nothingPlayed);
      done++;
      // The pictures first: they ask nothing, and are there also for a screen
      // that has no sound.
      var audible = !asksSound;
      for (final format in [
        ...PlaybackFormat.values.where((format) => !format.isSound),
        ...PlaybackFormat.values.where((format) => format.isSound),
      ]) {
        if (_cancelled) break;
        if (format.isSound && !audible) {
          current = null;
          _tell();
          audible = await plays(_plainClip) && await _heard(player);
          if (!audible) break;
        }
        current = format;
        _tell();
        var good = await plays(format.name);
        if (good && format.isSound && asksSound) good = await _heard(player);
        if (_cancelled) break;
        _log.info('${format.name}: ${good ? 'plays' : 'does not play'}');
        results[format] = good;
        done++;
        _tell();
      }
      return _finish(audible ? FormatTestPhase.done : FormatTestPhase.noSound);
    } catch (error, stack) {
      _log.warning('The test broke off', error, stack);
      return _finish(FormatTestPhase.nothingPlayed);
    } finally {
      player = null;
      _tell();
      await opened?.dispose();
      await _server?.stop();
      _server = null;
    }
  }

  bool _finish(FormatTestPhase end) {
    current = null;
    asking = false;
    phase = _cancelled ? FormatTestPhase.idle : end;
    _tell();
    return !_cancelled && results.isNotEmpty;
  }

  Future<bool> _plays(BasePlayer player, String clip) async {
    if (_cancelled) return false;
    _clip = clip;
    final verdict = Completer<bool>();
    void settle(bool plays) {
      if (!verdict.isCompleted) verdict.complete(plays);
    }

    // Not what is left of the clip before this one.
    var fresh = false;
    final states = player.stateStream.listen((state) {
      if (state.error) return settle(false);
      if (state.position < enough) fresh = true;
      if (fresh && !state.buffering && (state.position >= enough || state.completed)) settle(true);
    });
    final watch = Timer(limit, () => settle(false));
    final giveUp = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (_cancelled) settle(false);
    });
    if (player case final RemoteStreamPlayer fed) fed.updateTrackSelection();
    try {
      // A cast device gets its stream from [open]'s; the app's own player goes
      // by the address.
      unawaited(player.loadVideo(_server!.urlOf(clip), true).catchError((Object _) => settle(false)));
      return await verdict.future && (await check?.call(player) ?? true);
    } finally {
      watch.cancel();
      giveUp.cancel();
      await states.cancel();
    }
  }

  Future<bool> _heard(BasePlayer player) async {
    while (!_cancelled) {
      final waiting = _answer = Completer<HeardAnswer>();
      asking = true;
      _tell();
      final heard = await waiting.future;
      asking = false;
      _tell();
      if (heard != HeardAnswer.again) return heard == HeardAnswer.yes;
      await _plays(player, _clip);
    }
    return false;
  }
}

/// The clips over HTTP on this device itself, for the proxy that hands
/// streams to a cast device to fetch them from.
class _ClipServer {
  _ClipServer(this._server, this._assets);

  final HttpServer _server;
  final AssetBundle _assets;

  static Future<_ClipServer> start(AssetBundle assets) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final clips = _ClipServer(server, assets);
    server.listen(clips._serve);
    return clips;
  }

  String urlOf(String clip) => 'http://127.0.0.1:${_server.port}/$clip.mkv';

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    try {
      final name = request.uri.pathSegments.last;
      final data = await _assets.load('assets/format_test/$name');
      final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      response.headers
        ..contentType = ContentType('video', 'x-matroska')
        ..set(HttpHeaders.acceptRangesHeader, 'bytes');
      var from = 0;
      var to = bytes.length - 1;
      final range = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
      if (range != null) {
        from = int.parse(range[1]!);
        if (range[2]!.isNotEmpty) to = int.parse(range[2]!).clamp(0, to);
        if (from > to) {
          response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          return;
        }
        response
          ..statusCode = HttpStatus.partialContent
          ..headers.set(HttpHeaders.contentRangeHeader, 'bytes $from-$to/${bytes.length}');
      }
      response.contentLength = to - from + 1;
      if (request.method != 'HEAD') response.add(Uint8List.sublistView(bytes, from, to + 1));
    } catch (error) {
      _log.fine('A clip was not served: $error');
      response.statusCode = HttpStatus.notFound;
    } finally {
      await response.close().catchError((Object _) {});
    }
  }

  Future<void> stop() => _server.close(force: true);
}
