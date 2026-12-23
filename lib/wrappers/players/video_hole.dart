import 'dart:math' as math;
import 'dart:ui' show FlutterView;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'package:chudder/wrappers/players/video_surface.dart';

/// Where the picture is, while it is in its own layer under the app (see
/// VideoSurface): the app draws nothing there - it clears what was
/// drawn under it, the page behind a flight or the black of a window - so
/// the layer shows through, and the layer is moved to the part of this box
/// [fit] puts a picture of [videoSize] in.
///
/// One model for every place the picture shows - the full-screen player and
/// its upright band, the floating window, the mini player's thumbnail,
/// picture-in-picture and the flights between them - so going from one to
/// the next only moves the layer: mpv draws on as it was, with no new output
/// and no black moment.
///
/// Rounded corners come from whatever clips the hole: the clear is cut to
/// the clip like any other paint, and the app's own pixels outside it stay
/// over the layer's square corners.
///
/// Where several holes are on screen at once - a window under the
/// picture-in-picture view, a flight starting from the window it leaves -
/// the layer goes to the one on top. The others show black.
///
/// A hole must not sit under an Opacity, a ColorFiltered, a ShaderMask or a
/// BackdropFilter: those paint into a layer of their own, and the clear would
/// cut through that layer only, showing what is behind the app's opacity
/// instead of the picture. A fade of the picture is handed down with
/// [PictureOpacity], and the dim of the chrome above a dialog's barrier is
/// laid over it (ModalDimmed.coveredInside); a hole that finds itself in such
/// a layer all the same goes black, which fades or dims with the rest.
class VideoHole extends StatefulWidget {
  const VideoHole({required this.videoSize, required this.fit, super.key});

  final ValueListenable<Size?> videoSize;
  final BoxFit fit;

  @override
  State<VideoHole> createState() => _VideoHoleState();
}

class _VideoHoleState extends State<VideoHole> {
  /// The animation of the route this is on, followed for its flights where
  /// the layer cannot keep up with them (see VideoSurface.followsMoves).
  Animation<double>? _routeAnimation;

  Orientation? _orientation;

  /// Times the screen has turned under this hole.
  int _turns = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animation = ModalRoute.of(context)?.animation;
    if (animation == _routeAnimation) return;
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    _routeAnimation = animation;
    animation?.addStatusListener(_onRouteStatus);
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    super.dispose();
  }

  void _onRouteStatus(AnimationStatus status) {
    if (mounted && !VideoSurface.movesWithPicture) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    // A turn of the screen moves the picture in one jump, or in the band's
    // animation on a phone held upright: covered until it is still.
    final orientation = MediaQuery.maybeOrientationOf(context);
    if (_orientation != null && orientation != _orientation) _turns++;
    _orientation = orientation;
    final animation = _routeAnimation;
    final flying =
        !VideoSurface.movesWithPicture &&
        animation != null &&
        !animation.isCompleted;
    final view = View.of(context);
    // Built again when the ratio changes - the window moved to a screen of
    // another scale - so the layer is placed in the new pixels at once. The
    // view's own ratio, not the MediaQuery's: a scaled MediaQuery (lean-back
    // mode's MediaQueryScaler) has its ratio multiplied, while the hole's
    // transform already holds that scale.
    MediaQuery.maybeDevicePixelRatioOf(context);
    // And with the window, whose size mpv draws at on a Mac (see [screenSize]).
    if (defaultTargetPlatform == TargetPlatform.macOS) MediaQuery.maybeSizeOf(context);
    final ratio = view.devicePixelRatio;
    final opacity = PictureFade.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.videoSize,
        VideoSurface.drawing,
      ]),
      builder: (context, _) => _Hole(
        videoSize: widget.videoSize.value,
        fit: widget.fit,
        opacity: opacity,
        drawing: VideoSurface.drawing.value,
        turns: _turns,
        flying: flying,
        devicePixelRatio: ratio,
        display: screenSize(view),
      ),
    );
  }
}

/// The screen's size in physical pixels, for the size mpv draws at (see
/// layerBufferSize): the display's, or the window's where the display has
/// no size. An engine made without an activity - audio_service's - knows
/// the display only after the first turn of the screen, and until then has
/// it at -1 by -1: the layer was drawn at 2 by 2 pixels and stretched over
/// the picture, a few soft blobs of the film's colours.
///
/// On a Mac the window's, as the picture gets no larger than that: drawn at
/// the screen's size in a small window, the graphics card worked for nothing.
@visibleForTesting
Size screenSize(FlutterView view) {
  if (defaultTargetPlatform == TargetPlatform.macOS && !view.physicalSize.isEmpty) return view.physicalSize;
  final display = view.display.size;
  return display.isEmpty ? view.physicalSize : display;
}

/// How faded the picture under it is, for a [VideoHole]: handed down rather
/// than painted with an Opacity, which would keep the hole from reaching the
/// layer (see [PictureOpacity]).
class PictureFade extends InheritedWidget {
  const PictureFade({required this.opacity, required super.child, super.key});

  final double opacity;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PictureFade>()?.opacity ?? 1;

  @override
  bool updateShouldNotify(PictureFade oldWidget) =>
      oldWidget.opacity != opacity;
}

/// The picture at [opacity]: an Opacity for a picture the app draws, and for
/// one in the layer ([inLayer]) a hole that clears only that much of what is
/// under it - the layer and the page then show through it in proportion, a
/// true crossfade, which no opacity over the hole could give.
class PictureOpacity extends StatelessWidget {
  const PictureOpacity({
    required this.opacity,
    required this.inLayer,
    required this.child,
    super.key,
  });

  final double opacity;
  final bool inLayer;
  final Widget child;

  @override
  Widget build(BuildContext context) => inLayer
      ? PictureFade(opacity: opacity, child: child)
      : Opacity(opacity: opacity, child: child);
}

class _Hole extends LeafRenderObjectWidget {
  const _Hole({
    required this.videoSize,
    required this.fit,
    required this.opacity,
    required this.drawing,
    required this.turns,
    required this.flying,
    required this.devicePixelRatio,
    required this.display,
  });

  final Size? videoSize;
  final BoxFit fit;
  final double opacity;
  final bool drawing;
  final int turns;
  final bool flying;
  final double devicePixelRatio;
  final Size display;

  @override
  RenderVideoHole createRenderObject(BuildContext context) => RenderVideoHole(
    videoSize: videoSize,
    fit: fit,
    opacity: opacity,
    drawing: drawing,
    turns: turns,
    flying: flying,
    devicePixelRatio: devicePixelRatio,
    display: display,
  );

  @override
  void updateRenderObject(BuildContext context, RenderVideoHole renderObject) {
    renderObject
      ..videoSize = videoSize
      ..fit = fit
      ..opacity = opacity
      ..drawing = drawing
      ..turns = turns
      ..flying = flying
      ..devicePixelRatio = devicePixelRatio
      ..display = display;
  }
}

/// The box of a [VideoHole].
///
/// A repaint boundary of its own, so whether it is on screen can be read off
/// its layer: a hole inside a hidden Visibility, an Offstage route or a
/// faded-out Opacity is not painted, and its layer is not in the tree.
@visibleForTesting
class RenderVideoHole extends RenderBox {
  RenderVideoHole({
    required Size? videoSize,
    required BoxFit fit,
    required double opacity,
    required bool drawing,
    required int turns,
    required bool flying,
    required this.devicePixelRatio,
    required this.display,
  }) : _videoSize = videoSize,
       _fit = fit,
       _opacity = opacity,
       _drawing = drawing,
       _turns = turns,
       _flying = flying,
       // Where the layer cannot follow a move, it has to be seen arriving.
       _settling = !VideoSurface.movesWithPicture;

  Size? _videoSize;
  set videoSize(Size? value) {
    if (value == _videoSize) return;
    _videoSize = value;
    markNeedsPaint();
  }

  BoxFit _fit;
  set fit(BoxFit value) {
    if (value == _fit) return;
    _fit = value;
    markNeedsPaint();
  }

  double _opacity;
  set opacity(double value) {
    if (value == _opacity) return;
    _opacity = value;
    markNeedsPaint();
  }

  bool _drawing;
  set drawing(bool value) {
    if (value == _drawing) return;
    _drawing = value;
    markNeedsPaint();
  }

  int _turns;
  set turns(int value) {
    if (value == _turns) return;
    _turns = value;
    _settle();
  }

  bool _flying;
  set flying(bool value) {
    if (value == _flying) return;
    // Landed: the surface has to be seen to have arrived before it shows.
    if (_flying) _settle();
    _flying = value;
    markNeedsPaint();
  }

  /// The view's, for the layer's place in physical pixels.
  double devicePixelRatio;

  /// The screen's size, for the size mpv draws at (see layerBufferSize).
  Size display;

  /// Black until the surface has been where the picture is for two frames
  /// running: after a turn of the screen, and wherever the layer only moves
  /// a frame or two behind (see VideoSurface.followsMoves).
  bool _settling;
  int _stillFrames = 0;
  Rect? _lastPlaced;

  /// Inside an opacity that is fading: see [VideoHole].
  bool _faded = false;

  void _settle() {
    _settling = true;
    _stillFrames = 0;
    markNeedsPaint();
    VideoHoles._watch();
  }

  /// Whether there is a picture in the layer to show: mpv draws there, and
  /// the picture's size is known. Until then nothing is painted at all, as a
  /// texture with no frame yet shows nothing, and what the player puts under
  /// the picture while it opens - the artwork, the spinner - shows.
  bool get open => _drawing && _videoSize != null && !_videoSize!.isEmpty;

  /// Black rather than a hole: the surface still on its way, or a fade the
  /// hole cannot reach through.
  bool get covered => open && (_settling || _flying || _faded);

  /// Whether it is waiting to see the surface arrive, and needs frames for
  /// it: not while there is no surface to arrive, or nothing to show.
  bool get _waiting => _settling && open && VideoSurface.attached;

  @override
  bool get isRepaintBoundary => true;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  bool hitTestSelf(Offset position) => false;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    VideoHoles._add(this);
  }

  @override
  void detach() {
    VideoHoles._remove(this);
    super.detach();
  }

  /// Where this was painted in the frame's layers (see VideoHoles._pathOf).
  List<int> get _paintPath => VideoHoles._pathOf(layer!);

  /// Whether this was painted into the frame on screen.
  bool get _onScreen => attached && hasSize && (layer?.attached ?? false);

  /// The picture's rect in this box: where [fit] puts it, past the box's
  /// edges for a fit that crops.
  Rect pictureRect() {
    final area = Offset.zero & size;
    final video = _videoSize;
    if (video == null || video.isEmpty) return area;
    final fitted = applyBoxFit(_fit, video, area.size);
    return Alignment.center.inscribe(fitted.destination, area);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas;
    if (!open) return;
    if (covered) {
      canvas.drawRect(offset & size, Paint()..color = const Color(0xFF000000));
      return;
    }
    if (_opacity <= 0) return;
    final hole = pictureRect().intersect(Offset.zero & size);
    if (hole.isEmpty) return;
    // Destination-out rather than clear: an edge cut by an anti-aliased clip
    // is cleared as far as it is covered, and a fade clears that much.
    canvas.drawRect(
      hole.shift(offset),
      Paint()
        ..blendMode = BlendMode.dstOut
        ..color = Color.fromRGBO(0, 0, 0, _opacity.clamp(0.0, 1.0)),
    );
  }

  /// Moves the layer here: run after each frame while this is the hole on
  /// top. Measured every frame, not only when painted: a window being
  /// dragged moves its layer without painting it again.
  void _place() {
    final faded = _inFade();
    if (faded != _faded) {
      _faded = faded;
      markNeedsPaint();
    }
    final ratio = devicePixelRatio;
    final rect = MatrixUtils.transformRect(getTransformTo(null), pictureRect());
    final physical = Rect.fromLTRB(
      (rect.left * ratio).roundToDouble(),
      (rect.top * ratio).roundToDouble(),
      (rect.right * ratio).roundToDouble(),
      (rect.bottom * ratio).roundToDouble(),
    );
    VideoSurface.place(physical, layerBufferSize(_videoSize ?? VideoSurface.expectedVideoSize, display), ratio: ratio);
    if (!_settling) {
      _lastPlaced = physical;
      return;
    }
    if (physical != _lastPlaced || _flying) {
      _stillFrames = 0;
    } else if (VideoSurface.isAt(physical) && ++_stillFrames >= 2) {
      _settling = false;
      markNeedsPaint();
    }
    _lastPlaced = physical;
  }

  /// Whether an ancestor fades this hole with an opacity layer of its own,
  /// or draws it apart in some other layer that is laid on the screen
  /// afterwards: a colour filter - the dim of the floating window over a
  /// dialog, which made it see-through - a shader mask or an image filter.
  bool _inFade() {
    for (var node = parent; node != null; node = node.parent) {
      if (node is RenderOpacity && node.opacity < 1) return true;
      if (node is RenderAnimatedOpacity && node.opacity.value < 1) return true;
    }
    for (Layer? node = layer?.parent; node != null; node = node.parent) {
      if (node is OpacityLayer && (node.alpha ?? 255) < 255) return true;
      if (node is ColorFilterLayer ||
          node is ShaderMaskLayer ||
          node is ImageFilterLayer ||
          node is BackdropFilterLayer) {
        return true;
      }
    }
    return false;
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<Size?>('videoSize', _videoSize));
    properties.add(FlagProperty('open', value: open, ifTrue: 'open'));
    properties.add(FlagProperty('covered', value: covered, ifTrue: 'covered'));
  }
}

/// The holes in the tree, and which of them the layer is under.
abstract final class VideoHoles {
  static final Set<RenderVideoHole> _all = {};
  static RenderVideoHole? _owner;
  static bool _scheduled = false;

  /// The hole the layer is under now, for tests.
  @visibleForTesting
  static RenderVideoHole? get owner => _owner;

  @visibleForTesting
  static void debugReset() {
    _all.clear();
    _owner = null;
    _scheduled = false;
  }

  static void _add(RenderVideoHole hole) {
    _all.add(hole);
    _watch();
  }

  static void _remove(RenderVideoHole hole) {
    _all.remove(hole);
    if (identical(_owner, hole)) _owner = null;
    _watch();
  }

  /// Measured after every frame while there are holes, and once more after
  /// the last has gone to put the layer out of sight.
  static void _watch() {
    if (_scheduled) return;
    _scheduled = true;
    SchedulerBinding.instance.addPostFrameCallback(_afterFrame);
    SchedulerBinding.instance.scheduleFrame();
  }

  static void _afterFrame(Duration _) {
    _scheduled = false;
    final owner = _topmost();
    _owner = owner;
    if (owner == null) {
      VideoSurface.hide();
    } else {
      owner._place();
    }
    if (_all.isEmpty) return;
    // Asks for no frames itself unless a hole waits to see the surface
    // arrive: nothing else may be drawing then.
    _scheduled = true;
    SchedulerBinding.instance.addPostFrameCallback(_afterFrame);
    if (owner != null && owner._waiting) {
      SchedulerBinding.instance.scheduleFrame();
    }
  }

  /// The hole painted last - the one on top - of those on screen, by where
  /// their layers sit in the frame's layer tree.
  static RenderVideoHole? _topmost() {
    RenderVideoHole? top;
    List<int>? topPath;
    for (final hole in _all) {
      if (!hole._onScreen) continue;
      final path = hole._paintPath;
      if (topPath == null || _compare(path, topPath) > 0) {
        top = hole;
        topPath = path;
      }
    }
    return top;
  }

  /// Where [layer] is in paint order: its index among its siblings at each
  /// level, from the root down.
  static List<int> _pathOf(Layer layer) {
    final path = <int>[];
    for (
      Layer? node = layer;
      node != null && node.parent != null;
      node = node.parent
    ) {
      var index = 0;
      for (
        var sibling = node.previousSibling;
        sibling != null;
        sibling = sibling.previousSibling
      ) {
        index++;
      }
      path.add(index);
    }
    return path.reversed.toList();
  }

  static int _compare(List<int> a, List<int> b) {
    for (var i = 0; i < math.min(a.length, b.length); i++) {
      if (a[i] != b[i]) return a[i] - b[i];
    }
    return a.length - b.length;
  }
}
