import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:logging/logging.dart';

final _log = Logger('VideoSurface');

/// Kept in cast_log.txt, which the VideoSurface logger is not.
final _playbackLog = Logger('Playback');

/// The picture in a layer of its own under the app, rather than in a texture
/// the app draws: the platform's host (VideoSurfaceHost on Android,
/// VideoLayerHost on macOS) owns the layer, Dart says where it goes.
///
/// Through the texture, Flutter picks each frame up on its own next frame:
/// its timing is lost - a 24 fps film on a Chromecast HD broke its 2-3
/// pulldown every other frame, where ExoPlayer's SurfaceView did not once -
/// and so is its colour space, so HDR played as SDR. A layer is composed by
/// the system straight to the screen: on Android a SurfaceControl layer, on
/// macOS a CAMetalLayer that shows HDR as EDR.
///
/// The app is see-through for it, from the start after the setting is
/// switched on. mpv draws into the layer for the whole session, and wherever
/// the app shows the picture - full screen, the floating window, the mini
/// player, picture-in-picture, the flights between them - it draws a hole
/// (VideoHole) and the layer is moved under it, frame by frame.
///
/// The same channel contract on every platform: `active`, `followsMoves`,
/// `attach` (answered with `surfaceCreated` and the handle mpv takes as
/// `wid`), `layout`, `hide`, `detach`, and from the host `surfaceChanged` and
/// `surfaceDestroyed`.
class VideoSurface {
  VideoSurface._();

  static const _channel = MethodChannel('uk.jentejan.chudder/video_surface');

  /// Where the layer can be had at all: Android (a television, a phone or a
  /// tablet) and macOS.
  static bool get available =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.macOS);

  static bool? _active;

  /// Whether the app is see-through now, so a picture can go under it.
  static Future<bool> active() async {
    if (!available || gaveUp.value) return false;
    return _active ??= await _channel.invokeMethod<bool>('active').catchError((_) => false) ?? false;
  }

  /// mpv could not draw into the layer on this machine: the picture stays in
  /// the app's own texture until the app is started again.
  static void giveUp() => gaveUp.value = true;
  static final gaveUp = ValueNotifier(false);

  static bool? _followsMoves;

  /// Whether the layer can be moved and scaled with the picture as it goes
  /// (Android 10 and up, and macOS). Before that only a television, whose
  /// picture never moves, has one.
  static Future<bool> followsMoves() async {
    if (!available) return false;
    return _followsMoves ??= await _channel.invokeMethod<bool>('followsMoves').catchError((_) => false) ?? false;
  }

  /// [followsMoves] as last heard, for what is decided during a frame.
  static bool get movesWithPicture => _followsMoves ?? false;

  /// Whether the layer can be made an HDR surface for mpv to draw into: a
  /// phone or tablet whose screen shows HDR10 and whose graphics driver makes
  /// such surfaces. macOS has its own way (ChannelHdrPlatform).
  static Future<bool> takesHdr() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    return await _channel.invokeMethod<bool>('takesHdr').catchError((_) => false) ?? false;
  }

  /// The size the film being opened is expected to have (the server's word
  /// for it), until mpv reports its own: what the layer's buffer is made for
  /// before then (see layerBufferSize). Null when nothing is known. The
  /// server gives the stored size: an anamorphic film is made at the wrong
  /// shape and changed once mpv knows, as before.
  static Size? expectedVideoSize;

  static _Owner? _owner;

  /// Whether mpv has a picture in the layer now: a hole over nothing shows
  /// whatever is under the app, so holes are black until then.
  static final ValueNotifier<bool> drawing = ValueNotifier(false);

  /// Puts the surface under the app for [owner], which hears when it is
  /// there ([onCreated] with the handle mpv takes as `wid`, and its size),
  /// when the size it draws at changes ([onChanged]) and when it is going
  /// ([onDestroyed], which must take mpv off it before it returns).
  static Future<void> attach({
    required Object owner,
    required Future<void> Function(int wid, int width, int height) onCreated,
    required Future<void> Function(int width, int height) onChanged,
    required Future<void> Function() onDestroyed,
  }) async {
    _owner = _Owner(owner, onCreated, onChanged, onDestroyed);
    _placed = null;
    _hidden = false;
    _channel.setMethodCallHandler(_handle);
    final follows = await _channel.invokeMethod<bool>('attach');
    if (follows != null) _followsMoves = follows;
  }

  /// Whether [owner] has the surface now.
  static bool attachedTo(Object owner) => identical(_owner?.owner, owner);

  /// Whether anyone has the surface now.
  static bool get attached => _owner != null;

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
    drawing.value = false;
    _placed = null;
    _confirmed = null;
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

  static ({Rect rect, Size buffer, double ratio})? _placed;
  static Rect? _confirmed;
  static bool _hidden = false;

  /// Puts the picture at [rect], in physical pixels of the window, drawn at
  /// [buffer] (see layerBufferSize). Sent only when it has changed; nothing
  /// while no one has the surface.
  ///
  /// [ratio] is the device pixel ratio [rect] was measured at, sent along so
  /// the host turns it back into its own units with the same one. The host's
  /// own idea of the screen's scale can differ from the app's for a while: on
  /// macOS a window moved to a screen of another scale keeps its old ratio in
  /// Flutter until the next resize, and the picture was put at half or
  /// double its size.
  static void place(Rect rect, Size buffer, {double ratio = 1}) {
    if (_owner == null) return;
    final placement = (rect: rect, buffer: buffer, ratio: ratio);
    if (placement == _placed && !_hidden) return;
    if (buffer != _placed?.buffer) {
      // Once per film shape, not per move: the size mpv draws at, for a
      // picture that looks wrong in a log sent in.
      _playbackLog.info('Video layer drawn at ${buffer.width.round()}x${buffer.height.round()}, '
          'placed at $rect');
    }
    _placed = placement;
    _hidden = false;
    _channel
        .invokeMethod<bool>('layout', [
          rect.left.round(),
          rect.top.round(),
          rect.width.round(),
          rect.height.round(),
          buffer.width.round(),
          buffer.height.round(),
          ratio,
        ])
        .then((_) {
          if (_placed?.rect == rect) _confirmed = rect;
        })
        .catchError((_) {});
  }

  /// Whether the surface has said it is at [rect].
  static bool isAt(Rect rect) => _confirmed == rect;

  /// No picture on screen anywhere: the layer out of sight until there is.
  static void hide() {
    if (_owner == null || _hidden) return;
    _hidden = true;
    _channel.invokeMethod<bool>('hide').catchError((_) => false);
  }

  /// The film's frame rate for the surface, 0 for none: kept for every
  /// surface made from now on (see VideoSurfaceHost.applyFrameRate).
  static Future<void> setFrameRate(double fps) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    await _channel.invokeMethod<bool>('frameRate', fps).catchError((_) => false);
  }

  @visibleForTesting
  static void debugReset() {
    _owner = null;
    _active = null;
    gaveUp.value = false;
    _followsMoves = null;
    _placed = null;
    _confirmed = null;
    _hidden = false;
    expectedVideoSize = null;
    drawing.value = false;
  }
}

/// The size mpv draws the layer's picture at: a picture of [video]'s shape
/// as large as it can be on a [display] turned on its side - the size the
/// full-screen player shows it at - in even pixels. The layer is scaled from
/// it to wherever the picture is, so this changes only with the film's shape,
/// never as the picture moves or shrinks: mpv draws on undisturbed.
///
/// Empty while the screen's size is not known: the layer then keeps the one
/// it has, the screen's own. It was 2 by 2, stretched over the picture.
Size layerBufferSize(Size? video, Size display) {
  // -1 by -1 is not empty to longestSide, which takes the sides' lengths.
  if (display.isEmpty) return Size.zero;
  final landscape = Size(
    display.longestSide.roundToDouble(),
    display.shortestSide.roundToDouble(),
  );
  if (landscape.isEmpty) return Size.zero;
  if (video == null || video.isEmpty) return landscape;
  final scale = math.min(landscape.width / video.width, landscape.height / video.height);
  double even(double value) => math.max(2.0, (value / 2).round() * 2.0);
  return Size(even(video.width * scale), even(video.height * scale));
}

class _Owner {
  _Owner(this.owner, this.onCreated, this.onChanged, this.onDestroyed);
  final Object owner;
  final Future<void> Function(int wid, int width, int height) onCreated;
  final Future<void> Function(int width, int height) onChanged;
  final Future<void> Function() onDestroyed;
}
