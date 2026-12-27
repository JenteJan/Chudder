// An evening of casting on a virtual clock: the app's own cast players, whole
// films, someone who fiddles with everything, and a phone, a television and a
// network that do what real ones do. What has to hold is in [_watch] and
// [_settled]; a broken promise ends the evening.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:clock/clock.dart' as time;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/wrappers/players/base_player.dart';
import 'package:chudder/wrappers/players/cast/cast_media_link.dart';
import 'package:chudder/wrappers/players/cast/cast_media_player.dart';
import 'package:chudder/wrappers/players/cast/cast_message_transport.dart';
import 'package:chudder/wrappers/players/cast/direct_stream.dart';
import 'package:chudder/wrappers/players/cast/handed_out_conversions.dart';
import 'package:chudder/wrappers/players/cast/jellyfin_cast_protocol.dart';
import 'package:chudder/wrappers/players/cast/jellyfin_receiver_player.dart';
import 'package:chudder/wrappers/players/cast/remote_stream.dart';
import 'package:chudder/wrappers/players/dlna_discovery.dart';
import 'package:chudder/wrappers/players/dlna_player.dart';
import 'package:chudder/wrappers/players/local_media_proxy.dart';
import 'package:chudder/wrappers/players/player_states.dart';
import 'package:chudder/wrappers/players/remote_device.dart' show BringsPictureBack;

import 'sim_devices.dart';
import 'sim_net.dart';
import 'sim_receiver.dart';
import 'sim_server.dart';

class _NoModel extends Fake implements PlaybackModel {}

AudioStreamModel _audio(int index) => AudioStreamModel(
  displayTitle: 'a$index',
  name: 'a$index',
  codec: 'ac3',
  isDefault: index == defaultAudio,
  isExternal: false,
  index: index,
  language: 'eng',
  channelLayout: '5.1',
  sampleRate: 48000,
  channels: 6,
  bitRate: 640000,
  bitDepth: null,
  profile: null,
  spatialFormat: null,
);

SubStreamModel _sub(int index) => SubStreamModel(
  name: 's$index',
  id: 's$index',
  title: 's$index',
  displayTitle: 's$index',
  language: 'eng',
  codec: index == imageSubtitle ? 'pgssub' : 'srt',
  isDefault: false,
  isExternal: false,
  index: index,
);

enum EveningDevice { chromecast, dlna, receiver }

class _ReceiverPlayer extends JellyfinReceiverPlayer {
  _ReceiverPlayer(CastMessageTransport transport, JellyfinCastContext context, {required super.onSessionEnded})
    : super(transport, context, 'TV');
}

/// Runs [script] inside a fresh evening and returns what went wrong.
List<String> runEvening(
  EveningDevice kind,
  int seed,
  void Function(CastEvening evening) script, {
  bool? originals,
  List<int>? lengths,
  bool? queued,
  bool direct = false,
  TvWay way = TvWay.open,
  bool playlists = true,
  bool sharesSignIn = false,
}) {
  final problems = <String>[];
  fakeAsync((async) {
    final evening = CastEvening(async, kind, Random(seed), originals: originals, lengths: lengths, queued: queued)
      ..route = direct ? DirectRoute(resolve: (url) async => url) : null
      ..server.tvWay = way;
    try {
      evening
        ..playlists = playlists
        ..sharesSignIn = sharesSignIn
        ..start();
      script(evening);
    } on _Stop {
      // Said in the problems.
    } finally {
      evening.end();
    }
    // Every film here plays on the television.
    if (evening.learned.isNotEmpty) evening.problems.add('held against the film: ${evening.learned.join(', ')}');
    problems.addAll(evening.problems);
  }, initialTime: DateTime(2026, 12, 23, 20));
  return problems;
}

class _Stop implements Exception {}

class CastEvening {
  CastEvening(this.async, this.kind, this.random, {bool? originals, List<int>? lengths, bool? queued}) {
    this.queued = queued ?? random.nextBool();
    net = SimNet(phone);
    server = SimServer(net, random, playsOriginals: originals ?? random.nextBool())
      ..films = [
        for (final (i, s) in (lengths ?? [7200 + random.nextInt(3600), 7800]).indexed) SimFilm(i, s),
      ];
  }

  final FakeAsync async;
  final EveningDevice kind;
  final Random random;
  final phone = SimPhone();
  late final SimNet net;
  late final SimServer server;
  SimHttpServer? _http;
  late SimDevice device;
  late BasePlayer player;
  bool connected = false;
  int film = 0;
  bool allDone = false;
  static int logLines = 22;

  final problems = <String>[];
  final log = <String>[];
  StreamSubscription<LogRecord>? _logs;
  StreamSubscription<PlayerState>? _states;
  Timer? _watching;

  // What the viewer asked for.
  bool playing = true;
  int audio = defaultAudio;
  int subtitle = -1;
  int? cap;

  /// The last place gone to, and whether the television has been there since.
  double target = 0;
  double _lastTruth = 0;
  double _lastShown = 0;
  DateTime _calmSince = DateTime(2026);
  DateTime? _mayEndUntil;
  int _loadsAllowed = 0;
  int ends = 0;
  DateTime? _woke;
  DateTime? _pausedAt;
  int _slowSeen = 0;
  int _awaySeen = 0;
  int _leftSeen = 0;
  bool _eitherWay = false;
  int errors = 0;
  bool _handledError = false;

  SimDlnaTv get dlna => device as SimDlnaTv;
  int get loads => device.loads;
  late final bool queued;

  /// Whether the television is sent to the server itself.
  DirectRoute? route;

  /// Whether the television plays a playlist.
  bool playlists = true;

  /// Whether it may get the pieces of one from the server itself.
  bool sharesSignIn = false;
  late final _refusedPlaylists = <String?>{};

  /// What the television was said not to play, by kind of file.
  final learned = <String>[];

  late final _spent = SpentConversions((c) => server.throwAway(deviceId: c.deviceId, session: c.session));
  RemoteStreamLadder _newLadder() => RemoteStreamLadder(
    onLearned: (format, step) => learned.add('$format ${step.name}'),
    conversions: HandedOutConversions(_spent, device: 'tv'),
  );
  DateTime get now => time.clock.now();
  PlayerState get state => player.lastState;
  double get shown => state.position.inMilliseconds / 1000;
  TvEngine get tv => device.tv;

  String _t(double s) =>
      '${s ~/ 3600}:${'${s ~/ 60 % 60}'.padLeft(2, '0')}:${(s % 60).toStringAsFixed(1).padLeft(4, '0')}';

  void note(String what) {
    log.add('${now.toString().substring(11, 21)} $what');
    if (log.length > 400) log.removeRange(0, 200);
  }

  Never fail(String what) {
    problems.add(_told(what));
    throw _Stop();
  }

  String _told(String what) =>
      '$what\n  tv: ${tv.state.name} film ${tv.plan?['film']} at ${tv.filmAt == null ? '-' : _t(tv.filmAt!)} clock ${tv.clock.toStringAsFixed(1)} plan ${tv.plan} '
      'subtitle ${tv.subtitleShown} off ${tv.sidecarOff}\n  app: at ${_t(shown)} playing ${state.playing} buffering ${state.buffering} '
      'error ${state.error} completed ${state.completed}\n  wanted: film $film of ${server.films[film].length}s playing $playing audio $audio subtitle $subtitle cap $cap at ${_t(target)}\n'
      '    ${log.reversed.take(logLines).toList().reversed.join('\n    ')}';

  void start() {
    Logger.root.level = Level.ALL;
    _logs = Logger.root.onRecord.listen((r) {
      if (r.level >= Level.INFO) note('  ${r.loggerName}: ${r.message}');
    });
    LocalMediaProxy.debugAddress = 'phone';
    LocalMediaProxy.debugBind = () async => _http = SimHttpServer(phone, 5000 + random.nextInt(1000));
    device = _newDevice();
    server.playedByTv = () => !tv.direct && (_http?.closed ?? true) ? null : device.conversion;
    _connect(0);
    _watching = Timer.periodic(const Duration(seconds: 1), (_) => _watch());
  }

  SimDevice _newDevice() => _device()..tv.refusesPlaylists = !playlists;

  SimDevice _device() => switch (kind) {
    EveningDevice.chromecast => SimChromecast(server, () => _http!, random),
    EveningDevice.receiver => SimReceiver(server, () => _http!, random),
    EveningDevice.dlna => SimDlnaTv(server, () => _http!, random)..now = () => now,
  };

  void _connect(double at) {
    ends = 0;
    _slowSeen = 0;
    HttpOverrides.runWithHttpOverrides(() {
      phone.run(() {
        unawaited(_connectNow(at));
      });
    }, net);
    target = at;
    _lastShown = at;
    _lastTruth = at;
    disturb(loads: 1);
  }

  Future<RemoteStream?> _plan({
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    int? maxBitrate,
    Duration? startPosition,
    dynamic step,
    bool subtitlePicked = false,
  }) => server.plan(
    server.films[film],
    audio: audioStreamIndex,
    subtitle: subtitleStreamIndex,
    cap: maxBitrate,
    start: startPosition,
    step: step,
  );

  Future<RemoteSubtitle?> _sidecar(int index) async =>
      index == imageSubtitle ? null : RemoteSubtitle('http://server/film/$film/sub/$index.srt');

  Duration _length() => Duration(seconds: server.films[film].length);

  Future<void> _connectNow(double at) async {
    final from = Duration(milliseconds: (at * 1000).round());
    if (device.closed) {
      // What it still played makes way.
      tv.halt();
      device = _newDevice();
    }
    if (device case final SimReceiver receiver) {
      final created = _ReceiverPlayer(
        receiver,
        JellyfinCastContext(
          serverAddress: 'http://server',
          accessToken: 't',
          userId: 'u',
          deviceId: 'd',
          serverId: 's',
          serverVersion: '',
          itemStub: _stub(film),
          startPosition: from,
          maxBitrate: cap,
          audioStreamIndex: audio,
          subtitleStreamIndex: subtitle,
          upcoming: _upcoming,
        ),
        onSessionEnded: _ended,
      );
      created
        ..knownDuration = _length
        ..subtitleTracks = (() => [for (final index in const [3, 4, imageSubtitle]) _sub(index)])
        ..serverAnswers = _serverAnswers
        ..onReceiverChangedItem = _followed;
      player = created;
    } else if (device case final SimChromecast chromecast) {
      player = CastMediaPlayer(
        MessageCastMediaLink(chromecast),
        'TV',
        streamBuilder: _plan,
        subtitleBuilder: _sidecar,
        knownDuration: _length,
        route: route,
        refusedPlaylists: _refusedPlaylists,
        sharesSignIn: sharesSignIn,
        ladder: _newLadder(),
        initialAudioStreamIndex: audio,
        initialSubtitleStreamIndex: subtitle,
        initialMaxBitrate: cap,
        onSessionEnded: _ended,
      );
    } else {
      player = await DlnaPlayer.connect(
        DlnaRenderer(id: 'tv', name: 'TV', avTransportControlUrl: Uri.parse('http://tv/avt')),
        streamBuilder: _plan,
        ladder: _newLadder(),
        subtitleSidecarBuilder: _sidecar,
        knownDuration: _length,
        initialAudioStreamIndex: audio,
        initialSubtitleStreamIndex: subtitle,
        initialMaxBitrate: cap,
        onSessionEnded: _ended,
      );
    }
    if (player case final BringsPictureBack brings) brings.onBringingBack = () => broughtBack++;
    _states = player.stateStream.listen(_onState);
    connected = true;
    await player.init(VideoPlayerSettingsModel());
    await player.loadVideo('', playing, startPosition: from);
  }

  /// On another network than the television, the phone does not get to the
  /// server at all.
  late bool seesServer = random.nextInt(4) > 0;

  Future<bool> _serverAnswers() async {
    await Future<void>.delayed(net.latency);
    return seesServer && !server.down && !net.cut;
  }

  Map<String, dynamic> _stub(int film) => {
    'Id': 'film-$film',
    'Name': 'film-$film',
    'Type': 'Episode',
    'MediaType': 'Video',
    'IsFolder': false,
  };

  List<Map<String, dynamic>> get _upcoming =>
      queued ? [for (var i = film + 1; i < server.films.length; i++) _stub(i)] : const [];

  /// How often the viewer was told that the picture is being brought back.
  int broughtBack = 0;

  void _pointAtFilm() => (player as JellyfinReceiverPlayer).updateItem(
    itemStub: _stub(film),
    audioStreamIndex: audio,
    subtitleStreamIndex: subtitle,
    maxBitrate: cap,
    upcoming: _upcoming,
  );

  /// The receiver went on by itself.
  Future<void> _followed(String item) async {
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (!connected) return;
    film = int.parse(item.split('-').last);
    note('--- next film, by the receiver');
    audio = defaultAudio;
    if (subtitle == imageSubtitle) subtitle = 3;
    // Paused just as it went on, it is the next one that stands still.
    // And paused in its last seconds it may have played those out: either will
    // do for the next one.
    if (!playing) _eitherWay = true;
    playing = _pausedAt == null || now.difference(_pausedAt!) > const Duration(seconds: 3);
    goingTo(0);
    // The app may want another track than the receiver took.
    disturb(loads: 1);
    _pointAtFilm();
    (player as JellyfinReceiverPlayer).checkReceiverTracks();
  }

  /// Something is done or happens now: what follows needs a moment, and may
  /// take [loads] new streams.
  void disturb({int loads = 0}) {
    _calmSince = now;
    _loadsAllowed += loads;
  }

  /// The session may end from here on.
  void mayEnd([Duration within = const Duration(minutes: 3)]) => _mayEndUntil = now.add(within);

  void _ended() {
    note('session ended, app at ${_t(shown)}');
    ends++;
    if (ends > 1) problems.add('ended twice');
    final until = _mayEndUntil;
    final idledOut = switch (device) {
      final SimChromecast chromecast => chromecast.idledOut,
      _ => false,
    };
    if (!idledOut && (until == null || now.isAfter(until))) problems.add('the session ended by itself');
    // The film goes on in the app from here: no further off than what was on
    // its way to the television.
    final truth = tv.filmAt ?? _lastTruth;
    // Unless that has gone on to the next one meanwhile.
    if ((tv.plan == null || tv.plan!['film'] == film) && (shown - truth).abs() > 75 && (shown - target).abs() > 12) {
      problems.add('handed back at ${_t(shown)}, the television was at ${_t(truth)}');
    }
    connected = false;
  }

  void _onState(PlayerState s) {
    // What was sent to it while it slept comes all at once, oldest first.
    if (!connected || now == _woke) return;
    final at = s.position.inMilliseconds / 1000;
    if (s.completed) return;
    final truth = tv.filmAt;
    // A jump goes to where the television is, or was told to go.
    if (tv.plan?['film'] == film &&
        (at - _lastShown).abs() > 15 &&
        (at - target).abs() > 12 &&
        (truth == null || (at - truth).abs() > 12) &&
        (at - _lastTruth).abs() > 12) {
      problems.add(_told('the place jumped from ${_t(_lastShown)} to ${_t(at)}'));
    }
    _lastShown = at;
  }

  void _check() {
    problems.addAll(server.misdeeds);
    server.misdeeds.clear();
    if (problems.isEmpty) return;
    fail(problems.removeAt(0));
  }

  void _watch() {
    final truth = tv.filmAt;
    if (truth != null && tv.state != TvState.loading) _lastTruth = truth;
    if (!connected || phone.frozen || problems.isNotEmpty) return;
    final s = state;
    if (s.completed) {
      if (_lastTruth < server.films[film].length - 40) problems.add('called finished at ${_t(_lastTruth)}');
      if (shown < server.films[film].length - 5) problems.add('finished with the place at ${_t(shown)}');
      _next();
      return;
    }
    if (s.error && !_handledError) {
      errors++;
      _handledError = true;
      note('error shown');
    }
    if (!s.error) _handledError = false;
    if (tv.slowStarts > _slowSeen) {
      _slowSeen = tv.slowStarts;
      disturb(loads: 2);
    }
    // As one stream then, and it is not handed one again.
    if (tv.playlistsLeft > _leftSeen) {
      _leftSeen = tv.playlistsLeft;
      disturb(loads: 1);
    }
    // Once more through the app, now and again.
    if (server.turnedAway > _awaySeen) {
      _awaySeen = server.turnedAway;
      disturb(loads: 1);
    }
    if (loads > _loadsAllowed) problems.add('$loads streams handed over, $_loadsAllowed expected');
  }

  void _next() {
    if (film + 1 >= server.films.length) {
      allDone = true;
      connected = false;
      return;
    }
    film++;
    note('--- next film');
    if (subtitle == imageSubtitle) subtitle = 3;
    audio = defaultAudio;
    playing = true;
    goingTo(0);
    disturb(loads: 1);
    app((p) async {
      if (p is JellyfinReceiverPlayer) {
        _pointAtFilm();
        return p.loadVideo('', true);
      }
      (p as RemoteStreamPlayer).updateTrackSelection(
        audioStreamIndex: audio,
        subtitleStreamIndex: subtitle,
        maxBitrate: cap,
      );
      await p.loadVideo('', true);
    });
  }

  void goingTo(double at) => target = at;

  /// The viewer does something in the app.
  void app(Future<void> Function(BasePlayer player) f) => phone.deliver(() => unawaited(f(player)));

  void pass(Duration length) {
    var left = length;
    const step = Duration(seconds: 1);
    while (left > Duration.zero && !allDone) {
      async.elapse(left < step ? left : step);
      left -= step;
      _check();
    }
  }

  /// Lets everything come to rest and holds the evening to it.
  void settle({Duration within = const Duration(seconds: 130)}) {
    if (allDone) return;
    pass(within);
    if (allDone) return;
    // Whatever began meanwhile (the next film) gets its time too.
    while (now.difference(_calmSince) < const Duration(seconds: 90)) {
      pass(const Duration(seconds: 10));
      if (allDone) return;
    }
    if (!connected) return;
    // Resumed after a pause in which its stream died, it only finds out now.
    // And one that started slowly may have to start again.
    bool busy() => tv.state == TvState.buffering || tv.state == TvState.loading || state.buffering;
    for (var i = 0; i < 2 && !state.error && busy(); i++) {
      pass(const Duration(seconds: 100));
    }
    if (allDone || !connected) return;
    if (state.error) {
      // An error is an answer, but pressing play has to work after it.
      note('play pressed at the error');
      disturb(loads: 3);
      // By then the television takes what it is given.
      if (device case final SimReceiver receiver) receiver.refuses = 0;
      target = shown;
      playing = true;
      app((p) => p.play());
      pass(const Duration(seconds: 90));
      if (allDone || !connected) return;
      if (state.error) fail('play after an error does nothing');
    }
    _settled();
    // At rest nothing is handed over by itself.
    final before = loads;
    final filmBefore = film;
    pass(const Duration(seconds: 20));
    if (!allDone && film == filmBefore && loads != before) fail('streams handed over at rest');
    // By now the new one has played long enough to be sure of it.
    final plays = connected && playing && film == filmBefore && tv.state == TvState.playing;
    if (!allDone && plays && server.unheard == 0 && server.leftBehind.isNotEmpty) {
      fail('replaced conversions on the server: ${server.leftBehind}');
    }
  }

  void _settled() {
    // Just over: the next film is on its way.
    if (state.completed) return;
    // A film that came on this very moment, and its tracks after it.
    if (tv.filmAt == null && tv.state == TvState.loading) pass(const Duration(seconds: 20));
    final truth = tv.filmAt;
    // Changed while paused, a television is handed the stream but only starts
    // it on resume.
    if (truth == null && kind == EveningDevice.dlna && !playing && !state.playing && !state.buffering) {
      if ((shown - target).abs() > 3 && (shown - _lastTruth).abs() > 11) fail('waits at another place');
      return;
    }
    if (truth == null && server.films[film].length - shown < 12) {
      // The film is over this very moment.
      final before = film;
      pass(const Duration(seconds: 20));
      if (allDone || state.completed || film != before) return;
    }
    if (truth == null) fail('nothing on the television');
    if (_eitherWay) playing = state.playing;
    _eitherWay = false;
    if (state.playing != playing) fail('the app says playing ${state.playing}');
    if (tv.state != (playing ? TvState.playing : TvState.paused)) fail('the television is ${tv.state.name}');
    if (state.buffering) fail('still loading for the app');
    if (playing && tv.covered) fail('sound without a picture');
    if (tv.plan!['film'] != film) fail('another film on the television');
    // Paused before it played, it stands at the keyframe before the place the
    // app keeps showing: going there would lose some seconds with every change.
    final off = shown - truth;
    // And a television takes a place only once it plays.
    final parked = kind == EveningDevice.dlna && !playing && (shown - target).abs() < 1;
    if (!parked && (off < -3 || off > (playing ? 3 : 11))) {
      fail('the app is ${off.toStringAsFixed(1)}s off');
    }
    if (tv.plan!['audio'] != audio) fail('the wrong sound');
    if (tv.plan!['cap'] != (cap ?? 0)) fail('the wrong quality');
    final noneLeft = tv.sidecarOn && tv.sidecarEmpty && server.films[film].length - truth < 25;
    if (!noneLeft && tv.subtitleShown != subtitle) fail('the wrong subtitle');
    if (tv.sidecarOn && subtitle >= 0 && subtitle != imageSubtitle && tv.sidecarOff.abs() > 1.1) {
      fail('subtitles ${tv.sidecarOff.toStringAsFixed(1)}s off');
    }
  }

  // What the viewer does.

  void pressPlay() {
    note('> play');
    playing = true;
    disturb(loads: 1);
    app((p) => p.play());
  }

  void pressPause() {
    note('> pause');
    playing = false;
    _pausedAt = now;
    disturb();
    // The button does nothing for a film the app says is not playing.
    app((p) async {
      if (p.lastState.playing || p.lastState.error) return p.pause();
      note('  not taken: the app says it does not play');
    });
  }

  void pickSubtitle(int index) {
    note('> subtitle $index');
    if (index == subtitle) return;
    subtitle = index;
    goingTo(shown);
    disturb(loads: 1);
    app((p) => p.setSubtitleTrack(index < 0 ? SubStreamModel.no() : _sub(index), _NoModel()));
  }

  void pickAudio(int index) {
    note('> audio $index');
    if (index == audio) return;
    audio = index;
    goingTo(shown);
    disturb(loads: 1);
    app((p) => p.setAudioTrack(_audio(index), _NoModel()));
  }

  void pickQuality(int? value) {
    note('> quality $value');
    if (value == cap) return;
    cap = value;
    goingTo(shown);
    disturb(loads: 1);
    app(
      (p) => switch (p) {
        final CastMediaPlayer p => p.setMaxBitrate(value),
        final JellyfinReceiverPlayer p => p.setMaxBitrate(value),
        _ => (p as DlnaPlayer).setMaxBitrate(value),
      },
    );
  }

  void seekTo(double at) {
    final to = at.clamp(0, server.films[film].length - 60).toDouble();
    note('> seek ${_t(to)}');
    goingTo(to);
    disturb(loads: 1);
    app((p) => p.seek(Duration(milliseconds: (to * 1000).round())));
  }

  void reconnect() {
    pass(const Duration(seconds: 5));
    note('> cast again');
    final at = shown;
    final old = player;
    phone.deliver(() => unawaited(old.dispose()));
    unawaited(_states?.cancel());
    pass(const Duration(seconds: 3));
    if (kind == EveningDevice.dlna) {
      dlna
        ..off = false
        ..others = null;
    }
    _loadsAllowed = device.closed ? 0 : loads;
    playing = true;
    _connect(at);
  }

  // What happens to them.

  void sleep(Duration length, {void Function()? soon}) {
    note('! phone asleep for $length');
    // What it gets from the server itself goes on without the phone.
    final alone = tv.direct && tv.state == TvState.playing && soon == null && !server.down;
    final from = tv.filmAt ?? 0;
    phone.frozen = true;
    // What it was sent keeps coming for as long as it has some ahead.
    mayEnd(length + const Duration(minutes: 3));
    if (soon != null) {
      pass(const Duration(minutes: 1));
      soon();
    }
    pass(length);
    if (alone && (_lastTruth - from - length.inSeconds).abs() > 20 && _lastTruth < server.films[film].length - 30) {
      fail('the film stopped with the phone, at ${_t(_lastTruth)}');
    }
    note('! phone awake');
    _woke = now;
    phone.zone.parent!.run(phone.thaw);
    _lastShown = shown;
    disturb(loads: 2);
  }

  /// Someone stops the television [after] a while of the phone's sleep. What it
  /// was sent comes in one go when it wakes, or nothing does, its link [gone]:
  /// nothing may be put on there again by itself.
  void stoppedAsleep(Duration after, Duration length, {required bool gone}) {
    final left = server.films[film].length - shown;
    final on = tv.state == TvState.playing || tv.state == TvState.paused;
    // Only what has been on for a moment: a start that got lost is made again.
    if (left < 180 || !connected || !on || shown < 60) return;
    var stop = after;
    if (stop.inSeconds > left - 120) stop = Duration(seconds: left.round() - 120);
    if (stop > length) stop = length;
    // Told nothing, and over at about this time: that is how a film ends.
    final about = shown + length.inSeconds - server.films[film].length;
    final wasPlaying = playing;
    final silent = gone && (about < -120 || about > 800);
    note('! phone asleep for $length, stopped after $stop${silent ? ', and told nothing' : ''}');
    mayEnd(length + const Duration(minutes: 4));
    // It is handed back from what was told last.
    if (silent || kind == EveningDevice.dlna) target = shown;
    phone.frozen = true;
    if (silent) {
      device
        ..linkDown = true
        ..link(CastLinkEvent.suspended);
    }
    pass(stop);
    device.remoteStop();
    pass(length - stop);
    if (silent) {
      device
        ..linkDown = false
        ..link(CastLinkEvent.resumed);
      if (device case final SimChromecast chromecast) chromecast.forgetsMedia();
    }
    final before = loads;
    note('! phone awake');
    _woke = now;
    phone.zone.parent!.run(phone.thaw);
    _lastShown = shown;
    pass(const Duration(minutes: 2));
    // Awake again soon it tries once what may have been the network.
    // A cast that was paused is kept, and comes back paused.
    if (loads > before && length > (wasPlaying ? const Duration(minutes: 31) : const Duration(minutes: 121))) {
      fail('put on again at a television that was stopped');
    }
  }

  void serverAway(Duration length) {
    note('! server away for $length');
    server.down = true;
    // Asked again and again until it is back.
    if (kind == EveningDevice.receiver) disturb(loads: 3 + length.inSeconds ~/ 15);
    server.breakStreams();
    pass(length);
    note('! server back');
    server.down = false;
    disturb(loads: 6);
  }

  void breakStreams() {
    note('! streams break');
    disturb(loads: 1);
    server.breakStreams();
  }

  void endEarly() {
    note('! conversion ends early');
    // So near the end it cannot be told from a stop with the remote.
    if (kind == EveningDevice.dlna && server.films[film].length - _lastTruth < 420) mayEnd();
    disturb(loads: 2);
    server.endConversionsEarly();
  }

  void stall({bool quiet = false}) {
    note('! streams stall${quiet ? ', and nothing is said of it' : ''}');
    tv.quietWhenDry = quiet;
    disturb(loads: 2);
    server.stallStreams();
    // It plays what it has first, and then is given a while.
    pass(const Duration(seconds: 110));
    disturb();
  }

  /// The television refuses the next [streams] that Jellyfin's receiver has
  /// the server make.
  void refuses(int streams) {
    note('! the television refuses $streams streams');
    disturb(loads: streams);
    (device as SimReceiver).refuses = streams;
  }

  /// The receiver takes whatever it is handed next and never begins.
  void receiverSticks() {
    note('! the receiver is stuck');
    // Once more on the receiver started anew; and where that was only just
    // done, again and then in another picture.
    disturb(loads: 3);
    tv.stuck = true;
  }

  /// The phone loses its wifi: nothing new gets through, and what runs
  /// survives a short one.
  void wifiGone(Duration length) {
    note('! wifi gone for $length');
    net.cut = true;
    if (length > const Duration(seconds: 15)) mayEnd(length + const Duration(minutes: 1));
    pass(length < const Duration(seconds: 12) ? length : const Duration(seconds: 12));
    if (length > const Duration(seconds: 12)) {
      server.breakStreams(onlyPhone: true);
      _http?.breakAll();
      device.link(CastLinkEvent.suspended);
      pass(length - const Duration(seconds: 12));
    }
    net.cut = false;
    if (length > const Duration(seconds: 12)) device.link(CastLinkEvent.resumed);
    note('! wifi back');
    disturb(loads: 6);
  }

  /// The television no longer gets to the server, the phone still does.
  void tvLosesWay(TvWay way) {
    note('! the television loses its way to the server: ${way.name}');
    disturb(loads: 5);
    server.tvLosesWay(way);
    pass(const Duration(minutes: 3));
    disturb();
  }

  void linkSuspended(Duration length, {bool comesBack = true}) {
    note('! link suspended for $length');
    device
      ..linkDown = true
      ..link(CastLinkEvent.suspended);
    pass(length);
    if (comesBack) {
      device
        ..linkDown = false
        ..link(CastLinkEvent.resumed);
      note('! link back');
    } else {
      mayEnd();
      device.link(CastLinkEvent.lost);
      note('! link ended');
    }
    disturb(loads: 1);
  }

  void remote(void Function() f, String what) {
    note('! remote: $what');
    f();
    disturb();
  }

  void end() {
    _watching?.cancel();
    unawaited(_states?.cancel());
    phone.zone.parent!.run(phone.thaw);
    final last = connected || ends > 0 || allDone ? player : null;
    if (last != null) phone.run(() => unawaited(last.dispose()));
    async.elapse(const Duration(seconds: 30));
    problems.addAll(server.misdeeds);
    if (problems.isEmpty && server.leftBehind.isNotEmpty) {
      problems.add(
        'left on the server: ${server.leftBehind}, ${server.unheard} times unheard\n'
        '    ${log.reversed.take(logLines).toList().reversed.join('\n    ')}',
      );
    }
    unawaited(_logs?.cancel());
    LocalMediaProxy.debugAddress = null;
    LocalMediaProxy.debugBind = null;
  }
}
