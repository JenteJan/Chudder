// The media server and the part of a television that plays what it fetches.
// A second of film is one byte: every stream opens with a line that says what
// it carries, so the television knows where in the film it really is.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:clock/clock.dart' as time;

import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/wrappers/players/cast/remote_stream.dart';

import 'sim_net.dart';

class SimFilm {
  SimFilm(this.id, this.length);
  final int id;

  /// In seconds.
  final int length;

  /// The keyframe a copied picture asked for at [at] begins with: at most ten
  /// seconds early, as measured.
  double keyframeBefore(double at) => at <= 0 ? 0 : max(0, at - ((at * 7.3 + id) % 10));

  /// A line every twenty seconds that says when it belongs.
  String subtitle(int index) {
    String time(int s) =>
        '${'${s ~/ 3600}'.padLeft(2, '0')}:${'${s ~/ 60 % 60}'.padLeft(2, '0')}:${'${s % 60}'.padLeft(2, '0')},000';
    return [
      for (var s = 5; s < length; s += 20) '${s ~/ 20 + 1}\n${time(s)} --> ${time(s + 4)}\n$index@$s\n',
    ].join('\n');
  }
}

const textSubtitles = [3, 4];
const imageSubtitle = 5;
const defaultAudio = 1;
const otherAudio = 2;

/// How a television gets on with the server's own address.
enum TvWay {
  /// It gets the film there.
  open,

  /// Turned away at once: another network, or a certificate it does not know.
  refused,

  /// No answer at all.
  silent,
}

/// A television's request to the server itself: nothing of it goes through
/// the phone.
class _Direct implements TvFetch {
  StreamSubscription<List<int>>? pipe;
  bool over = false;

  @override
  void hold(bool held) {
    // ignore: cancel_subscriptions
    final pipe = this.pipe;
    if (pipe == null || over || pipe.isPaused == held) return;
    held ? pipe.pause() : pipe.resume();
  }

  @override
  void cancel() {
    over = true;
    unawaited(pipe?.cancel());
  }
}

class _Live {
  _Live(this.conversion, this.body, {required this.direct, required this.pieces});
  final bool direct;
  final int? conversion;
  final StreamController<List<int>> body;
  bool stalled = false;

  /// The pieces of a playlist, which is not over before its last one.
  final bool pieces;
}

/// The file a conversion is written to. As measured on Jellyfin 12.4: with
/// nobody reading it any more it goes when it was still being made, and stays
/// when it was done, until someone asks for it to be thrown away.
class _File {
  _File(this.done);
  final DateTime done;
  int readers = 0;

  /// Begun after it was asked to throw it away: nobody ends it then, reader or
  /// not.
  bool forgotten = false;
}

class SimServer {
  SimServer(this.net, this.random, {required this.playsOriginals, this.kind = 'mkv/hevc'}) {
    net.hosts['server'] = _answer;
  }

  final SimNet net;
  final Random random;

  final bool playsOriginals;
  final String kind;
  late List<SimFilm> films;
  bool down = false;
  TvWay tvWay = TvWay.open;

  /// How many streams the television asked the server itself for.
  int directs = 0;
  int turnedAway = 0;

  /// The television loses its own way to the server, for good.
  void tvLosesWay(TvWay way) {
    tvWay = way;
    if (way == TvWay.silent) return stallStreams(onlyDirect: true);
    breakStreams(onlyDirect: true);
  }

  TvFetch fetchDirect(
    Uri uri, {
    String? range,
    required void Function(int status) onStatus,
    required void Function(List<int> data) onData,
    required void Function({required bool clean}) onEnd,
  }) {
    directs++;
    if (tvWay != TvWay.open) turnedAway++;
    final fetch = _Direct();
    Timer(net.latency, () async {
      if (fetch.over || tvWay == TvWay.silent) return;
      void end({required bool clean}) {
        if (fetch.over) return;
        fetch.over = true;
        onEnd(clean: clean);
      }

      try {
        if (tvWay == TvWay.refused) throw const SocketException('No route to host');
        final answer = await _answer('GET', uri, {'range': ?range}, '', direct: true);
        if (fetch.over) return;
        onStatus(answer.status);
        if (answer.status >= 400) return end(clean: false);
        fetch.pipe = answer.body!.listen(
          onData,
          onError: (Object _) => end(clean: false),
          onDone: () => end(clean: true),
          cancelOnError: true,
        );
      } on SocketException {
        end(clean: false);
      }
    });
    return fetch;
  }

  /// How many streams were asked for, and how many conversions begun.
  int plans = 0;
  int conversions = 0;
  final _plans = <int, Map<String, Object>>{};
  final _live = <_Live>{};
  final _files = <int, _File>{};
  final _disowned = <int>{};

  /// What went wrong with throwing conversions away.
  final misdeeds = <String>[];

  /// The conversion a television plays, unless the app is done with it.
  int? Function() playedByTv = () => null;

  /// How many were thrown away because the app asked.
  int thrownAway = 0;

  /// How often it was asked to while out of reach.
  int unheard = 0;

  /// What is on its disk that no television plays.
  List<int> get leftBehind => [
    for (final id in _files.keys)
      if (id != playedByTv()) id,
  ];

  static const deviceId = 'phone';

  /// DELETE /Videos/ActiveEncodings; false when the server is out of reach.
  Future<bool> throwAway({required String deviceId, required String session}) async {
    await Future<void>.delayed(net.latency);
    if (down || net.cut) {
      unheard++;
      return false;
    }
    if (deviceId != SimServer.deviceId || !session.startsWith('s')) misdeeds.add('asked for $deviceId $session');
    final id = int.parse(session.substring(1));
    if (playedByTv() == id) misdeeds.add('conversion $id was thrown away while it played');
    thrownAway++;
    _files.remove(id);
    _disowned.add(id);
    for (final live in _live.where((live) => live.conversion == id).toList()) {
      _live.remove(live);
      _send(live, () {
        if (!live.body.isClosed) live.body.addError(const HttpException('Connection closed while receiving data'));
      });
    }
    return true;
  }

  void _letGo(int? conversion) {
    final file = _files[conversion];
    if (file == null) return;
    file.readers--;
    if (file.readers <= 0 && !file.forgotten && time.clock.now().isBefore(file.done)) _files.remove(conversion);
  }

  void _send(_Live live, void Function() f) => live.direct ? net.phone.zone.parent!.run(f) : net.phone.deliver(f);

  /// As the cast provider answers for the current film.
  Future<RemoteStream?> plan(
    SimFilm film, {
    int? audio,
    int? subtitle,
    int? cap,
    Duration? start,
    required CastStreamStep step,
  }) async {
    await Future<void>.delayed(Duration(milliseconds: 100 + random.nextInt(900)));
    if (down || net.cut) return null;
    plans++;
    final burn = subtitle == imageSubtitle;
    final original =
        playsOriginals &&
        step == CastStreamStep.original &&
        (audio ?? defaultAudio) == defaultAudio &&
        cap == null &&
        !burn;
    if (original) {
      return RemoteStream('http://server/film/${film.id}/original.mkv', transcoding: false, format: kind);
    }
    conversions++;
    final encodes = burn || cap != null || step == CastStreamStep.safe;
    final asked = (start ?? Duration.zero).inMilliseconds / 1000;
    final begin = encodes ? asked : film.keyframeBefore(asked);
    final id = conversions;
    _plans[id] = {
      'id': id,
      'encodes': encodes,
      'film': film.id,
      'begin': begin,
      'first': 0.0,
      'audio': audio ?? defaultAudio,
      'cap': cap ?? 0,
      'burnt': burn ? subtitle! : -1,
      'step': (step == CastStreamStep.original ? CastStreamStep.keepVideo : step).name,
    };
    return RemoteStream(
      'http://server/conversion/$id.mkv?DeviceId=$deviceId&PlaySessionId=s$id',
      transcoding: true,
      startOffset: Duration(milliseconds: (begin * 1000).round()),
      step: step == CastStreamStep.original ? CastStreamStep.keepVideo : step,
      format: kind,
      drawsSubtitle: burn,
      playlist: encodes ? null : 'http://server/conversion/$id/master.m3u8?DeviceId=$deviceId&PlaySessionId=s$id',
    );
  }

  Future<SimAnswer> _answer(
    String method,
    Uri uri,
    Map<String, String> headers,
    String body, {
    bool direct = false,
  }) async {
    if (down) throw const SocketException('Connection refused');
    final path = uri.pathSegments;
    if (path.last.endsWith('.srt')) {
      return SimAnswer(200, text: films[int.parse(path[1])].subtitle(int.parse(path[3].split('.').first)));
    }
    const type = {'content-type': 'video/x-matroska'};
    if (method == 'HEAD') return SimAnswer(200, headers: type);
    if (path.first == 'conversion') {
      final id = int.parse(path[1].split('.').first);
      final plan = _plans[id];
      if (plan == null) return SimAnswer(404);
      if (path.last == 'master.m3u8') return SimAnswer(200, text: '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nmain.m3u8?id=$id\n');
      if (path.last == 'main.m3u8') {
        return SimAnswer(200, text: '#EXTM3U\n#EXT-X-MAP:URI="hls1/film.mp4?init"\n#EXTINF:6,\nhls1/film.mp4\n#EXT-X-ENDLIST\n');
      }
      if (path.last == 'film.mp4') {
        final from = double.parse(RegExp(r'bytes=(\d+)-').firstMatch(headers['range']!)![1]!);
        return SimAnswer(206, body: _stream({...plan, 'begin': from, 'first': from, 'file': true}, id, direct: direct));
      }
      return SimAnswer(
        200,
        headers: type,
        body: _stream(plan, id, direct: direct),
      );
    }
    final film = films[int.parse(path[1])];
    final range = RegExp(r'bytes=(\d+)-').firstMatch(headers['range'] ?? '');
    final from = int.parse(range?[1] ?? '0');
    return SimAnswer(
      range == null ? 200 : 206,
      headers: {...type, 'accept-ranges': 'bytes', 'content-length': '${film.length - from}'},
      body: _stream(
        {
          'film': film.id,
          'begin': from.toDouble(),
          'first': from.toDouble(),
          'audio': defaultAudio,
          'cap': 0,
          'burnt': -1,
          'file': true,
        },
        null,
        direct: direct,
      ),
    );
  }

  static const _chunk = 20;

  Stream<List<int>> _stream(Map<String, Object> plan, int? conversion, {required bool direct}) {
    final film = films[plan['film']! as int];
    var at = (plan['begin']! as double).floor();
    late final _Live live;
    Timer? timer;
    void next() {
      timer = null;
      _send(live, () {
        if (live.body.isClosed || live.stalled || live.body.isPaused || !live.body.hasListener) return;
        final n = min(_chunk, film.length - at);
        if (n <= 0) {
          _live.remove(live);
          unawaited(live.body.close());
          return;
        }
        at += n;
        live.body.add([0, n]);
        if (live.body.isPaused) return;
        net.phone.zone.parent!.run(() => timer = Timer(const Duration(milliseconds: 300), next));
      });
    }

    void go(int ms) => net.phone.zone.parent!.run(() => timer ??= Timer(Duration(milliseconds: ms), next));
    final body = StreamController<List<int>>();
    live = _Live(conversion, body, direct: direct, pieces: conversion != null && plan['file'] == true);
    body
      ..onListen = () {
        if (conversion != null) {
          // A copied picture is through a whole film in a minute or two.
          final rest = film.length - at;
          final needs = Duration(seconds: plan['encodes'] == true ? rest ~/ 3 : 40 + rest ~/ 100);
          (_files[conversion] ??= _File(
            time.clock.now().add(needs),
          )..forgotten = _disowned.contains(conversion)).readers++;
        }
        body.add(utf8.encode(jsonEncode(plan)));
        go(conversion == null ? 50 : 500 + random.nextInt(2500));
      }
      ..onResume = (() => go(20))
      ..onCancel = () {
        timer?.cancel();
        _live.remove(live);
        _letGo(conversion);
      };
    _live.add(live);
    return body.stream;
  }

  /// Every stream that runs breaks off, as when the server restarts or the
  /// network drops.
  void breakStreams({bool onlyDirect = false, bool onlyPhone = false}) {
    for (final live in _live.toList()) {
      if (onlyDirect && !live.direct || onlyPhone && live.direct) continue;
      _live.remove(live);
      _send(live, () {
        if (!live.body.isClosed) live.body.addError(const HttpException('Connection closed while receiving data'));
      });
    }
    // A conversion does not outlive the server.
    if (down) {
      _plans.clear();
      _files.clear();
    }
  }

  /// The conversions that run end as if the film were over.
  bool endConversionsEarly() {
    final running = _live.where((live) => live.conversion != null && !live.pieces).toList();
    for (final live in running) {
      _live.remove(live);
      _send(live, () => live.body.close());
    }
    return running.isNotEmpty;
  }

  /// The streams that run stay open and bring nothing more.
  void stallStreams({bool onlyDirect = false}) {
    for (final live in _live) {
      if (!onlyDirect || live.direct) live.stalled = true;
    }
  }
}

enum TvState { idle, loading, buffering, playing, paused }

/// How a stream ended on the television.
enum TvEnd { finished, broke }

/// What a television makes of a stream, whoever told it to: fetches it through
/// the app, keeps under a minute of it ahead, and runs its clock.
class TvEngine {
  TvEngine(this.server, this.proxy, this.random, {required this.onChange, required this.onEnd});

  final SimServer server;
  final SimHttpServer Function() proxy;
  final Random random;
  final void Function() onChange;
  final void Function(TvEnd end) onEnd;

  TvState state = TvState.idle;
  Uri? uri;
  bool wantsPlay = true;
  Map<String, Object?>? plan;
  double _at = 0;
  double _ahead = 0;
  double _startClock = 0;

  /// Takes every stream and begins none, until its receiver is started anew.
  bool stuck = false;

  /// Its screensaver comes on after ten minutes of standing still. Resumed
  /// there is only the sound then, and nothing new begins at all, until the
  /// receiver is started anew; as measured on a Google TV.
  bool hasScreensaver = false;
  bool covered = false;
  int _stood = 0;

  /// How many of the next streams it hangs on two seconds in, saying that it
  /// plays and refusing every seek; as an LG does now and then.
  int hangs = 0;
  bool hung = false;

  /// Runs dry without a word: it says it plays and its clock stands still.
  bool quietWhenDry = false;

  /// Asked for a place past the first picture of a conversion, it looks for it
  /// with range requests into what is still being made: for a quarter of a
  /// minute at best, and at times it never starts.
  int _searches = 0;
  int slowStarts = 0;
  bool? _clean;
  int _retries = 0;
  int _fetches = 0;
  TvFetch? _download;

  /// Whether what it plays comes from the server itself.
  bool get direct => (_pieces ?? uri)?.host == 'server';

  /// Where the pieces are that the playlist it was handed names.
  Uri? _pieces;

  /// It gives up on every playlist, as over a picture it only plays in a file.
  bool refusesPlaylists = false;

  /// How many it was handed and gave up on.
  int playlistsLeft = 0;

  void _fetchPlaylist(Uri address, double from) {
    final text = <int>[];
    final fetch = ++_fetches;
    _clean = null;
    _download = proxy().fetch(
      address,
      onStatus: (_) {},
      onData: text.addAll,
      onEnd: ({required clean}) {
        if (fetch != _fetches) return;
        final named = LineSplitter.split(utf8.decode(text)).where((line) => line.isNotEmpty && line[0] != '#').firstOrNull;
        if (refusesPlaylists && clean) playlistsLeft++;
        if (!clean || named == null || refusesPlaylists) {
          _clean = false;
          return;
        }
        final next = address.resolve(named);
        if (next.path.endsWith('.m3u8')) return _fetchPlaylist(next, from);
        _pieces = next;
        _fetch(from);
      },
    );
  }
  Timer? _tick;

  /// The subtitle beside the stream: its number, and how far its lines are
  /// from the film (0 is in step).
  int sidecar = -1;
  double sidecarOff = 0;
  bool sidecarOn = false;

  /// The stream began after the last line: there is none to tell it by.
  bool sidecarEmpty = false;

  SimFilm get film => server.films[plan!['film']! as int];
  double get _begin => (plan!['begin']! as num).toDouble();
  double get _first => (plan!['first']! as num).toDouble();

  /// Where in the film the picture is; null while there is none.
  double? get filmAt => plan == null || state == TvState.idle ? null : max(_at, _begin);

  /// What the television says the time is.
  double get clock => plan == null ? _startClock : _at - _begin + _first;

  int get subtitleShown => plan == null
      ? -1
      : (plan!['burnt']! as int) >= 0
      ? plan!['burnt']! as int
      : sidecarOn
      ? sidecar
      : -1;

  void load(Uri address, {double start = 0, bool play = true, Uri? subtitle}) {
    halt();
    quietWhenDry = false;
    hung = hangs > 0;
    if (hung) hangs--;
    uri = address;
    wantsPlay = play;
    state = TvState.loading;
    knowsPlace = play;
    _startClock = start;
    plan = null;
    _pieces = null;
    _retries = 0;
    _searches = 0;
    sidecar = -1;
    sidecarEmpty = false;
    sidecarOn = subtitle != null;
    address.path.endsWith('.m3u8') ? _fetchPlaylist(address, start) : _fetch(start);
    if (subtitle != null) _fetchSubtitle(subtitle);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _second());
  }

  void _fetchSubtitle(Uri address) {
    final text = <int>[];
    final forStream = uri;
    proxy().fetch(
      address,
      onStatus: (_) {},
      onData: text.addAll,
      onEnd: ({required clean}) {
        if (!clean || uri != forStream) return;
        final cue = RegExp(r'(\d+):(\d+):(\d+)[.,](\d+) -->.*\n(\d+)@(\d+)').allMatches(utf8.decode(text)).lastOrNull;
        if (cue == null) {
          sidecarEmpty = true;
          return;
        }
        sidecar = int.parse(cue[5]!);
        final shown =
            int.parse(cue[1]!) * 3600 + int.parse(cue[2]!) * 60 + int.parse(cue[3]!) + int.parse(cue[4]!) / 1000;
        _cue = (clock: shown, film: double.parse(cue[6]!));
        _alignSubtitle();
      },
    );
  }

  ({double clock, double film})? _cue;
  void _alignSubtitle() {
    final cue = _cue;
    if (plan == null || cue == null) return;
    // Begun after the last line there is nothing left to be out of step.
    if (cue.film < _begin) {
      sidecarOff = 0;
      return;
    }
    sidecarOff = (cue.clock - _first + _begin) - cue.film;
  }

  void _fetch(double from) {
    _clean = null;
    var first = true;
    final fetch = ++_fetches;
    final get = direct ? server.fetchDirect : proxy().fetch;
    _download = get(
      _pieces ?? uri!,
      range: 'bytes=${from.floor()}-',
      onStatus: (status) {
        if (status >= 400 && fetch == _fetches) _clean = false;
      },
      onData: (data) {
        if (fetch != _fetches || data.isEmpty) return;
        if (first) {
          first = false;
          plan = jsonDecode(utf8.decode(data)) as Map<String, Object?>;
          // Its clock starts where it was told to, but no earlier picture than
          // the stream has.
          _at = _begin + min(0, _startClock - _first);
          _ahead = _begin;
          _alignSubtitle();
          if (!_isFile && _startClock - _first > 1.5) {
            slowStarts++;
            _searches = random.nextInt(4) == 0 ? 100000 : 15 + random.nextInt(25);
          }
          return;
        }
        _ahead += data[1];
        _retries = 0;
        if (_ahead - _at > 60) _download?.hold(true);
      },
      onEnd: ({required clean}) {
        if (fetch == _fetches) _clean ??= clean;
      },
    );
  }

  /// Put on without playing, it knows a moment later at which place it is.
  bool knowsPlace = true;

  void _second() {
    if (!knowsPlace && state != TvState.loading) {
      knowsPlace = true;
      onChange();
    }
    _stood = state == TvState.paused ? _stood + 1 : 0;
    if (hasScreensaver && _stood >= 600) covered = true;
    if ((stuck || covered) && state == TvState.loading) return;
    final done = _clean != null;
    if (_searches > 0) {
      _searches--;
      return;
    }
    if (state == TvState.playing) {
      if (hung && _at >= _startClock + 2) return;
      if (_at + 1 <= _ahead) {
        _at += 1;
        if (_ahead - _at < 40) _download?.hold(false);
      } else if (quietWhenDry && _ahead < film.length - 1) {
        return;
      } else if (!done) {
        state = TvState.buffering;
        onChange();
      }
    }
    if ((state == TvState.loading || state == TvState.buffering) &&
        plan != null &&
        (_ahead - _at >= 3 || done && _ahead > _at)) {
      state = wantsPlay ? TvState.playing : TvState.paused;
      onChange();
    }
    if (!done || (plan != null && _ahead - _at > 1) || state == TvState.paused) return;
    if (plan != null && _ahead >= film.length - 1) return _over(TvEnd.finished);
    if (_clean! && plan != null) return _over(TvEnd.finished);
    // The file itself it asks for again from there, as a browser does.
    if (_isFile && _retries++ < 2) {
      _startClock = _at;
      _fetch(_at);
      return;
    }
    // A conversion cannot be; some then call it the end.
    _over(plan != null && random.nextInt(3) == 0 ? TvEnd.finished : TvEnd.broke);
  }

  bool get _isFile => plan?['file'] == true;

  void _over(TvEnd end) {
    halt();
    onEnd(end);
  }

  void play() {
    wantsPlay = true;
    if (state != TvState.paused) return;
    state = TvState.playing;
    onChange();
  }

  void pause() {
    wantsPlay = false;
    if (state != TvState.playing && state != TvState.buffering) return;
    state = TvState.paused;
    onChange();
  }

  /// In the file itself; in a conversion only what is there already.
  bool seek(double clock) {
    if (!_isFile) return false;
    _download?.cancel();
    state = TvState.buffering;
    _startClock = min(clock, film.length - 1);
    _at = _startClock;
    _ahead = _at;
    _fetch(_startClock);
    onChange();
    return true;
  }

  void halt() {
    _tick?.cancel();
    _fetches++;
    _download?.cancel();
    _download = null;
    _cue = null;
    state = TvState.idle;
  }
}
