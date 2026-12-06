import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Marks where the player's picture is: the box around the video widget,
/// and the part of it a [videoSize] picture takes at [fit].
///
/// Subtitles drawn by the app as pictures (PGS) are placed on the picture
/// itself, not on the screen: a disc puts a line at a spot of the frame, and
/// where the frame is depends on the fit, a letterbox, the upright band on a
/// phone, a flight out of the floating window. The video widget knows; this
/// tells [VideoPictureAreas], which the subtitles ask while they paint.
class VideoPictureArea extends SingleChildRenderObjectWidget {
  const VideoPictureArea({required this.videoSize, required this.fit, super.child, super.key});

  /// The picture's size, pixel shape and all; null while it is unknown, and
  /// then the whole box is taken as the picture.
  final Size? videoSize;
  final BoxFit fit;

  @override
  RenderVideoPictureArea createRenderObject(BuildContext context) =>
      RenderVideoPictureArea(videoSize: videoSize, fit: fit);

  @override
  void updateRenderObject(BuildContext context, RenderVideoPictureArea renderObject) {
    renderObject
      ..videoSize = videoSize
      ..fit = fit;
  }
}

class RenderVideoPictureArea extends RenderProxyBox {
  RenderVideoPictureArea({Size? videoSize, required BoxFit fit}) : _videoSize = videoSize, _fit = fit;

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

  /// Where the picture is inside this box.
  Rect get pictureRect {
    final box = Offset.zero & size;
    final video = _videoSize;
    if (video == null || video.isEmpty || box.isEmpty) return box;
    final fitted = applyBoxFit(_fit, video, box.size).destination;
    return Alignment.center.inscribe(fitted, box);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    VideoPictureAreas._painted(this);
  }

  @override
  void detach() {
    VideoPictureAreas._gone(this);
    super.detach();
  }
}

/// The picture last painted: the one on screen. There is one at a time - the
/// player, or the picture-in-picture window's video.
abstract final class VideoPictureAreas {
  static RenderVideoPictureArea? _current;
  static Rect? _lastGlobal;
  static bool _notifyScheduled = false;

  static final _Changes _changes = _Changes();

  /// Fires, after the frame, when the picture has moved or changed size.
  static Listenable get changes => _changes;

  /// Where the picture is, in [target]'s coordinates; null when no picture is
  /// on screen.
  static Rect? rectIn(RenderBox target) {
    final picture = _current;
    if (picture == null || !picture.attached || !picture.hasSize || !target.attached) return null;
    final toScreen = picture.getTransformTo(null);
    final fromScreen = Matrix4.tryInvert(target.getTransformTo(null));
    if (fromScreen == null) return null;
    return MatrixUtils.transformRect(fromScreen.multiplied(toScreen), picture.pictureRect);
  }

  static void _painted(RenderVideoPictureArea area) {
    _current = area;
    final global = MatrixUtils.transformRect(area.getTransformTo(null), area.pictureRect);
    if (global == _lastGlobal) return;
    _lastGlobal = global;
    _scheduleNotify();
  }

  static void _gone(RenderVideoPictureArea area) {
    if (!identical(_current, area)) return;
    _current = null;
    _lastGlobal = null;
    _scheduleNotify();
  }

  /// Not while painting: what listens repaints, and can't be told to then.
  static void _scheduleNotify() {
    if (_notifyScheduled) return;
    _notifyScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _notifyScheduled = false;
      _changes.fire();
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  @visibleForTesting
  static void reset() {
    _current = null;
    _lastGlobal = null;
  }
}

class _Changes extends ChangeNotifier {
  void fire() => notifyListeners();
}
