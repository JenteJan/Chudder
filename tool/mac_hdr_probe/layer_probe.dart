// macOS HDR prototype probe: Chudder's own LibMPV (the film player, which may
// use the layer under the app) over local files, with the real VideoHole, for
// the layer against the texture (CHUDDER_MAC_VIDEO_LAYER=0).
//
// Env:
//   CHUDDER_PROBE_FILES    ';'-separated local files (inside the app's sandbox)
//                          or http(s) URLs
//   CHUDDER_PROBE_START    seconds each file starts at, as a resume (default 2)
//   CHUDDER_PROBE_STOP     1 = the player stopped between files, as the app
//                          stops the last item before it loads the next
//   CHUDDER_PROBE_MPV_LOG  a file for mpv's own log (log-file)
//   CHUDDER_PROBE_OPTIONS  ';'-separated mpv options as name=value, set before
//                          each file
//   CHUDDER_PROBE_SIZE     WxH: the film's size as the server would give it
//                          (LibMPV.videoSizeHint), for every file
//   CHUDDER_PROBE_SECONDS  seconds per file (default 12)
//   CHUDDER_PROBE_MOTION   1 = fly the picture into a mini player and back,
//                          and drag it about, while it plays (default 1)
//   CHUDDER_PROBE_WINDOW   1 = resize, move and full-screen the window during
//                          the first file (default 0); 2 = with it paused
//   CHUDDER_PROBE_HDR_STEPS 1 = log the HDR model (DisplayHdr) and step every
//                          file through the HDR brightness steps and the HDR
//                          switch off and on, 7 s each
//   CHUDDER_PROBE_FORCE_EDR 1 = take the window's screen as one with EDR
//   CHUDDER_PROBE_HDR_PAUSED 1 = the film paused during those steps
//   CHUDDER_PROBE_SHOTS    a folder: mpv's own picture (screenshot window)
//                          after each HDR step
//   CHUDDER_MAC_VIDEO_LAYER 0 = the texture, broken = a layer mpv cannot draw
//                          into; the layer when unset (on Apple silicon)
//   CHUDDER_MAC_VIDEO_LAYER_PROBE 1 = the host reads the layer's frames back
//   CHUDDER_MPV_RENDERER   gpu | gpu-next for the texture (read by LibMPV)
//
// Every result is a stdout line starting with "probe:"; JSON results start
// with "probe: json ".
//
// Build: flutter build macos --release --flavor production -t tool/mac_hdr_probe/layer_probe.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/wrappers/players/display_hdr.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';

final _env = Platform.environment;
final _sw = Stopwatch()..start();

void say(String line) => stdout.writeln('probe: [${_sw.elapsedMilliseconds}] $line');
void sayJson(Map<String, Object?> data) => stdout.writeln('probe: json ${jsonEncode(data)}');

/// The runner's HDR facts, with the screen taken as one that shows HDR
/// (CHUDDER_PROBE_FORCE_EDR=1): for the HDR path on a screen without EDR,
/// where the layer still goes PQ and can be read back.
class _ForcedEdrScreen extends HdrPlatform {
  final _runner = ChannelHdrPlatform();

  @override
  bool get mayOffer => true;

  @override
  Future<bool> supported() => _runner.supported();

  @override
  Future<HdrDisplayState> display() async =>
      _asEdr(await _runner.display());

  static HdrDisplayState _asEdr(HdrDisplayState state) =>
      HdrDisplayState(hdr: true, name: '${state.name} (taken as EDR)', headroom: state.headroom);

  @override
  Future<bool> reportsPicture() => _runner.reportsPicture();

  @override
  Future<bool> setWindowHdr(bool enabled) => _runner.setWindowHdr(enabled);

  @override
  void listen({required ValueChanged<HdrDisplayState> onDisplay, required ValueChanged<bool> onPicture}) =>
      _runner.listen(
        onDisplay: (state) => onDisplay(_asEdr(state)),
        onPicture: onPicture,
      );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  // ignore: invalid_use_of_visible_for_testing_member
  if (_env['CHUDDER_PROBE_FORCE_EDR'] == '1') DisplayHdr.debugUsePlatform(_ForcedEdrScreen());
  runApp(const LayerProbe());
}

class LayerProbe extends StatefulWidget {
  const LayerProbe({super.key});

  @override
  State<LayerProbe> createState() => _LayerProbeState();
}

class _LayerProbeState extends State<LayerProbe> with SingleTickerProviderStateMixin {
  final LibMPV player = LibMPV(mayUseLayer: true);
  late final List<String> files = (_env['CHUDDER_PROBE_FILES'] ?? '').split(';').where((f) => f.isNotEmpty).toList();
  late final int seconds = int.tryParse(_env['CHUDDER_PROBE_SECONDS'] ?? '') ?? 12;
  late final bool motion = (_env['CHUDDER_PROBE_MOTION'] ?? '1') == '1';
  late final bool windowPhase = const {'1', '2'}.contains(_env['CHUDDER_PROBE_WINDOW']);
  late final int startSeconds = int.tryParse(_env['CHUDDER_PROBE_START'] ?? '') ?? 2;
  late final bool stopBetween = _env['CHUDDER_PROBE_STOP'] == '1';
  late final bool hdrSteps = _env['CHUDDER_PROBE_HDR_STEPS'] == '1';

  /// 0: the whole area, 1: a mini player in the bottom right corner.
  late final AnimationController shrink = AnimationController(vsync: this, duration: const Duration(milliseconds: 450));
  Offset drag = Offset.zero;
  bool ready = false;
  int generation = 0;
  int fileIndex = 0;
  String label = '';

  @override
  void initState() {
    super.initState();
    shrink.addListener(() => setState(() {}));
    unawaited(_run().catchError((Object error, StackTrace stack) {
      say('error $error\n$stack');
      exit(2);
    }));
  }

  // ignore: invalid_use_of_visible_for_testing_member
  dynamic get native => player.debugNative;

  Future<String?> prop(String name) async {
    try {
      return await native.getProperty(name) as String;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, Object?>> _state(List<String> names) async => {for (final n in names) n: await prop(n)};

  static const _identity = [
    'current-vo',
    'current-gpu-context',
    'gpu-api',
    'hwdec-current',
    'video-params/hw-pixelformat',
    'video-params/colormatrix',
    'video-params/primaries',
    'video-params/gamma',
    'video-params/max-luma',
    'video-target-params/primaries',
    'video-target-params/gamma',
    'video-target-params/max-luma',
    'user-data/media-kit/renderer',
    'width',
    'height',
  ];

  static const _frames = [
    'frame-drop-count',
    'decoder-frame-drop-count',
    'vo-delayed-frame-count',
    'mistimed-frame-count',
    'estimated-vf-fps',
    'estimated-display-fps',
    'time-pos',
  ];

  Future<void> _run() async {
    say('start layer=${_env['CHUDDER_MAC_VIDEO_LAYER'] ?? 'default'} renderer=${_env['CHUDDER_MPV_RENDERER'] ?? 'gpu'} files=${files.length}');
    if (files.isEmpty) {
      say('no files');
      exit(0);
    }
    // The window to its final size first.
    await Future<void>.delayed(const Duration(seconds: 1));
    for (var i = 0; i < files.length; i++) {
      final file = files[i];
      fileIndex = i;
      label = file.split('/').last.split('?').first;
      if (stopBetween && i > 0) await player.stop();
      final t0 = _sw.elapsedMilliseconds;
      // The video widget goes up as soon as there is something to show, as
      // the player's page is there while the player starts: media_kit's
      // texture waits for it before mpv takes any property.
      var initDone = false;
      final init = player.init(VideoPlayerSettingsModel()).whenComplete(() => initDone = true);
      // ignore: invalid_use_of_visible_for_testing_member
      while (!initDone && !player.pictureInLayer && player.debugController == null) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      if (!ready) generation++;
      setState(() => ready = true);
      await init;
      final mpvLog = _env['CHUDDER_PROBE_MPV_LOG'];
      if (mpvLog != null && mpvLog.isNotEmpty) {
        await native.setProperty('log-file', mpvLog);
        await native.setProperty('msg-level', 'all=debug');
      }
      for (final option in (_env['CHUDDER_PROBE_OPTIONS'] ?? '').split(';').where((o) => o.contains('='))) {
        final split = option.indexOf('=');
        await native.setProperty(option.substring(0, split), option.substring(split + 1));
      }
      setState(() {});
      final initMs = _sw.elapsedMilliseconds - t0;
      // When mpv has started the file: LibMPV's own timing line.
      // ignore: invalid_use_of_visible_for_testing_member
      final timing = player.debugStartTiming..value = null;
      final started = Completer<String>();
      void heard() {
        final line = timing.value;
        if (line != null && !started.isCompleted) started.complete(line);
      }

      timing.addListener(heard);
      final size = (_env['CHUDDER_PROBE_SIZE'] ?? '').split('x').map(int.tryParse).toList();
      if (size.length == 2 && size[0] != null && size[1] != null) player.videoSizeHint = (size[0]!, size[1]!);
      final l0 = _sw.elapsedMilliseconds;
      await player.loadVideo(file, true, startPosition: Duration(seconds: startSeconds));
      say('loaded $label in ${_sw.elapsedMilliseconds - t0} ms (init $initMs ms), pictureInLayer=${player.pictureInLayer}');
      final line = await started.future.timeout(const Duration(seconds: 30), onTimeout: () => 'no start in 30 s');
      timing.removeListener(heard);
      say('started $label: $line; ${_sw.elapsedMilliseconds - l0} ms after loadVideo was called');
      await Future<void>.delayed(const Duration(seconds: 3));
      sayJson({'event': 'open', 'file': label, 'layer': player.pictureInLayer, ...await _state(_identity), ...await _state(_frames)});
      final rest = seconds - 3;
      if (motion) {
        // Into the mini player and back, twice, then dragged about: the
        // layer follows the hole every frame.
        for (var round = 0; round < 2; round++) {
          await shrink.forward();
          await Future<void>.delayed(const Duration(milliseconds: 800));
          for (var step = 0; step < 30; step++) {
            setState(() => drag = Offset(-8.0 * step, -4.0 * step));
            await Future<void>.delayed(const Duration(milliseconds: 16));
          }
          setState(() => drag = Offset.zero);
          await shrink.reverse();
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        sayJson({'event': 'motion', 'file': label, ...await _state(_frames)});
      }
      if (windowPhase && i == 0) await _window();
      if (hdrSteps) await _hdrSteps();
      await Future<void>.delayed(Duration(seconds: rest > 0 ? rest : 1));
      sayJson({'event': 'played', 'file': label, ...await _state(_frames)});
    }
    await player.dispose();
    say('done');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    exit(0);
  }

  static const _hdrProps = [
    'target-colorspace-hint',
    'hdr-compute-peak',
    'glsl-shaders',
    'glsl-shader-opts',
    'video-params/gamma',
    'video-target-params/gamma',
    'video-target-params/max-luma',
  ];

  String _hdrState() =>
      'display=${DisplayHdr.display.value} name=${DisplayHdr.displayName.value} '
      'available=${DisplayHdr.available.value} active=${DisplayHdr.active.value} '
      'enabled=${DisplayHdr.enabled.value} paperWhite=${DisplayHdr.paperWhiteNits.value.round()}';

  /// The HDR model's state, then every brightness step and the HDR switch
  /// off and on again, each held for seven seconds (the host reads the layer
  /// back every 5 s), with mpv's HDR options after each.
  Future<void> _hdrSteps() async {
    const hold = Duration(seconds: 7);
    final shots = _env['CHUDDER_PROBE_SHOTS'];
    var shot = 0;
    Future<void> step(String what) async {
      await Future<void>.delayed(hold);
      say('hdr $what: ${_hdrState()}');
      sayJson({'event': 'hdr', 'step': what, 'file': label, ...await _state(_hdrProps)});
      if (shots != null && shots.isNotEmpty) {
        // mpv draws the frame afresh with the options as they are now
        // (tone-mapped to 8-bit sRGB): a stalled presentation cannot hide a
        // step there.
        final path = '$shots/file${fileIndex}_${shot++}.png';
        try {
          await native.command(['screenshot-to-file', path, 'window']);
          say('hdr shot $what: $path');
        } catch (error) {
          say('hdr shot $what failed: $error');
        }
      }
    }

    await step('start');
    if (_env['CHUDDER_PROBE_HDR_PAUSED'] == '1') {
      await native.setProperty('pause', 'yes');
      say('hdr paused for the steps');
    }
    for (final nits in [300.0, 400.0, 800.0, 203.0]) {
      DisplayHdr.paperWhiteNits.value = nits;
      await step('paper white $nits');
    }
    DisplayHdr.enabled.value = false;
    await step('switched off');
    DisplayHdr.enabled.value = true;
    await step('switched on');
  }

  /// The window resized and moved a step a frame, then full screen and back:
  /// the layer has to stay under the hole throughout.
  Future<void> _window() async {
    await windowManager.ensureInitialized();
    final start = await windowManager.getBounds();
    say('window from $start');
    if (_env['CHUDDER_PROBE_WINDOW'] == '2') await native.setProperty('pause', 'yes');
    for (var step = 1; step <= 30; step++) {
      await windowManager.setBounds(Rect.fromLTWH(
        start.left + 6.0 * step,
        start.top + 3.0 * step,
        start.width + 12.0 * step,
        start.height + 6.0 * step,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 16));
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
    sayJson({'event': 'resized', 'bounds': '${await windowManager.getBounds()}', ...await _state(_frames)});
    await windowManager.setBounds(start);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await windowManager.setFullScreen(true);
    await Future<void>.delayed(const Duration(seconds: 6));
    sayJson({'event': 'fullscreen', 'bounds': '${await windowManager.getBounds()}', ...await _state(_frames)});
    await windowManager.setFullScreen(false);
    await Future<void>.delayed(const Duration(seconds: 3));
    sayJson({'event': 'windowed', 'bounds': '${await windowManager.getBounds()}', ...await _state(_frames)});
  }

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(color: Colors.white, fontSize: 16);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: const Color(0xFF1E1E2A),
        body: LayoutBuilder(builder: (context, constraints) {
          final full = Offset.zero & constraints.biggest;
          final mini = Rect.fromLTWH(
            full.width * 0.62,
            full.height * 0.62,
            full.width * 0.34,
            full.height * 0.34,
          );
          final box = Rect.lerp(full, mini, Curves.easeInOut.transform(shrink.value))!.shift(drag);
          return Stack(children: [
            Positioned.fromRect(
              rect: box,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12 * shrink.value),
                child: ColoredBox(
                  color: Colors.black,
                  child: ready
                      ? (player.videoWidget(ValueKey('probe$generation'), BoxFit.contain) ?? const SizedBox.shrink())
                      : const SizedBox.shrink(),
                ),
              ),
            ),
            // App UI over the picture, as the player's controls are.
            Positioned(
              left: 16,
              top: 16,
              child: Container(
                padding: const EdgeInsets.all(8),
                color: const Color(0xAA000000),
                child: Text('${player.pictureInLayer ? 'layer' : 'texture'} | $label', style: style),
              ),
            ),
          ]);
        }),
      ),
    );
  }
}
