import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:logging/logging.dart';

final _log = Logger('VideoSurface');

/// The picture in an Android SurfaceView under the app, rather than in a
/// texture the app draws (VideoSurfaceHost on the Android side).
///
/// Through the texture, Flutter picks each frame up on its own next frame:
/// its timing is lost - a 24 fps film on a Chromecast HD broke its 2-3
/// pulldown every other frame, where ExoPlayer's SurfaceView did not once -
/// and so is its colour space, so HDR played as SDR. A SurfaceView is a layer
/// the system composes straight to the screen.
///
/// The app is see-through for it, from the start after the setting is
/// switched on; where the picture goes, the app draws a hole ([VideoHole]).
class AndroidVideoSurface {
  AndroidVideoSurface._();

  static const _channel = MethodChannel('uk.jentejan.chudder/video_surface');

  static bool? _active;

  /// Whether the app is see-through now, so a picture can go under it.
  static Future<bool> active() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    return _active ??= await _channel.invokeMethod<bool>('active').catchError((_) => false) ?? false;
  }

  /// Whether it is asked for from the next start.
  static Future<bool> enabled() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    return await _channel.invokeMethod<bool>('enabled').catchError((_) => false) ?? false;
  }

  /// Takes effect from the app's next start.
  static Future<void> setEnabled(bool enabled) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    await _channel.invokeMethod<bool>('setEnabled', enabled);
  }

  static _Owner? _owner;

  /// Puts the surface under the app for [owner], which hears when it is
  /// there ([onCreated] with the handle mpv takes as `wid`, and its size) and
  /// when it is going ([onDestroyed], which must take mpv off it before it
  /// returns).
  static Future<void> attach({
    required Object owner,
    required Future<void> Function(int wid, int width, int height) onCreated,
    required Future<void> Function(int width, int height) onChanged,
    required Future<void> Function() onDestroyed,
  }) async {
    _owner = _Owner(owner, onCreated, onChanged, onDestroyed);
    _channel.setMethodCallHandler(_handle);
    await _channel.invokeMethod<bool>('attach');
  }

  /// Whether [owner] has the surface now.
  static bool attachedTo(Object owner) => identical(_owner?.owner, owner);

  static Future<void> detach(Object owner) async {
    final current = _owner;
    if (current == null || !identical(current.owner, owner)) return;
    // mpv off the surface first: the system's own notice that it is going
    // comes after the view is gone, and would find no one to tell.
    try {
      await current.onDestroyed();
    } catch (error) {
      _log.warning('detach: $error');
    }
    _owner = null;
    _lastRect = null;
    await _channel.invokeMethod<bool>('detach');
  }

  static Future<dynamic> _handle(MethodCall call) async {
    final owner = _owner;
    if (owner == null) return null;
    try {
      switch (call.method) {
        case 'surfaceCreated':
          final args = call.arguments as List;
          await owner.onCreated(args[0] as int, args[1] as int, args[2] as int);
        case 'surfaceChanged':
          final args = call.arguments as List;
          await owner.onChanged(args[1] as int, args[2] as int);
        case 'surfaceDestroyed':
          await owner.onDestroyed();
      }
    } catch (error) {
      _log.warning('${call.method}: $error');
    }
    return true;
  }

  static Rect? _lastRect;

  /// Where the picture goes, in physical pixels of the screen.
  static void layout(Rect rect) {
    if (_owner == null || rect == _lastRect) return;
    _lastRect = rect;
    unawaited(_channel.invokeMethod<bool>('layout', [
      rect.left.round(),
      rect.top.round(),
      rect.width.round(),
      rect.height.round(),
    ]).catchError((_) => false));
  }
}

class _Owner {
  _Owner(this.owner, this.onCreated, this.onChanged, this.onDestroyed);
  final Object owner;
  final Future<void> Function(int wid, int width, int height) onCreated;
  final Future<void> Function(int width, int height) onChanged;
  final Future<void> Function() onDestroyed;
}

/// Where the picture is: nothing drawn here, so the surface under the app
/// shows through, and the surface moved to the part of this box [fit] puts a
/// picture of [videoSize] in.
///
/// The surface's own content is stretched to the surface, so the surface is
/// given the picture's shape rather than the box's.
class VideoHole extends StatefulWidget {
  const VideoHole({required this.videoSize, required this.fit, super.key});

  final ValueListenable<Size?> videoSize;
  final BoxFit fit;

  @override
  State<VideoHole> createState() => _VideoHoleState();
}

class _VideoHoleState extends State<VideoHole> {
  @override
  void initState() {
    super.initState();
    widget.videoSize.addListener(_schedule);
  }

  @override
  void didUpdateWidget(VideoHole oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.videoSize, widget.videoSize)) {
      oldWidget.videoSize.removeListener(_schedule);
      widget.videoSize.addListener(_schedule);
    }
  }

  @override
  void dispose() {
    widget.videoSize.removeListener(_schedule);
    super.dispose();
  }

  bool _scheduled = false;

  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      _place();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _place() {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return;
    final ratio = View.of(context).devicePixelRatio;
    // Fitted in the box's own space, then taken through every transform above
    // it: a television scales the whole app up (MediaQueryScaler), and the
    // box's own size knows nothing of that.
    final area = Offset.zero & box.size;
    final video = widget.videoSize.value;
    var local = area;
    if (video != null && !video.isEmpty) {
      final fitted = applyBoxFit(widget.fit, video, area.size);
      local = Alignment.center.inscribe(fitted.destination, area);
    }
    final rect = MatrixUtils.transformRect(box.getTransformTo(null), local);
    AndroidVideoSurface.layout(Rect.fromLTRB(
      rect.left * ratio,
      rect.top * ratio,
      rect.right * ratio,
      rect.bottom * ratio,
    ));
  }

  @override
  Widget build(BuildContext context) {
    // Every frame this is laid out in may have moved it - a flight, a pull,
    // the window into the mini player - so it is measured after each.
    _schedule();
    return const SizedBox.expand();
  }
}
