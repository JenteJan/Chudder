// The subtitle a film starts on, against a real libmpv, the way the player
// picks it at the start: opened on its start tracks, an embedded track or a
// subtitle file next to the film picked after, each waiting for the film to
// be open (MpvFileOpening). The film before it in the same player had its
// subtitle switched, which is what makes mpv set a pick made too early back
// to its own: on a television a subtitle file that was in before mpv had read
// the film was dropped that way, and the film played with no subtitle.
//
// By hand, silent (no picture, no sound): CHUDDER_TEST_LIBMPV=<path to
// libmpv-2.dll>, with ffmpeg on the PATH to make the films.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

import 'package:chudder/wrappers/players/lib_mpv.dart';
import 'package:chudder/wrappers/players/mpv_file_opening.dart';
import 'package:chudder/wrappers/players/subtitle_server_copy.dart';

final _libmpv = Platform.environment['CHUDDER_TEST_LIBMPV'];

/// Serves the films and the subtitle file, each held back until the test
/// lets it go, so the file can be had in before or after mpv reads the film.
class _Server {
  _Server(this._dir);

  final Directory _dir;
  late final HttpServer _server;
  final _held = <String, Completer<void>>{};

  String get base => 'http://127.0.0.1:${_server.port}';

  /// [name] is served once [release] is called for it.
  void hold(String name) => _held[name] = Completer<void>();
  void release(String name) {
    final held = _held[name];
    if (held != null && !held.isCompleted) held.complete();
  }

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) async {
      final name = request.uri.pathSegments.last;
      await _held[name]?.future;
      final bytes = await File('${_dir.path}/$name').readAsBytes();
      var start = 0, end = bytes.length - 1;
      final range = RegExp(
        r'bytes=(\d+)-(\d*)',
      ).firstMatch(request.headers.value('range') ?? '');
      if (range != null) {
        start = int.parse(range[1]!);
        if (range[2]!.isNotEmpty) end = int.parse(range[2]!);
        request.response
          ..statusCode = HttpStatus.partialContent
          ..headers.set('content-range', 'bytes $start-$end/${bytes.length}');
      }
      request.response
        ..headers.set('accept-ranges', 'bytes')
        ..contentLength = end - start + 1
        ..add(bytes.sublist(start, end + 1));
      try {
        await request.response.close();
      } catch (_) {}
    });
  }

  Future<void> close() => _server.close(force: true);
}

Future<void> _ffmpeg(List<String> arguments) async {
  final result = await Process.run('ffmpeg', [
    '-loglevel',
    'error',
    '-y',
    ...arguments,
  ]);
  if (result.exitCode != 0) throw StateError('ffmpeg: ${result.stderr}');
}

String _srt(String line) => '1\n00:00:00,200 --> 00:00:30,000\n$line\n\n';

String _ass(String line) =>
    '[Script Info]\nScriptType: v4.00+\n\n[V4+ Styles]\n'
    'Format: Name, Fontname, Fontsize, PrimaryColour, Bold, Italic, Alignment, MarginL, MarginR, MarginV\n'
    'Style: Default,Arial,20,&H00FFFFFF,0,0,2,10,10,10\n\n[Events]\n'
    'Format: Layer, Start, End, Style, Text\nDialogue: 0,0:00:00.20,0:00:30.00,Default,$line\n';

void main() {
  late Directory dir;
  late _Server server;
  late Player player;
  late NativePlayer native;
  final opening = MpvFileOpening();

  setUpAll(() async {
    if (_libmpv == null) return;
    dir = Directory.systemTemp.createTempSync('mpv_start_subtitle');
    File('${dir.path}/before.srt').writeAsStringSync(_srt('BEFORE'));
    File('${dir.path}/english.srt').writeAsStringSync(_srt('EMBEDDED TEXT'));
    File('${dir.path}/styled.ass').writeAsStringSync(_ass('EMBEDDED ASS'));
    File(
      '${dir.path}/file.srt',
    ).writeAsStringSync(_srt('FILE NEXT TO THE FILM'));
    final picture = [
      '-f',
      'lavfi',
      '-i',
      'testsrc=size=320x240:rate=24',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=440',
    ];
    // The film before: one subtitle. The film: two, so its tracks are not
    // the ones the film before had, the first marked as the default - what
    // mpv goes back to when it sets an early pick back.
    await _ffmpeg([
      ...picture, '-i', '${dir.path}/before.srt', '-t', '30', //
      '-map',
      '0',
      '-map',
      '1',
      '-map',
      '2',
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-c:a',
      'aac',
      '-c:s', 'srt', '${dir.path}/before.mkv',
    ]);
    await _ffmpeg([
      ...picture,
      '-i',
      '${dir.path}/english.srt',
      '-i',
      '${dir.path}/styled.ass',
      '-t',
      '30', //
      '-map',
      '0',
      '-map',
      '1',
      '-map',
      '2',
      '-map',
      '3',
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-c:a',
      'aac',
      '-c:s:0',
      'srt',
      '-c:s:1',
      'ass',
      '-disposition:s:0',
      'default',
      '-disposition:s:1',
      '0',
      '${dir.path}/film.mkv',
    ]);
    server = _Server(dir);
    await server.start();

    MediaKit.ensureInitialized(libmpv: _libmpv);
    NativePlayer.test = true;
    player = Player(
      configuration: const PlayerConfiguration(vo: 'null', muted: true),
    );
    native = player.platform as NativePlayer;
    await native.setProperty('ao', 'null');
    await native.observeEvent(
      mpvEventStartFile,
      (_) async => opening.startFile(),
    );
    await native.observeEvent(
      mpvEventFileLoaded,
      (_) async => opening.fileLoaded(),
    );
  });

  tearDownAll(() async {
    if (_libmpv == null) return;
    await player.dispose();
    await server.close();
    dir.deleteSync(recursive: true);
  });

  /// Plays the film before and switches its subtitle on, as a user would.
  Future<void> playFilmBefore() async {
    opening.begin();
    await native.setProperty('sid', 'no');
    await player.open(Media('${server.base}/before.mkv'));
    await opening.untilOpened();
    await native.setProperty('sid', '1');
    expect(await native.getProperty('current-tracks/sub/id'), '1');
    await player.stop();
  }

  /// Opens the film on [sid] as the player does: start tracks first.
  Future<void> openFilm({String sid = 'no'}) async {
    opening.begin();
    await native.setProperty('aid', '1');
    await native.setProperty('sid', sid);
    await player.open(Media('${server.base}/film.mkv'));
  }

  /// Adds the subtitle file as the player does, unselected, and its id.
  Future<String> addFile() async {
    await native.command([
      'sub-add',
      '${server.base}/file.srt',
      'auto',
      'chudder-sub-test',
      'auto',
    ]);
    final id = await subtitleTrackIdByTitle(
      native.getProperty,
      'chudder-sub-test',
    );
    return id!;
  }

  Future<void> expectOn(
    String id, {
    required bool external,
    required String text,
  }) async {
    expect(await native.getProperty('current-tracks/sub/id'), id);
    expect(
      await native.getProperty('current-tracks/sub/external'),
      external ? 'yes' : 'no',
    );
    final shown = await player.stream.subtitle
        .firstWhere((lines) => lines.first.contains(text))
        .timeout(
          const Duration(seconds: 5),
          onTimeout: () => player.state.subtitle,
        );
    expect(shown.first, contains(text));
  }

  final skip = _libmpv == null
      ? 'no libmpv given (CHUDDER_TEST_LIBMPV)'
      : false;

  group('after a film whose subtitle was switched', skip: skip, () {
    setUp(() async {
      server
        ..hold('film.mkv')
        ..hold('file.srt');
      await playFilmBefore();
    });

    tearDown(() async {
      server
        ..release('film.mkv')
        ..release('file.srt');
      await player.stop();
    });

    test(
      'a pick before the film is open is set back by mpv: why picks wait',
      () async {
        await openFilm();
        server.release('file.srt');
        final id = await addFile();
        await native.setProperty('sid', id);
        server.release('film.mkv');
        await opening.untilOpened();
        expect(await native.getProperty('current-tracks/sub/id'), '2');
      },
    );

    test('a subtitle file in before mpv has read the film', () async {
      await openFilm();
      server.release('file.srt');
      final id = await addFile();
      server.release('film.mkv');
      await opening.untilOpened();
      await native.setProperty('sid', id);
      await expectOn(id, external: true, text: 'FILE NEXT TO THE FILM');
    });

    test('a subtitle file in after the film is open', () async {
      await openFilm();
      server.release('film.mkv');
      final adding = addFile();
      await opening.untilOpened();
      server.release('file.srt');
      final id = await adding;
      await opening.untilOpened();
      await native.setProperty('sid', id);
      await expectOn(id, external: true, text: 'FILE NEXT TO THE FILM');
    });

    test('a switch in the film by the server\'s copy: the film plays on while it comes', () async {
      await openFilm(sid: '2');
      server.release('film.mkv');
      await opening.untilOpened();
      Future<SubtitleCopyPick> pick(Duration patience) => pickSubtitleServerCopy(
        address: '${server.base}/file.srt',
        started: true,
        trackId: '1',
        property: native.getProperty,
        load: (_) => addFile(),
        select: (id) => native.setProperty('sid', id),
        overtaken: () => false,
        patience: patience,
      );
      await native.setProperty('sid', '2');
      Future<double> place() async => double.tryParse(await native.getProperty('time-pos')) ?? 0;
      while (await place() < 0.3) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      // Not in time: the film has played on, and another call is answered.
      final before = await place();
      expect(await pick(const Duration(seconds: 1)), SubtitleCopyPick.notUsed);
      final after = await place();
      expect(after - before, greaterThan(0.7));
      expect(await native.getProperty('current-tracks/sub/id'), '2');
      server.release('file.srt');
      expect(await pick(const Duration(seconds: 3)), SubtitleCopyPick.selected);
      expect(await native.getProperty('current-tracks/sub/external'), 'yes');
      expect(await native.getProperty('paused-for-cache'), 'no');
    });

    test('a text track in the film, opened on it', () async {
      await openFilm(sid: '1');
      server.release('film.mkv');
      await opening.untilOpened();
      // The pick after the load, which puts right what the opening did.
      await player.setSubtitleTrack(
        player.state.tracks.subtitle.firstWhere((track) => track.id == '1'),
      );
      await expectOn('1', external: false, text: 'EMBEDDED TEXT');
    });

    test('a styled (ASS) track in the film, opened on it', () async {
      await openFilm(sid: '2');
      server.release('film.mkv');
      await opening.untilOpened();
      await player.setSubtitleTrack(
        player.state.tracks.subtitle.firstWhere((track) => track.id == '2'),
      );
      await expectOn('2', external: false, text: 'EMBEDDED ASS');
    });
  });
}
