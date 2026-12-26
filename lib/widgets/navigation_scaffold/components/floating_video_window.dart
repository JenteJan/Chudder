import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:window_manager/window_manager.dart';

import 'package:chudder/providers/every_copy.dart';
import 'package:chudder/screens/video_player/components/picture_with_subtitles.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/sleep_timer_provider.dart';
import 'package:chudder/providers/playback_loading_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/minimized_video_surfaces.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/playback_play_button.dart';
import 'package:chudder/screens/video_player/components/portrait_player_layout.dart';
import 'package:chudder/screens/video_player/components/video_volume_slider.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/duration_extensions.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/layout_hold.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/fade_and_drop.dart';
import 'package:chudder/widgets/navigation_scaffold/components/shared/full_screen_player_launcher.dart';
import 'package:chudder/widgets/navigation_scaffold/components/phone_bottom_bars.dart';
import 'package:chudder/widgets/navigation_scaffold/components/shared/player_bar_shared.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/minimized_segment_skip.dart';
import 'package:chudder/widgets/shared/modal_dim.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';

/// Where the window sits: the corner of the free area it is nearest, and how
/// far in from that corner. A top-left in pixels stayed put when the app
/// window shrank or grew around it, and the window ended up stranded over
/// the middle of a page; held to its corner, it goes along with it.
@immutable
class FloatingWindowAnchor {
  const FloatingWindowAnchor({this.corner = Alignment.bottomRight, this.inset = Offset.zero});

  /// One of the four corners: x and y are each -1 or 1.
  final Alignment corner;

  /// How far the window stands in from [corner], along each axis, in logical
  /// pixels. Zero is snug in the corner.
  final Offset inset;

  /// The window's top-left for [bounds], the rect its top-left may be in.
  Offset resolve(Rect bounds) {
    final x = corner.x < 0 ? bounds.left + inset.dx : bounds.right - inset.dx;
    final y = corner.y < 0 ? bounds.top + inset.dy : bounds.bottom - inset.dy;
    return Offset(x.clamp(bounds.left, bounds.right), y.clamp(bounds.top, bounds.bottom));
  }

  /// The anchor for a window whose top-left is at [topLeft] in [bounds]: the
  /// nearer side on each axis.
  factory FloatingWindowAnchor.nearest(Offset topLeft, Rect bounds) {
    final fromLeft = topLeft.dx - bounds.left;
    final fromRight = bounds.right - topLeft.dx;
    final fromTop = topLeft.dy - bounds.top;
    final fromBottom = bounds.bottom - topLeft.dy;
    final left = fromLeft < fromRight;
    final top = fromTop < fromBottom;
    return FloatingWindowAnchor(
      corner: Alignment(left ? -1 : 1, top ? -1 : 1),
      inset: Offset(max(0, left ? fromLeft : fromRight), max(0, top ? fromTop : fromBottom)),
    );
  }

  @override
  bool operator ==(Object other) => other is FloatingWindowAnchor && other.corner == corner && other.inset == inset;

  @override
  int get hashCode => Object.hash(corner, inset);
}

/// Where the user left the window. Bottom right until they move it. Kept in
/// a provider so the place survives the scaffold rebuilding around it.
final floatingVideoWindowAnchorProvider = StateProvider<FloatingWindowAnchor>((ref) => const FloatingWindowAnchor());

/// User's size for the window, as a multiple of the size the layout picks for
/// this screen (see [floatingVideoWindowWidth]). Relative rather than absolute
/// so it still makes sense when the app moves to a different-sized display.
final floatingVideoWindowScaleProvider = StateProvider<double>((ref) => 1.0);

/// Width of the window for a screen [available] wide. A fixed size that reads
/// as "small" on a desktop covers half a phone, so it's a share of the screen
/// with a cap rather than a constant.
double floatingVideoWindowWidth(BuildContext context, double available) => switch (AdaptiveLayout.viewSizeOf(context)) {
  ViewSize.phone => min(available * 0.55, 320),
  ViewSize.tablet => min(available * 0.45, 520),
  _ => min(available * 0.4, 640),
};

/// Switches the current playback between window and bar, overriding the
/// setting until the app closes. Null follows
/// [VideoPlayerSettingsModel.minimizedVideoAsWindow].
final floatingVideoWindowOverrideProvider = StateProvider<bool?>((ref) => null);

/// Whether this playback *could* show as the small window. Only when there is a
/// picture worth keeping an eye on: audio, items without a video stream and
/// casting keep the bar, which has the seek bar and queue controls those need.
/// A remote can't drag a window around either, so a television keeps the bar
/// as well. A desk keeps its window when the arrow keys are used: which of
/// the two a film went to used to change with the last key pressed.
bool canUseFloatingVideoWindow(BuildContext context, WidgetRef ref) {
  if (AdaptiveLayout.televisionOf(context)) return false;
  if (ref.watch(castProvider.select((value) => value.isConnected))) return false;
  if (ref.watch(playBackModel.select((value) => value?.item)) is AudioModel) return false;
  return ref.watch(playBackModel.select((value) => value?.mediaStreams?.videoStreams.isNotEmpty == true));
}

/// Whether the minimized player shows as the small draggable window instead of
/// the bottom bar right now: what the user picked, for playback that can do it.
bool useFloatingVideoWindow(BuildContext context, WidgetRef ref) {
  if (!canUseFloatingVideoWindow(context, ref)) return false;
  return ref.watch(floatingVideoWindowOverrideProvider) ??
      ref.watch(videoPlayerSettingsProvider.select((value) => value.minimizedVideoAsWindow));
}

/// The minimized video player: a small window floating over the app that can be
/// dragged anywhere, showing the full player's controls at its size when
/// hovered (or tapped, on touch).
class FloatingVideoWindow extends ConsumerStatefulWidget {
  const FloatingVideoWindow({this.sideBarWidth = 0, super.key});

  /// The side bar's width at the start edge: the window keeps off it, so it
  /// never covers the navigation.
  final double sideBarWidth;

  @override
  ConsumerState<FloatingVideoWindow> createState() => _FloatingVideoWindowState();
}

class _FloatingVideoWindowState extends ConsumerState<FloatingVideoWindow>
    with FullScreenPlayerLauncher, TickerProviderStateMixin, WindowListener {
  static const _margin = 12.0;

  /// Shape of what is playing, refreshed every build. Locking the window to
  /// 16:9 letterboxed anything that wasn't - the window is the picture, so it
  /// takes the picture's shape and there are no bars to letterbox with.
  double _ratio = 16 / 9;

  /// How far past the edge a drag can pull the window, and how much of the
  /// pull actually lands there — enough to feel elastic, not enough to lose
  /// the window off screen.
  static const _maxOvershoot = 56.0;
  static const _overshootResistance = 0.4;

  bool _showControls = false;
  Timer? _hideControls;

  /// The pointer is over the window.
  bool _hovering = false;

  /// The volume slider is unrolled. It floats above the window, outside it,
  /// so reaching for it leaves the window - and the controls, the button it
  /// hangs off included, must not fade from under it.
  bool _held = false;

  void _holdControls(bool open) {
    _held = open;
    // The slider reports its panel closing from its own dispose too, while
    // the tree is locked; the controls follow a frame later then.
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _applyHold());
      return;
    }
    _applyHold();
  }

  void _applyHold() {
    final open = _held;
    if (!mounted) return;
    if (open) {
      _hideControls?.cancel();
      _setControlsVisible(true);
    } else if (!_hovering && AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer) {
      _setControlsVisible(false);
    } else if (!_hovering) {
      _setControlsVisible(true, autoHide: true);
    }
  }

  /// Top-left of the window. Laid out from the stored anchor (see
  /// [FloatingWindowAnchor]) at rest; allowed past the edges mid-drag, where
  /// [_springBack] pulls it in again and anchors it where it lands.
  Offset? _position;

  /// A resize handle is being dragged: the position follows the handle, kept
  /// inside the bounds, rather than the anchor.
  bool _resizing = false;

  /// Where in the window the gesture started, as a fraction of its size, so a
  /// move tracks the fingers exactly and a pinch scales around the same spot.
  Offset _grabFraction = Offset.zero;
  double _gestureStartWidth = 0;
  bool _dragging = false;

  /// How far the user may scale the window either side of the layout's own
  /// size for this screen.
  static const _minScale = 0.6;

  /// The smallest width a pinch or a resize may reach.
  double get _smallest => max(_baseWidth * _minScale, _minWidth);
  static const _maxScale = 2.0;

  /// Range the top-left may settle in, refreshed every build from the current
  /// layout so a resized app window can't strand it.
  Rect _bounds = Rect.zero;

  /// Sizes for the current layout, refreshed every build: what the layout
  /// picked, what is actually painted, and the largest that still fits.
  double _baseWidth = 0;
  double _width = 0;
  double _widthLimit = 0;

  /// The smallest the window may be, for its controls' one layout.
  double _minWidth = 0;

  /// The box the picture is in, so the full-screen player can grow out of
  /// it and shrink back into it.
  final GlobalKey _videoKey = GlobalKey(debugLabel: 'floatingVideoWindow');

  /// The layout's share-of-screen size, held still while the app window is
  /// being resized. Every frame of a resize used to re-fit the texture and
  /// re-blur the shadow for a size a pixel or two different from the last;
  /// now the window keeps its size through the drag - clamped to fit, never
  /// off screen - and eases to the new one once the drag is over.
  late final LayoutHold _hold = LayoutHold(
    onSettled: (wanted) {
      if (!mounted) return;
      if (wanted == _baseWidth) {
        // Nothing to ease to; only the stand-in to take down.
        setState(() {});
        return;
      }
      _settleTween = Tween(begin: _baseWidth, end: wanted);
      _settle.forward(from: 0);
    },
  );

  /// Whether the app window itself is being resized, by the desktop's own
  /// events as well as by the layout ([_hold]). Not for a move: that
  /// changes nothing on the Flutter side, the desktop carries the window's
  /// picture along as it is, and putting the still up and down again only
  /// rebuilt the window twice per move for nothing. Off again a moment after
  /// the last event, as well as when the desktop says the drag is over.
  bool _appWindowBusy = false;
  Timer? _appWindowSettle;

  static bool get _onDesktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS);

  void _appWindowMoving() {
    _appWindowSettle?.cancel();
    _appWindowSettle = Timer(const Duration(milliseconds: 250), _appWindowSettled);
    if (!_appWindowBusy && mounted) setState(() => _appWindowBusy = true);
  }

  void _appWindowSettled() {
    _appWindowSettle?.cancel();
    _appWindowSettle = null;
    if (_appWindowBusy && mounted) setState(() => _appWindowBusy = false);
  }

  @override
  void onWindowResize() => _appWindowMoving();

  @override
  void onWindowResized() => _appWindowSettled();

  /// The ease from the held size to the settled one, so it never snaps.
  late final AnimationController _settle = AnimationController(vsync: this, duration: const Duration(milliseconds: 250))
    ..addListener(() => setState(() {}));
  late final CurvedAnimation _settleCurve = CurvedAnimation(parent: _settle, curve: Curves.easeOutCubic);
  Tween<double>? _settleTween;

  /// Grab area of the resize handles: a strip along each edge, squares in the
  /// corners.
  static const _edgeGrab = 8.0;
  static const _cornerGrab = 16.0;

  /// Where a resize was grabbed, the window at that moment, and which way the
  /// grabbed handle grows it.
  Offset _resizeAnchor = Offset.zero;
  Rect _resizeStartRect = Rect.zero;
  int _resizeAx = 1;
  int _resizeAy = 1;

  late final AnimationController _spring = AnimationController(vsync: this, duration: const Duration(milliseconds: 600))
    ..addListener(() {
      if (_springTween != null) setState(() => _position = _springTween!.evaluate(_springCurve));
    });
  Tween<Offset>? _springTween;
  late final CurvedAnimation _springCurve = CurvedAnimation(parent: _spring, curve: Curves.elasticOut);

  @override
  void initState() {
    super.initState();
    MinimizedVideoSurfaces.register(_videoKey, radius: _radius);
    if (_onDesktop) windowManager.addListener(this);
  }

  @override
  void dispose() {
    if (_onDesktop) windowManager.removeListener(this);
    _appWindowSettle?.cancel();
    MinimizedVideoSurfaces.unregister(_videoKey);
    _hideControls?.cancel();
    _hold.dispose();
    _settleCurve.dispose();
    _settle.dispose();
    _springCurve.dispose();
    _spring.dispose();
    super.dispose();
  }

  static double get _radius => FladderTheme.defaultShape.borderRadius.resolve(TextDirection.ltr).topLeft.x;

  /// Something of the right shape to stand in for the picture: the episode
  /// still or a backdrop rather than a poster, which is tall.
  static ImageData? _placeholderFor(ItemBaseModel? item) {
    final images = item?.images;
    if (item == null || images == null) return null;
    final landscape = (item.primaryRatio ?? 0) > 1;
    return images.thumb ?? (landscape ? images.primary : null) ?? images.backDrop?.firstOrNull ?? images.primary;
  }

  /// The base width for this layout: what the layout wants, except while the
  /// app window is mid-resize (see [_hold]), and eased rather than snapped
  /// once the hold lets go.
  double _resolveBaseWidth(BoxConstraints constraints, double wanted) {
    final settled = _hold.resolve(constraints, wanted);
    final tween = _settleTween;
    return tween != null && _settle.isAnimating ? tween.evaluate(_settleCurve) : settled;
  }

  Offset _clamp(Offset offset) =>
      Offset(offset.dx.clamp(_bounds.left, _bounds.right), offset.dy.clamp(_bounds.top, _bounds.bottom));

  /// Pulls back against a drag that has left [_bounds], so the window lags
  /// further and further behind the pointer instead of following it out.
  double _resist(double value, double min, double max) {
    if (value < min) return min - _overshootOf(min - value);
    if (value > max) return max + _overshootOf(value - max);
    return value;
  }

  double _overshootOf(double distance) =>
      _maxOvershoot * (1 - 1 / (1 + distance * _overshootResistance / _maxOvershoot));

  /// Moving and pinch-resizing are the same gesture: [ScaleGestureRecognizer]
  /// tracks the focal point of however many fingers there are. A pan
  /// recognizer instead re-targets to the newest pointer, which threw the
  /// window at the second finger the moment a pinch began.
  void _startGesture(ScaleStartDetails details) {
    _spring.stop();
    _springTween = null;
    _dragging = true;
    final position = _position ?? _anchored;
    final size = Size(_width, _width / _ratio);
    _gestureStartWidth = _width;
    _grabFraction = Offset(
      size.width == 0 ? 0.5 : (details.focalPoint.dx - position.dx) / size.width,
      size.height == 0 ? 0.5 : (details.focalPoint.dy - position.dy) / size.height,
    );
  }

  void _updateGesture(ScaleUpdateDetails details) {
    var width = _width;
    if (details.pointerCount > 1) {
      width = (_gestureStartWidth * details.scale).clamp(
        _smallest,
        max(_smallest, min(_baseWidth * _maxScale, _widthLimit)),
      );
      ref.read(floatingVideoWindowScaleProvider.notifier).state = width / _baseWidth;
    }
    // Anchored on the grab point rather than the corner, so the window grows
    // out from between the fingers instead of sliding away from them.
    final free = details.focalPoint - Offset(_grabFraction.dx * width, _grabFraction.dy * width / _ratio);
    setState(
      () => _position = Offset(
        _resist(free.dx, _bounds.left, _bounds.right),
        _resist(free.dy, _bounds.top, _bounds.bottom),
      ),
    );
  }

  void _endGesture([ScaleEndDetails? details]) {
    _dragging = false;
    _springBack();
  }

  /// Bounces the window off the wall it was dragged into and leaves it stuck
  /// against that edge; a drop well inside the bounds just stays put. Either
  /// way it is anchored to the corner it is nearest from then on.
  void _springBack() {
    _resizing = false;
    final from = _position ?? _anchored;
    final to = _clamp(from);
    ref.read(floatingVideoWindowAnchorProvider.notifier).state = FloatingWindowAnchor.nearest(to, _bounds);
    if (from == to) {
      setState(() => _position = to);
      return;
    }
    _springTween = Tween(begin: from, end: to);
    _spring.forward(from: 0);
  }

  void _startResize(DragStartDetails details, int ax, int ay) {
    // Touch arms the handles off the controls being visible, so keep them up
    // (and restart their countdown) for as long as the user is resizing.
    if (AdaptiveLayout.inputDeviceOf(context) != InputDevice.pointer) {
      _setControlsVisible(true, autoHide: true);
    }
    _spring.stop();
    _springTween = null;
    _resizing = true;
    _resizeAnchor = details.globalPosition;
    _resizeAx = ax;
    _resizeAy = ay;
    _resizeStartRect = (_position ?? _anchored) & Size(_width, _width / _ratio);
  }

  void _updateResize(DragUpdateDetails details) {
    final delta = details.globalPosition - _resizeAnchor;
    // Each axis the handle can move in contributes a width; a corner takes
    // whichever the user pulled further, so a diagonal drag doesn't fight back.
    final grows = [if (_resizeAx != 0) _resizeAx * delta.dx, if (_resizeAy != 0) _resizeAy * delta.dy * _ratio];
    final grow = grows.isEmpty ? 0.0 : grows.reduce(max);
    final width = (_resizeStartRect.width + grow).clamp(
      _smallest,
      max(_smallest, min(_baseWidth * _maxScale, _widthLimit)),
    );
    final height = width / _ratio;

    // The side opposite the handle stays put; an edge handle grows both ways
    // on the axis it doesn't control, so the window stays centred on it.
    final left = switch (_resizeAx) {
      -1 => _resizeStartRect.right - width,
      1 => _resizeStartRect.left,
      _ => _resizeStartRect.center.dx - width / 2,
    };
    final top = switch (_resizeAy) {
      -1 => _resizeStartRect.bottom - height,
      1 => _resizeStartRect.top,
      _ => _resizeStartRect.center.dy - height / 2,
    };

    ref.read(floatingVideoWindowScaleProvider.notifier).state = width / _baseWidth;
    setState(() => _position = Offset(left, top));
  }

  /// Growing can push the far side off screen; the build pins it back as it
  /// goes, and this settles the position on release.
  void _endResize([DragEndDetails? details]) => _springBack();

  /// Invisible grab strip along one edge or corner. [ax]/[ay] are which way
  /// that handle grows the window: -1 left/up, 1 right/down, 0 not on that axis.
  /// [widthFactor]/[heightFactor] shorten the strip to part of that edge.
  Widget _resizeHandle({
    required Alignment alignment,
    required Size size,
    required MouseCursor cursor,
    required int ax,
    required int ay,
  }) {
    final Widget handle = MouseRegion(
      cursor: cursor,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // Deeper in the tree than the window's own drag, so it takes the
        // gesture when the pointer is on an edge.
        onPanStart: (details) => _startResize(details, ax, ay),
        onPanUpdate: _updateResize,
        onPanEnd: _endResize,
        onPanCancel: _endResize,
        child: SizedBox.fromSize(size: size),
      ),
    );
    return Align(alignment: alignment, child: handle);
  }

  /// Every edge and corner, laid over the window's border. Sizes are explicit
  /// rather than fractional: a FractionallySizedBox fills its parent and
  /// centres its child, which lands the strips in the middle of the window
  /// instead of on its edges.
  List<Widget> _resizeHandles({required double width, required double height, bool bottomEdge = true}) {
    final edge = Size(_edgeGrab, height);
    final side = Size(width, _edgeGrab);
    const corner = Size.square(_cornerGrab);
    return [
      _resizeHandle(
        alignment: Alignment.centerLeft,
        size: edge,
        cursor: SystemMouseCursors.resizeLeftRight,
        ax: -1,
        ay: 0,
      ),
      _resizeHandle(
        alignment: Alignment.centerRight,
        size: edge,
        cursor: SystemMouseCursors.resizeLeftRight,
        ax: 1,
        ay: 0,
      ),
      _resizeHandle(alignment: Alignment.topCenter, size: side, cursor: SystemMouseCursors.resizeUpDown, ax: 0, ay: -1),
      // With the controls up the bottom edge is the scrubber's (the corners
      // still resize): the strip lay over the line and took every click and
      // drag meant for it.
      if (bottomEdge)
        _resizeHandle(
          alignment: Alignment.bottomCenter,
          size: side,
          cursor: SystemMouseCursors.resizeUpDown,
          ax: 0,
          ay: 1,
        ),
      // Corners last: they overlap the edges and must win.
      _resizeHandle(
        alignment: Alignment.topLeft,
        size: corner,
        cursor: SystemMouseCursors.resizeUpLeftDownRight,
        ax: -1,
        ay: -1,
      ),
      _resizeHandle(
        alignment: Alignment.topRight,
        size: corner,
        cursor: SystemMouseCursors.resizeUpRightDownLeft,
        ax: 1,
        ay: -1,
      ),
      _resizeHandle(
        alignment: Alignment.bottomLeft,
        size: corner,
        cursor: SystemMouseCursors.resizeUpRightDownLeft,
        ax: -1,
        ay: 1,
      ),
      _resizeHandle(
        alignment: Alignment.bottomRight,
        size: corner,
        cursor: SystemMouseCursors.resizeUpLeftDownRight,
        ax: 1,
        ay: 1,
      ),
    ];
  }

  /// Where the stored anchor puts the window in the current bounds.
  Offset get _anchored => ref.read(floatingVideoWindowAnchorProvider).resolve(_bounds);

  void _setControlsVisible(bool value, {bool autoHide = false}) {
    _hideControls?.cancel();
    // Without a mouse there is no "exit" to hide on, so a tap shows the
    // controls and they fade out again on their own.
    if (value && autoHide) {
      _hideControls = Timer(const Duration(seconds: 3), () {
        if (mounted && !_held) setState(() => _showControls = false);
      });
    }
    if (_showControls != value) {
      setState(() => _showControls = value);
    }
  }

  /// The window's picture and everything on it, kept from the last build
  /// while nothing it depends on has changed: a drag moves the window every
  /// frame, and rebuilt each time, the controls and their rows (laid out
  /// afresh for what fits) were rebuilt along with it.
  Widget _pictureFor({
    required double width,
    required double height,
    required bool standIn,
    required ItemBaseModel? item,
    required bool pointer,
  }) {
    final key = (width, height, _showControls, standIn, item?.id, pointer);
    if (_picture != null && _pictureKey == key) return _picture!;
    _pictureKey = key;
    // Its own layer: dragging it, or the app window being resized around it,
    // moves the layer without painting the video, the shadow or the controls
    // again.
    return _picture = RepaintBoundary(
      child: Material(
        key: _videoKey,
        elevation: 12,
        color: Colors.black,
        clipBehavior: Clip.antiAlias,
        borderRadius: FladderTheme.defaultShape.borderRadius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // FilterQuality stays at the default: medium
            // mipmaps the texture, which for a video means
            // regenerating them every frame. Kept in the tree under the
            // still, only not painted: taken out and put back, the
            // video's widget was made again after every resize.
            Offstage(
              offstage: standIn,
              child: PictureWithSubtitles(
                player: ref.read(videoPlayerProvider),
                pictureKey: const ValueKey("floating_window_video"),
                // The window is cut to the video's own shape, so cover
                // and contain agree - and cover hides a rounding gap.
                fit: BoxFit.cover,
              ),
            ),
            if (standIn)
              // Dimmed well past what a paused frame
              // looks like, so it reads as a stand-in
              // on purpose rather than the film stopping.
              Stack(
                fit: StackFit.expand,
                children: [
                  FladderImage(
                    image: _placeholderFor(item),
                    fit: BoxFit.cover,
                    disableBlur: true,
                    placeHolder: const ColoredBox(color: Colors.black),
                  ),
                  ColoredBox(color: Colors.black.withValues(alpha: 0.55)),
                ],
              ),
            IgnorePointer(
              ignoring: !_showControls,
              // Gone once faded out: at rest the window is the picture
              // and its progress line, nothing under them building.
              child: FadeAndDrop(
                visible: _showControls,
                duration: const Duration(milliseconds: 125),
                child: _FloatingVideoWindowControls(
                  onExpand: openFullScreenPlayer,
                  width: width,
                  height: height,
                  onHold: _holdControls,
                ),
              ),
            ),
            // The full width, as the full player's bar: an inset to keep the
            // knob off the rounded corners left the line short of the edges.
            Align(
              alignment: Alignment.bottomCenter,
              child: _FloatingVideoWindowProgress(controlsUp: _showControls, onHold: _holdControls),
            ),
            // Surfaces by itself during the outro, like the
            // big player's card - this window is our own UI,
            // so unlike PiP it can actually take the tap.
            _FloatingNextUp(height: height, showControls: _showControls),
            // Stays when the controls come up, unlike the
            // next-up button: the controls have no skip of
            // their own, so hiding it would leave nothing
            // to aim for once the pointer arrives.
            _FloatingSegmentSkip(
              width: width,
              height: height,
              lift: _showControls ? _Metrics(height, touch: !pointer).button : 0,
              hidden: false,
            ),
            // A hairline round the edge, there at rest too: on a dark
            // page the shadow alone does not lift the window off it,
            // and a dark film's edge vanished into the page.
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: FladderTheme.defaultShape.borderRadius,
                  border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
                ),
              ),
            ),
            // Dimmed with the page under a dialog, the picture through its
            // hole as well (see ModalDimmed.coveredInside).
            const ModalDimCover(),
          ],
        ),
      ),
    );
  }

  Widget? _picture;
  Object? _pictureKey;

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final pointer = AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer;

    return LayoutBuilder(
      builder: (context, constraints) {
        _ratio =
            ref.watch(
              playBackModel.select((value) {
                final video = value?.mediaStreams?.videoStreams.firstOrNull;
                if (video == null || video.width <= 0 || video.height <= 0) return null;
                return video.width / video.height;
              }),
            ) ??
            16 / 9;
        // Anything beyond these is a stream describing itself oddly; the window
        // still has to be a usable shape.
        _ratio = _ratio.clamp(0.5, 3.2);

        // The free area: the app window less the safe area, the side bar
        // and, on a phone, the bottom bar. The window keeps to it, so it
        // never covers the navigation - and on a phone it starts above the
        // bottom bar, which sits in exactly the corner it starts in.
        final ltr = Directionality.of(context) == TextDirection.ltr;
        final phoneBar = AdaptiveLayout.viewSizeOf(context) == ViewSize.phone ? phoneBarHeight : 0.0;
        final freeLeft = max(padding.left, ltr ? widget.sideBarWidth : 0.0);
        final freeRight = max(padding.right, ltr ? 0.0 : widget.sideBarWidth);
        final freeBottom = padding.bottom + phoneBar;

        _baseWidth = _resolveBaseWidth(constraints, floatingVideoWindowWidth(context, constraints.maxWidth));
        // Never wider than the free area, nor so tall it can't fit between the
        // insets - a 2x scale on a short window would otherwise run off it.
        _widthLimit = max(
          120.0,
          min(
            constraints.maxWidth - freeLeft - freeRight - _margin * 2,
            (constraints.maxHeight - padding.top - freeBottom - _margin * 2) * _ratio,
          ),
        );
        _minWidth = _FloatingVideoWindowControls.minWidth(_ratio, touch: !pointer);
        final scale = ref.watch(floatingVideoWindowScaleProvider).clamp(_minScale, _maxScale);
        final width = _width = min(max(_baseWidth * scale, _minWidth), max(_widthLimit, _minWidth));
        final height = width / _ratio;

        final minX = freeLeft + _margin;
        final maxX = max(minX, constraints.maxWidth - freeRight - _margin - width);
        final minY = padding.top + _margin;
        final maxY = max(minY, constraints.maxHeight - freeBottom - _margin - height);
        // Rect of allowed *top-left* positions, not of the window itself.
        _bounds = Rect.fromLTRB(minX, minY, maxX, maxY);

        final anchor = ref.watch(floatingVideoWindowAnchorProvider);
        // While the app window is being dragged or resized the live picture
        // gives way to a still of the item: every frame of that drag lays the
        // window out again, and a video texture riding along made the whole
        // drag drag. The still comes from the image cache, so it costs
        // nothing to swap in, and the video is back a moment after the
        // window comes to rest.
        final standIn = _appWindowBusy || _hold.moving;
        final item = standIn ? ref.read(playBackModel.select((value) => value?.item)) : null;
        // Laid out but not drawn while the big picture is on its way here:
        // this sits above the player's route, so it would cover the flight
        // with a second copy of the picture. Layout stays, since the flight
        // is aimed at this box.
        final inFlight = ref.watch(videoPictureInFlightProvider);
        // At rest the window goes where its anchor puts it in the free area
        // as it is now, so a resized app window carries it along in its
        // corner. Mid-drag and mid-bounce it is where the gesture has it;
        // mid-resize too, though held inside the bounds, so growing pins the
        // far side instead of pushing it off screen. Written back, not just
        // painted: the next drag or bounce starts from where it is shown.
        final offset = _dragging || _spring.isAnimating
            ? _position!
            : (_position = _resizing ? _clamp(_position ?? anchor.resolve(_bounds)) : anchor.resolve(_bounds));

        return Stack(
          children: [
            Positioned(
              left: offset.dx,
              top: offset.dy,
              width: width,
              height: height,
              child: Visibility(
                visible: !inFlight,
                maintainState: true,
                maintainAnimation: true,
                maintainSize: true,
                child: MouseRegion(
                  cursor: SystemMouseCursors.move,
                  onEnter: (_) {
                    _hovering = true;
                    _setControlsVisible(true);
                  },
                  onExit: (_) {
                    _hovering = false;
                    if (!_held) _setControlsVisible(false);
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onScaleStart: _startGesture,
                    onScaleUpdate: _updateGesture,
                    onScaleEnd: _endGesture,
                    // Touch has no hover, so a tap reveals the controls (and the
                    // expand button with them) instead of expanding outright.
                    // Deliberately no double-tap: pairing one with onTap makes
                    // every single tap wait out the double-tap timer first.
                    onTap: () => pointer ? openFullScreenPlayer() : _setControlsVisible(!_showControls, autoHide: true),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // Built again only when what it shows changes - its
                        // size, the controls, the stand-in - not for every
                        // frame of a drag, which only moves it.
                        _pictureFor(width: width, height: height, standIn: standIn, item: item, pointer: pointer),
                        // Outside the Material on purpose: its rounded clip would
                        // cut the corner handles down to the arc, leaving the very
                        // corner - where you aim to resize - dead.
                        //
                        // Pointer only: a pinch covers this on touch, and a strip
                        // wide enough for a fingertip would cover the buttons.
                        if (pointer) ..._resizeHandles(width: width, height: height, bottomEdge: !_showControls),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The window's controls: the full player's pieces at the window's size.
///
/// One layout at every size: minimize top left, the ⋯ and stop top right;
/// -10, play and +30 across the middle (no skips on a phone); the time on the
/// left of the bottom and volume and full screen on its right. What does not
/// fit is shed rarest first into the ⋯: the time, volume, -10/+30. Play, stop,
/// minimize and full screen never go. SyncPlay, cast and previous/next are
/// left to the full player.
class _FloatingVideoWindowControls extends ConsumerWidget {
  const _FloatingVideoWindowControls({
    required this.onExpand,
    required this.width,
    required this.height,
    required this.onHold,
  });

  final VoidCallback onExpand;

  /// Controls are laid out against the window's real size: fixed sizes that
  /// look right on a desktop window collide inside a phone-sized one.
  final double width;
  final double height;

  /// Something floating outside the window (the volume slider) is open, and
  /// the controls should stay up while it is, though the pointer has left.
  final ValueChanged<bool> onHold;

  /// Whether the window takes the player's shape: a row of buttons along the
  /// top and one along the bottom, playback in the middle. A phone's window
  /// (about 125 high) has room for the two rows though not for a third
  /// between them, and then playback sits between the corner buttons rather
  /// than under them. Only a window too short for two rows puts everything
  /// in one.
  /// The narrowest the window may be for a picture of [ratio]: tall enough
  /// for the corner rows with play between them, and wide enough for the top
  /// row's minimize, ⋯ and close. The window has one layout at every size;
  /// rather than a second one for a window too small for it, it cannot be
  /// made that small.
  static double minWidth(double ratio, {required bool touch}) {
    var height = 60.0;
    while (!tallEnough(height, touch: touch) && height < 400) {
      height += 2;
    }
    final m = _Metrics(height, touch: touch);
    return max(height * ratio, m.pad * 2 + m.button * 3 + 24);
  }

  static bool tallEnough(double height, {required bool touch}) {
    final m = _Metrics(height, touch: touch);
    // Play may tuck a little into the rows' empty middles, not more.
    return height - m.pad * 2 - m.button * 2 >= m.play * 0.75;
  }

  /// Whether playback has a band of its own between the two rows; without
  /// one it stays clear of the corner buttons sideways instead.
  static bool _bandBetween(double height, _Metrics m) => height - m.pad * 2 - m.button * 2 >= m.play + 8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final duration = ref.watch(mediaPlaybackProvider.select((value) => value.duration));
    final volume = ref.watch(videoPlayerSettingsProvider.select((value) => value.internalVolume));
    // On a phone the window is small, and a skip either side of play
    // crowded it; the full player has them.
    final skips = !playerOnPhone(context, ref);

    final touch = AdaptiveLayout.inputDeviceOf(context) != InputDevice.pointer;
    final m = _Metrics(height, touch: touch);
    final rowWidth = max(0.0, width - m.pad * 2);
    // Glass gives every corner button a capsule of its own, the full
    // player's size, kept apart from the next. A small window has no room for
    // that: the capsules collided (play over the cast row, the skips and the
    // ⋯ squeezed out). There glass keeps its transport capsule and lays the
    // corner buttons bare, at the size the other looks give them, so the same
    // shedding into the ⋯ holds.
    final capsuleSide = playerIconSide(context, m.icon);
    final compact =
        playerControlCapsule(context) &&
        (height - m.pad * 2 - capsuleSide * 2 < m.play + 8 || rowWidth < (capsuleSide + 8) * 7);
    final capsules = playerControlCapsule(context) && !compact;
    // What a corner button takes in a row: a capsule and the room between
    // capsules, or bare and close.
    final gap = capsules ? playerControlGap(context, 0) : 0.0;
    final stride = (capsules ? capsuleSide : m.button) + gap;

    void dock() => ref.read(floatingVideoWindowOverrideProvider.notifier).state = false;
    // Top right is where a window's close button lives, and closing this one
    // means stopping playback.
    void stop() => ref.read(videoPlayerProvider).stop();

    final dockControl = ShedControl(
      width: stride,
      priority: 0,
      child: PlayerIconButton(
        tooltip: context.localized.playerDockToBar,
        iconSize: m.icon,
        onPressed: dock,
        icon: const Icon(IconsaxPlusLinear.arrow_down),
      ),
    );
    final closeControl = ShedControl(
      width: stride,
      priority: 0,
      child: PlayerIconButton(
        tooltip: context.localized.stop,
        iconSize: m.icon,
        onPressed: stop,
        icon: const Icon(LookCloseButton.glyph),
      ),
    );
    ShedControl seek({required bool forward}) => ShedControl(
      width: MinimizedSeekButton.widthFor(m.seek),
      priority: 6,
      group: #seek,
      child: MinimizedSeekButton(forward: forward, size: m.seek, overMedia: true),
      menuEntry: ItemActionButton(
        label: Text(forward ? context.localized.seekForward : context.localized.seekBack),
        icon: forward
            ? Transform.flip(flipX: true, child: const Icon(IconsaxPlusBroken.refresh))
            : const Icon(IconsaxPlusBroken.refresh),
        action: () => seekMinimized(ref, (forward ? 1 : -1) * playerSkipSeconds(ref, forward: forward)),
      ),
    );
    final seekBack = skips ? seek(forward: false) : null;
    final seekForward = skips ? seek(forward: true) : null;
    final play = ShedControl(
      // Glass's capsule round the transport rides on play, which never goes.
      width: m.play + m.gap + MinimizedControlGroup.extraWidth(context),
      priority: 0,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: m.gap / 2),
        child: PlaybackPlayButton(size: m.play),
      ),
    );
    // The full player's volume button: hovering unrolls the slider above it,
    // scrolling over either changes it, a click mutes. The slider floats
    // outside the window, so the window is told to keep its controls up
    // while it is open. None where there is no volume to set.
    final volumeControl = ref.watch(volumeFixedProvider)
        ? null
        : ShedControl(
            width: stride,
            priority: 10,
            child: VideoVolumeSlider(collapsed: true, onPanelVisible: onHold),
            // Folded into the ⋯ it still sets a level, not only a mute.
            menuEntry: minimizedVolumeEntry(context, volume),
          );
    final expandControl = ShedControl(
      width: stride,
      priority: 0,
      child: PlayerIconButton(
        tooltip: context.localized.playerExpand,
        iconSize: m.icon,
        onPressed: onExpand,
        icon: const Icon(IconsaxPlusLinear.maximize_4),
      ),
    );

    Widget overflow(List<ItemActionButton> entries) => MinimizedOverflowButton(
      entries: entries,
      size: m.icon,
      buttonSize: m.button,
      overMedia: true,
      onMenuVisible: onHold,
    );
    // The transport, grouped as the full player's: one capsule in glass.
    // No previous or next here: going through a series is the full player's
    // (and the next-up card's, at the end of an episode).
    final transport = {?seekBack?.child, play.child, ?seekForward?.child};

    // One layout at every size, as the full player's: minimize top left, the
    // ⋯ and close top right, playback in the middle, the time and the rest
    // along the bottom with full screen in its corner. What does not fit goes
    // into the ⋯. (A window too short for this used to put everything in one
    // row; the window can no longer be made that small - see [minWidth].)
    final Widget body;
    {
      final middleWidth = _bandBetween(height, m) ? rowWidth : max(0.0, rowWidth - stride * 2 - 8);
      final middle = shedControls([?seekBack, play, ?seekForward], middleWidth, overflowWidth: 0);
      final othersShed = middle.menu.isNotEmpty;
      final bottom = shedControls([?volumeControl, expandControl], rowWidth, overflowWidth: othersShed ? 0 : stride);
      final menu = [...middle.menu, ...bottom.menu];
      final bottomUsed = volumeControl != null && bottom.kept.length == 2
          ? volumeControl.width + expandControl.width
          : expandControl.width;
      final time = "${duration.readAbleDuration} / ${duration.readAbleDuration}";
      final showTime = rowWidth - bottomUsed >= time.length * 7.0 + 8;
      // As the player: minimize and stop in the top corners, playback in the
      // middle, the time and the rest along the bottom. SyncPlay and cast are
      // the full player's: in a window this size they were two more buttons
      // crowding the corner, for what is set up once from the player.
      body = Stack(
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: Row(
              spacing: gap,
              children: [dockControl.child, const Spacer(), if (menu.isNotEmpty) overflow(menu), closeControl.child],
            ),
          ),
          Center(
            child: Row(mainAxisSize: MainAxisSize.min, children: [...groupTransport(middle.kept, transport)]),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Row(
              spacing: gap,
              children: [
                // The rest of the row, the time at its start: at most the room
                // left of the buttons (the estimate above runs a little short
                // for some fonts), so the buttons stay in the right corner.
                Expanded(
                  child: showTime
                      ? Align(
                          // Its own height only: a bare Align took all the
                          // height the window had and stood the whole row in
                          // the middle of the picture.
                          heightFactor: 1,
                          alignment: AlignmentDirectional.centerStart,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: _WindowTime(duration: duration),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                ...bottom.kept,
              ],
            ),
          ),
        ],
      );
    }

    // Laid bare, the corner buttons are drawn as one group's: no capsule each.
    final controls = compact ? PlayerControlPlace(grouped: true, child: body) : body;
    // White on the dimmed picture, whatever the app's own theme: the
    // controls sit on video, not on a surface - and so do their marks, a
    // ring for the picture rather than the app's own colours (a light
    // theme's dark ring was all but lost on the scrim).
    //
    // And under the full player's own controls theme, which puts them on the
    // picture: volume then draws as the player's controls
    // rather than the chrome's icon buttons - it was a Material icon
    // button, a different size and colour from the row it sat in.
    //
    // Behind them the full player's scrim, darkest along the edges the
    // corner buttons sit on.
    return MediaControlsTheme(
      child: PlayerControlsTheme(
        // A tooltip goes above what it names: under play it covered the
        // time, and under a bottom button it fell off the window.
        child: TooltipTheme(
          data: TooltipTheme.of(context).copyWith(preferBelow: false),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0, 0.38, 0.62, 1],
                colors: [
                  Colors.black.withValues(alpha: 0.7),
                  Colors.black.withValues(alpha: 0.3),
                  Colors.black.withValues(alpha: 0.3),
                  Colors.black.withValues(alpha: 0.75),
                ],
              ),
            ),
            child: Padding(padding: EdgeInsets.all(m.pad), child: controls),
          ),
        ),
      ),
    );
  }
}

/// Sizes for a window [height] tall. The icon controls are the bars' size
/// whatever the window's: volume is the full player's own and comes out at
/// that size anyway, and a row whose buttons shrank with the window but for
/// that one was the mismatch it had. Play, the padding and
/// the gap round play still follow the window.
class _Metrics {
  _Metrics(double height, {required bool touch})
    : pad = (height * 0.06).clamp(6.0, 14.0),
      play = (height * 0.3).clamp(36.0, 44.0),
      gap = (height * 0.04).clamp(4.0, 10.0);

  final double pad;

  /// A glyph's size, the skips' included.
  final double icon = minimizedIconSize;
  final double seek = minimizedIconSize;

  /// A plain button's square, glyph and padding.
  final double button = minimizedButtonSize;
  final double play;

  /// Either side of play.
  final double gap;
}

class _WindowTime extends ConsumerWidget {
  const _WindowTime({required this.duration});

  final Duration duration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // By the second: the clock shows no finer.
    final position = ref.watch(mediaPlaybackProvider.select((value) => Duration(seconds: value.position.inSeconds)));
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Text(
        "${position.readAbleDuration} / ${duration.readAbleDuration}",
        maxLines: 1,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white.withValues(alpha: 0.85)),
      ),
    );
  }
}

/// How long before the end the next-up affordance surfaces - the same window
/// the fullscreen card and the player bar use, so all three light up together.
const _nextUpWindow = Duration(seconds: 32);

/// The floating window's version of the fullscreen next-up card: during the
/// last ~30 seconds a skip button appears in the bottom-right corner with the
/// countdown drawn around it, and the next episode starts by itself when the
/// credits run out.
///
/// Built from the look's own button over the picture rather than the slim
/// text strip - that strip exists because a PiP window can't take a tap, and
/// this one can. It steps aside while the controls are up, since those carry
/// their own skip button.
class _FloatingNextUp extends ConsumerStatefulWidget {
  const _FloatingNextUp({required this.height, required this.showControls});

  /// The window's own height, so the button matches the controls that share it.
  final double height;
  final bool showControls;

  @override
  ConsumerState<_FloatingNextUp> createState() => _FloatingNextUpState();
}

class _FloatingNextUpState extends ConsumerState<_FloatingNextUp> {
  /// The item an auto-advance already fired for, so two position ticks at the
  /// very end can't queue the next episode twice.
  String? _advancedFromId;

  @override
  Widget build(BuildContext context) {
    final nextVideo = ref.watchEveryCopy(playBackModel, (value) => value?.nextVideo);
    final autoNext = ref.watch(videoPlayerSettingsProvider.select((value) => value.nextVideoType));

    ref.listen(mediaPlaybackProvider.select((s) => s.position), (previous, next) {
      if (nextVideo == null || autoNext == AutoNextType.off) return;
      final model = ref.read(mediaPlaybackProvider);
      if (model.duration < const Duration(seconds: 40) || !model.playing) return;
      final currentId = ref.read(playBackModel)?.item.id;
      if (currentId == null || currentId == _advancedFromId) return;
      if (model.duration - next < const Duration(milliseconds: 750)) {
        _advancedFromId = currentId;
        unawaited(ref.read(autoAdvanceGateProvider).nextByItself());
      }
    });

    if (nextVideo == null || autoNext == AutoNextType.off) return const SizedBox.shrink();

    final remaining = ref.watch(
      mediaPlaybackProvider.select((s) {
        if (s.duration < const Duration(seconds: 40)) return null;
        final left = s.duration - s.position;
        return left < _nextUpWindow ? left : null;
      }),
    );
    // The listener above still has to run, so bail out on the widget rather
    // than before watching.
    if (remaining == null || widget.showControls) return const SizedBox.shrink();

    final touch = AdaptiveLayout.inputDeviceOf(context) != InputDevice.pointer;
    final pad = (widget.height * 0.06).clamp(6.0, 14.0);
    // Same diameter as the window's dock/close buttons, so the corners of the
    // window all carry controls of one size.
    final size = (widget.height * 0.22).clamp(touch ? 26.0 : 20.0, 40.0);
    final stroke = (size * 0.1).clamp(2.0, 3.5);
    // The ring sits outside the button with a hairline of black between them,
    // which is what keeps it readable over a bright frame of video.
    final ring = size + stroke * 3;

    return Align(
      alignment: Alignment.bottomRight,
      child: Padding(
        // Clears the progress hairline along the bottom edge.
        padding: EdgeInsets.only(right: pad, bottom: pad + 4),
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.7, end: 1),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutBack,
          builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
          child: SizedBox.square(
            dimension: ring,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox.square(
                  dimension: ring - stroke,
                  child: LookSpinner(color: Theme.of(context).colorScheme.primary),
                ),
                // The episode's name lives in the tooltip: at this size the
                // strip's line of text was unreadable anyway.
                MediaControlsTheme(
                  child: LookButton(
                    role: LookRole.secondary,
                    overMedia: true,
                    tooltip:
                        "${context.localized.upNext}: ${nextVideo.detailedName(context.localized) ?? nextVideo.title}",
                    width: size,
                    height: size,
                    padding: EdgeInsets.zero,
                    onTap: () => ref.read(videoPlayerProvider).loadNextVideo(),
                    child: Icon(IconsaxPlusLinear.next, size: size * 0.52),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The window's skip-intro (or recap, commercial, preview) button, in the
/// full player's style, in the bottom-left corner. It stays when the controls
/// come up - the controls have no skip of their own - and rises above their
/// bottom row so it does not cover the time.
class _FloatingSegmentSkip extends StatelessWidget {
  const _FloatingSegmentSkip({required this.width, required this.height, required this.lift, this.hidden = false});

  final double width;
  final double height;

  /// How far to stand above the bottom edge for the controls' bottom row.
  final double lift;

  /// The controls' single row is up and carries the skip itself.
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    final pad = (height * 0.06).clamp(6.0, 14.0);
    final scale = (height / 200).clamp(0.7, 1.0);

    if (hidden) return const SizedBox.shrink();
    return MinimizedSegmentSkip(
      builder: (context, segment, skip, dimmed) => AnimatedPadding(
        duration: const Duration(milliseconds: 125),
        // Clears the progress line along the bottom edge.
        padding: EdgeInsets.only(left: pad, bottom: pad + 4 + lift),
        child: Align(
          alignment: Alignment.bottomLeft,
          child: MinimizedSkipButton(
            segment: segment,
            onSkip: skip,
            dimmed: dimmed,
            // The glyph alone in a window too narrow for the words.
            compact: width < 260,
            scale: scale,
            // Never more than half the window: a long segment name would
            // otherwise run under the next-up button.
            maxWidth: width * 0.5,
            overMedia: true,
          ),
        ),
      ),
    );
  }
}

/// The full player's progress line along the window's bottom edge: 2 px
/// while the controls are down, 4 px with its knob while they are up.
class _FloatingVideoWindowProgress extends ConsumerStatefulWidget {
  const _FloatingVideoWindowProgress({required this.controlsUp, required this.onHold});

  final bool controlsUp;

  /// Keeps the controls up while a drag is on (the pointer may leave the
  /// window on the way).
  final ValueChanged<bool> onHold;

  /// How tall the grab strip is with the controls up: more than the line, so
  /// it is easy to hit, and no more, so a drag a little higher still moves
  /// the window.
  static const double grabHeight = 22;

  @override
  ConsumerState<_FloatingVideoWindowProgress> createState() => _FloatingVideoWindowProgressState();
}

class _FloatingVideoWindowProgressState extends ConsumerState<_FloatingVideoWindowProgress> {
  /// Where a drag has the knob, as a fraction, until it lets go.
  double? _dragging;

  double _fractionAt(double dx) {
    final width = (context.size?.width ?? 1).clamp(1.0, double.infinity);
    return (dx / width).clamp(0.0, 1.0);
  }

  void _seek(double fraction) {
    final duration = ref.read(mediaPlaybackProvider).duration;
    if (duration <= Duration.zero) return;
    ref.read(videoPlayerProvider.notifier).userSeek(duration * fraction);
  }

  @override
  Widget build(BuildContext context) {
    final playback = ref.watch(
      mediaPlaybackProvider.select(
        (value) =>
            (position: value.position, duration: value.duration, buffer: value.buffer),
      ),
    );
    final segments = ref.watch(playBackModel.select((value) => value?.mediaSegments?.segments)) ?? const [];
    final dragging = _dragging;
    final line = MinimizedProgressLine(
      // Under a drag the knob follows the finger or the mouse; the film seeks
      // where it is let go.
      position: dragging == null ? playback.position : playback.duration * dragging,
      duration: playback.duration,
      buffer: playback.buffer,
      buffering: ref.watch(playbackLoadingProvider),
      segments: segments,
      thickness: widget.controlsUp ? 4 : 2,
      knob: widget.controlsUp,
    );
    if (!widget.controlsUp) return line;
    // With the controls up the line can be scrubbed, as the full player's
    // bar: a click seeks there, a drag along it moves the knob. It used to
    // show the knob and do nothing, the window taking the drag as a move.
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (details) => _seek(_fractionAt(details.localPosition.dx)),
        // Deeper than the window's own drag, so it wins a drag that starts here.
        onHorizontalDragStart: (details) {
          widget.onHold(true);
          setState(() => _dragging = _fractionAt(details.localPosition.dx));
        },
        onHorizontalDragUpdate: (details) => setState(() => _dragging = _fractionAt(details.localPosition.dx)),
        onHorizontalDragEnd: (_) {
          final at = _dragging;
          setState(() => _dragging = null);
          widget.onHold(false);
          if (at != null) _seek(at);
        },
        onHorizontalDragCancel: () {
          setState(() => _dragging = null);
          widget.onHold(false);
        },
        child: SizedBox(
          height: _FloatingVideoWindowProgress.grabHeight,
          child: Align(alignment: Alignment.bottomCenter, child: line),
        ),
      ),
    );
  }
}
