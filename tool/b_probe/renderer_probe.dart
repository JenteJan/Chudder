// Assignment B probe: Chudder's own LibMPV (media_kit, D3D11 texture, HDR
// window switching) over local files, for renderer comparisons.
//
// Env:
//   CHUDDER_PROBE_FILES   ';'-separated local files
//   CHUDDER_PROBE_MODE    capture | timing | manual (default manual)
//   CHUDDER_PROBE_OUT     handshake dir (capture mode)
//   CHUDDER_PROBE_STEPS   paper white steps for HDR files, e.g. 203;300;400;800
//   CHUDDER_PROBE_AT      start position in seconds (default 5)
//   CHUDDER_PROBE_HDR     0 = the HDR setting off (tone map to SDR in the app)
//   CHUDDER_MPV_RENDERER  gpu | gpu-next (read by LibMPV)
//
// Every result is a stdout line starting with "probe:"; JSON results start
// with "probe: json ".
//
// Manual keys: n next file, b next brightness step, s subtitles on/off,
// space play/pause, left/right seek 10 s.
//
// Build: flutter build windows --release -t tool/b_probe/renderer_probe.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:media_kit/media_kit.dart';

import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';
import 'package:chudder/wrappers/players/windows_hdr.dart';

final _env = Platform.environment;
final _sw = Stopwatch()..start();

void say(String line) => stdout.writeln('probe: [${_sw.elapsedMilliseconds}] $line');
void sayJson(Map<String, Object?> data) => stdout.writeln('probe: json ${jsonEncode(data)}');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const RendererProbe());
}

class RendererProbe extends StatefulWidget {
  const RendererProbe({super.key});

  @override
  State<RendererProbe> createState() => _RendererProbeState();
}

class _RendererProbeState extends State<RendererProbe> {
  LibMPV player = LibMPV();
  late final List<String> files = _env['CHUDDER_PROBE_FILES']!.split(';');
  late final String mode = _env['CHUDDER_PROBE_MODE'] ?? 'manual';
  late final List<double> steps =
      (_env['CHUDDER_PROBE_STEPS'] ?? '203;300;400;800').split(';').map(double.parse).toList();
  late final double at = double.parse(_env['CHUDDER_PROBE_AT'] ?? '5');
  int index = 0;
  int generation = 0;
  bool ready = false;
  bool subs = false;
  String label = '';

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    if (_env['CHUDDER_PROBE_HDR'] == '0') WindowsHdr.enabled.value = false;
    say('mode $mode renderer $rendererName');
    unawaited(_run().catchError((Object error, StackTrace stack) {
      say('error $error\n$stack');
    }));
  }

  dynamic get native => player.debugNative;

  Future<String?> prop(String name) async {
    try {
      return await native.getProperty(name) as String;
    } catch (_) {
      return null;
    }
  }

  Future<void> setProp(String name, String value) async => native.setProperty(name, value);

  Future<void> command(List<String> args) async => native.command(args);

  String get rendererName => _env['CHUDDER_MPV_RENDERER'] ?? 'gpu';

  void _relabel() {
    final file = files[index % files.length].split(RegExp(r'[\\/]')).last;
    label = 'asked $rendererName | paper white ${WindowsHdr.paperWhiteNits.value.round()} | '
        'HDR ${WindowsHdr.active.value ? 'on' : 'off'} | $file';
    if (mounted) setState(() {});
  }

  /// New player (as the app makes one per film), open [file] at [position],
  /// and time it: init, load, first frame.
  Future<Map<String, Object?>> _open(String file, {required bool play, double? position}) async {
    // As the app does: one LibMPV, init again for every film (it keeps the
    // mpv context when the settings allow, see LibMPV.init).
    final t0 = _sw.elapsedMicroseconds;
    final t1 = _sw.elapsedMicroseconds;
    say('init');
    await player.init(VideoPlayerSettingsModel());
    say('init done');
    if (!ready) generation++;
    setState(() => ready = true);
    final t2 = _sw.elapsedMicroseconds;
    final first = player.debugController?.waitUntilFirstFrameRendered;
    await player.loadVideo(file, play, startPosition: Duration(milliseconds: ((position ?? at) * 1000).round()));
    say('loaded');
    final t3 = _sw.elapsedMicroseconds;
    var firstFrame = -1.0;
    if (first != null) {
      try {
        await first.timeout(const Duration(seconds: 20));
        firstFrame = (_sw.elapsedMicroseconds - t2) / 1000;
      } on TimeoutException {
        firstFrame = -1;
      }
    }
    _relabel();
    return {
      'file': file,
      'disposeMs': (t1 - t0) / 1000,
      'initMs': (t2 - t1) / 1000,
      'loadCallMs': (t3 - t2) / 1000,
      'firstFrameMs': firstFrame,
    };
  }

  Future<Map<String, Object?>> _state() async {
    final names = [
      'user-data/media-kit/renderer',
      'mpv-version',
      'hwdec',
      'hwdec-current',
      'vo',
      'current-vo',
      'video-params/pixelformat',
      'video-params/hw-pixelformat',
      'video-params/colormatrix',
      'video-params/primaries',
      'video-params/gamma',
      'video-params/sig-peak',
      'video-params/max-luma',
      'video-params/max-cll',
      'video-params/max-fall',
      'video-out-params/primaries',
      'video-out-params/gamma',
      'target-trc',
      'target-prim',
      'target-peak',
      'tone-mapping',
      'hdr-compute-peak',
      'time-pos',
      'aid',
      'sid',
      'width',
      'height',
    ];
    final out = <String, Object?>{};
    for (final n in names) {
      out[n] = await prop(n);
    }
    out['paperWhite'] = WindowsHdr.paperWhiteNits.value;
    out['hdrActive'] = WindowsHdr.active.value;
    return out;
  }

  /// Asks the driver for a float capture named [tag] and waits for it.
  Future<void> _capture(String tag) async {
    final dir = _env['CHUDDER_PROBE_OUT']!;
    final done = File('$dir/$tag.done');
    say('capture $tag');
    File('$dir/$tag.req').writeAsStringSync('');
    for (var i = 0; i < 300 && !done.existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!done.existsSync()) say('capture $tag timed out');
  }

  /// The same frame drawn again a few times, for per-frame peak detection.
  Future<void> _settle() async {
    for (var i = 0; i < 4; i++) {
      await command(['seek', '$at', 'absolute', 'exact']);
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    await Future<void>.delayed(const Duration(milliseconds: 800));
  }

  Future<void> _run() async {
    WindowsHdr.paperWhiteNits.value = steps.first;
    if (mode == 'manual') {
      final r = await _open(files[0], play: false);
      sayJson({'event': 'open', ...r, ...await _state()});
      return;
    }
    // Let the window reach its final size before measuring.
    say('starting');
    if (mode == 'capture') {
      for (index = 0; index < files.length; index++) {
        final file = files[index];
        WindowsHdr.paperWhiteNits.value = steps.first;
        final r = await _open(file, play: false);
        if (file.contains('+sub')) {
          // mpv draws the text (the libass setting, and every bitmap
          // subtitle): the path the renderer changes. The app's own text
          // drawing is Flutter UI and stays at SDR white either way.
          await setProp('sid', '1');
          await setProp('sub-visibility', 'yes');
        }
        await Future<void>.delayed(const Duration(seconds: 2));
        final st = await _state();
        final hdr = st['video-params/gamma'] == 'pq' || st['video-params/gamma'] == 'hlg';
        for (final step in hdr ? steps : steps.take(1)) {
          WindowsHdr.paperWhiteNits.value = step;
          _relabel();
          await Future<void>.delayed(const Duration(milliseconds: 600));
          await _settle();
          final s = await _state();
          sayJson({'event': 'capture', 'n': index, 'step': step, ...r, ...s});
          await _capture('f$index-s${step.round()}');
        }
      }
    } else if (mode == 'timing') {
      await _timing();
    }
    say('done');
    if (mode == 'capture') await player.dispose();
    say('disposed');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    exit(0);
  }

  Future<double> _waitUntil(Future<bool> Function() check, {int timeoutMs = 10000}) async {
    final t = _sw.elapsedMicroseconds;
    while ((_sw.elapsedMicroseconds - t) / 1000 < timeoutMs) {
      if (await check()) return (_sw.elapsedMicroseconds - t) / 1000;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return -1;
  }

  Future<void> _timing() async {
    // Cold: the first film of the process; warm: the same file again, and
    // then each other file, each on a new player as the app does.
    for (var round = 0; round < files.length + 1; round++) {
      index = round == 0 ? 0 : round - 1;
      final file = files[index];
      final r = await _open(file, play: true, position: 2);
      final st = await _state();
      sayJson({'event': 'open', 'kind': round == 0 ? 'cold' : 'warm', 'n': index, ...r, ...st});
      // Play 8 s, count drops.
      await Future<void>.delayed(const Duration(seconds: 8));
      final drops = <String, Object?>{};
      for (final n in [
        'frame-drop-count',
        'decoder-frame-drop-count',
        'vo-delayed-frame-count',
        'mistimed-frame-count',
        'estimated-vf-fps',
        'container-fps',
        'time-pos',
      ]) {
        drops[n] = await prop(n);
      }
      sayJson({'event': 'play8s', 'n': index, ...drops});
      // Seeks, exact, as the player's precise seek.
      for (final target in [20.0, 6.0, 14.0, 3.0]) {
        final dur = double.tryParse(await prop('duration') ?? '') ?? 0;
        final tgt = dur > 0 ? (target < dur - 2 ? target : dur / 3) : target;
        final t = _sw.elapsedMicroseconds;
        await command(['seek', '$tgt', 'absolute', 'exact']);
        final settled = await _waitUntil(() async {
          final seeking = await prop('seeking');
          final pos = double.tryParse(await prop('time-pos') ?? '') ?? -1;
          return seeking == 'no' && (pos - tgt).abs() < 0.5;
        });
        final total = settled < 0 ? -1 : (_sw.elapsedMicroseconds - t) / 1000;
        sayJson({'event': 'seek', 'n': index, 'target': tgt, 'ms': total});
        await Future<void>.delayed(const Duration(milliseconds: 700));
      }
      // Audio switch, when the file has two tracks.
      if (file.contains('2a')) {
        for (final aid in ['2', '1']) {
          final posBefore = double.tryParse(await prop('time-pos') ?? '') ?? 0;
          final t = _sw.elapsedMicroseconds;
          await setProp('aid', aid);
          final ms = await _waitUntil(() async {
            final cur = await prop('current-tracks/audio/id');
            final rate = await prop('audio-params/samplerate');
            return cur == aid && rate != null && rate.isNotEmpty;
          });
          final total = ms < 0 ? -1 : (_sw.elapsedMicroseconds - t) / 1000;
          await Future<void>.delayed(const Duration(seconds: 2));
          final posAfter = double.tryParse(await prop('time-pos') ?? '') ?? 0;
          sayJson({
            'event': 'audio',
            'n': index,
            'aid': aid,
            'ms': total,
            'advanced2s': posAfter - posBefore,
            'drops': await prop('frame-drop-count'),
            'paused-for-cache': await prop('paused-for-cache'),
          });
        }
      }
    }
    final t = _sw.elapsedMicroseconds;
    await player.dispose();
    sayJson({'event': 'teardown', 'ms': (_sw.elapsedMicroseconds - t) / 1000});
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || mode != 'manual') return false;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.keyB) {
      final next = steps[(steps.indexOf(WindowsHdr.paperWhiteNits.value) + 1) % steps.length];
      WindowsHdr.paperWhiteNits.value = next;
      say('brightness $next');
      _relabel();
      return true;
    }
    if (key == LogicalKeyboardKey.keyN) {
      index++;
      unawaited(() async {
        final r = await _open(files[index % files.length], play: false);
        sayJson({'event': 'open', ...r, ...await _state()});
      }());
      return true;
    }
    if (key == LogicalKeyboardKey.keyS) {
      subs = !subs;
      unawaited(setProp('sid', subs ? '1' : 'no'));
      return true;
    }
    if (key == LogicalKeyboardKey.space) {
      unawaited(player.playOrPause());
      return true;
    }
    if (key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.arrowLeft) {
      unawaited(command(['seek', key == LogicalKeyboardKey.arrowRight ? '10' : '-10', 'relative', 'exact']));
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(color: Colors.white, fontSize: 18);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: Colors.black,
        body: Column(children: [
          Container(
            width: double.infinity,
            color: const Color(0xFF202020),
            padding: const EdgeInsets.all(8),
            child: Text(label, style: style),
          ),
          Expanded(
            child: ready
                ? (player.videoWidget(ValueKey('probe$generation'), BoxFit.contain) ?? const SizedBox.shrink())
                : const SizedBox.shrink(),
          ),
        ]),
      ),
    );
  }
}
