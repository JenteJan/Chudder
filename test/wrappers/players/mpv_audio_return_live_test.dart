// The sound after the output went away, against a real libmpv: mpv that
// cannot open its output gives up on the audio track and stays silent, even
// once a good output is chosen again, until the track is selected again
// (MpvAudioReturn). An output that is not there stands in for headphones
// switched off.
//
// By hand, on Windows (wasapi), muted: CHUDDER_TEST_LIBMPV=<path to
// libmpv-2.dll>, with ffmpeg on the PATH to make the film.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

import 'package:chudder/wrappers/players/mpv_audio_return.dart';
import 'package:chudder/wrappers/players/mpv_file_opening.dart';

final _libmpv = Platform.environment['CHUDDER_TEST_LIBMPV'];

const _missingOutput = 'wasapi/{00000000-0000-0000-0000-000000000000}';

void main() {
  late Directory dir;
  late Player player;
  late NativePlayer native;
  final opening = MpvFileOpening();
  final audioReturn = MpvAudioReturn();
  final logs = <String>[];

  setUpAll(() async {
    if (_libmpv == null) return;
    dir = Directory.systemTemp.createTempSync('mpv_audio_return');
    final result = await Process.run('ffmpeg', [
      '-loglevel', 'error', '-y', //
      '-f', 'lavfi', '-i', 'testsrc=size=320x240:rate=24',
      '-f', 'lavfi', '-i', 'sine=frequency=440',
      '-t', '60', '-c:v', 'libx264', '-preset', 'ultrafast',
      '-c:a', 'aac', '${dir.path}/film.mkv',
    ]);
    if (result.exitCode != 0) throw StateError('ffmpeg: ${result.stderr}');

    MediaKit.ensureInitialized(libmpv: _libmpv);
    NativePlayer.test = true;
    player = Player(
      configuration: const PlayerConfiguration(
        vo: 'null',
        muted: true,
        logLevel: MPVLogLevel.warn,
      ),
    );
    native = player.platform as NativePlayer;
    await native.setProperty('ao', 'wasapi');
    player.stream.log.listen((entry) => logs.add(entry.text));
    await native.observeEvent(mpvEventStartFile, (_) async {
      opening.startFile();
      audioReturn.fileStarting();
    });
    await native.observeEvent(
      mpvEventFileLoaded,
      (_) async => opening.fileLoaded(),
    );
    await native.observeProperty('aid', (aid) async => audioReturn.played(aid));
  });

  tearDownAll(() async {
    if (_libmpv == null) return;
    audioReturn.dispose();
    await player.dispose();
    dir.deleteSync(recursive: true);
  });

  Future<String> property(String name) => native.getProperty(name);

  /// Waits for [name] to read [wanted], and gives what it reads.
  Future<String> settle(String name, bool Function(String) wanted) async {
    for (var i = 0; i < 50; i++) {
      final value = await property(name);
      if (wanted(value)) return value;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return property(name);
  }

  Future<void> playFilm() async {
    opening.begin();
    await native.setProperty('audio-device', 'auto');
    await native.setProperty('aid', 'auto');
    await player.open(Media('${dir.path}/film.mkv'));
    await opening.untilOpened();
    expect(await settle('current-ao', (ao) => ao.isNotEmpty), 'wasapi');
    expect(await property('aid'), '1');
    logs.clear();
  }

  /// The output goes away under the playing film: mpv gives up on its track.
  Future<void> loseOutput() async {
    await native.setProperty('audio-device', _missingOutput);
    expect(await settle('aid', (aid) => aid == 'no'), 'no');
    expect(await property('current-ao'), '');
    await settle(
      'aid',
      (_) => logs.any((l) => l.contains(mpvAudioOutputFailed)),
    );
    expect(logs.any((l) => l.contains(mpvAudioOutputFailed)), isTrue);
  }

  Future<String?> restore() => audioReturn.restore(
    opening: opening.isOpening,
    getProperty: property,
    switchTo: (aid) => native.setProperty('aid', aid),
  );

  final skip = _libmpv == null
      ? 'no libmpv given (CHUDDER_TEST_LIBMPV)'
      : !Platform.isWindows
      ? 'wasapi is Windows only'
      : false;

  group('the output goes away and comes back', skip: skip, () {
    tearDown(() async {
      await player.stop();
      audioReturn.chose('auto');
    });

    test(
      'mpv stays silent once a good output is back: why it is needed',
      () async {
        await playFilm();
        await loseOutput();
        await native.setProperty('audio-device', 'auto');
        // Asking for mpv's own choice again changes nothing: it set the choice
        // to that itself when it gave up.
        await native.setProperty('aid', 'auto');
        await Future<void>.delayed(const Duration(seconds: 1));
        expect(await property('aid'), 'no');
        expect(await property('current-ao'), '');
      },
    );

    test(
      'the track it played is selected again and the sound is back',
      () async {
        await playFilm();
        await loseOutput();
        await native.setProperty('audio-device', 'auto');
        expect(await restore(), '1');
        expect(await settle('aid', (aid) => aid == '1'), '1');
        expect(await settle('current-ao', (ao) => ao.isNotEmpty), 'wasapi');
      },
    );

    test('a track picked by hand is the one that comes back', () async {
      await playFilm();
      await native.setProperty('aid', '1');
      audioReturn.chose('1');
      await loseOutput();
      await native.setProperty('audio-device', 'auto');
      expect(await restore(), '1');
      expect(await settle('current-ao', (ao) => ao.isNotEmpty), 'wasapi');
    });

    test('while the output is still away the track stays off', () async {
      await playFilm();
      await loseOutput();
      expect(await restore(), '1');
      expect(await settle('aid', (aid) => aid == 'no'), 'no');
      expect(await property('current-ao'), '');
    });

    test('no sound picked on purpose stays off', () async {
      await playFilm();
      await native.setProperty('aid', 'no');
      audioReturn.chose('no');
      await native.setProperty('audio-device', 'auto');
      expect(await restore(), isNull);
      expect(await property('aid'), 'no');
    });
  });
}
