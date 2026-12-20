import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'pgs_layout.dart';
import 'pgs_parser.dart';
import 'pgs_timeline.dart';

/// Reads a PGS stream off the UI thread (see [PgsParser.parse]): a film's
/// subtitles are tens of megabytes. On the web, where there are no
/// isolates, it runs in place: step a [PgsParse] there instead.
Future<PgsTimeline> parsePgsInBackground(Uint8List bytes) => compute(_parse, bytes);

PgsTimeline _parse(Uint8List bytes) => PgsParser.parse(bytes);

List<PgsBitmap> _decodeSet(PgsDisplaySet set) => set.decode(premultiplied: true);

/// Where the video is, in [overlay]'s own coordinates, asked for every time
/// the subtitles are painted; null when it is not known.
typedef PgsVideoRectResolver = Rect? Function(RenderBox overlay);

/// Draws the PGS subtitles of [timeline] at [position], over a video.
///
/// Only the display set on screen and the one after it are decoded and held
/// as images; the rest of the timeline stays encoded. Decoding happens off
/// the UI thread.
class PgsSubtitleView extends StatefulWidget {
  const PgsSubtitleView({
    required this.timeline,
    required this.position,
    this.videoRect,
    this.videoRectChanges,
    this.lift = 0,
    this.keepClearBottom = 0,
    this.padding = EdgeInsets.zero,
    this.filterQuality = FilterQuality.medium,
    this.decodeInBackground = true,
    super.key,
  });

  final PgsTimeline timeline;

  /// Where in the stream the video is. The subtitles change as it does, so
  /// it should change at the moments [PgsTimeline.nextChangeAfter] names.
  final ValueListenable<Duration> position;

  /// Where the video is shown inside this widget. Without it the whole
  /// widget is taken as the video, with the canvas fitted in.
  final PgsVideoRectResolver? videoRect;

  /// Fires when what [videoRect] answers may have changed.
  final Listenable? videoRectChanges;

  /// See [pgsPlaceObjects].
  final double lift;
  final double keepClearBottom;

  /// What the subtitles keep clear of at the edges of this widget.
  final EdgeInsets padding;

  final FilterQuality filterQuality;

  /// Off for tests that cannot wait on an isolate.
  final bool decodeInBackground;

  @override
  State<PgsSubtitleView> createState() => _PgsSubtitleViewState();
}

/// A display set's pictures, as images.
class _Decoded {
  _Decoded(this.index);

  final int index;
  List<PgsPlacedImage>? images;
  bool dropped = false;

  void dispose() {
    dropped = true;
    for (final image in images ?? const <PgsPlacedImage>[]) {
      image.image.dispose();
    }
    images = null;
  }
}

/// A picture of a display set, ready to draw: where it goes in canvas pixels.
class PgsPlacedImage {
  const PgsPlacedImage(this.image, this.rect);
  final ui.Image image;
  final Rect rect;
}

class _PgsSubtitleViewState extends State<PgsSubtitleView> {
  final Map<int, _Decoded> _decoded = {};
  int _shown = -1;
  List<PgsPlacedImage> _images = const [];
  Size _canvas = Size.zero;
  bool _stretch = false;

  @override
  void initState() {
    super.initState();
    widget.position.addListener(_update);
    _update();
  }

  @override
  void didUpdateWidget(PgsSubtitleView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.position != widget.position) {
      oldWidget.position.removeListener(_update);
      widget.position.addListener(_update);
    }
    if (!identical(oldWidget.timeline, widget.timeline)) {
      _dropAll();
      _shown = -1;
      _images = const [];
      _update();
    }
  }

  @override
  void dispose() {
    widget.position.removeListener(_update);
    _dropAll();
    super.dispose();
  }

  void _dropAll() {
    for (final decoded in _decoded.values) {
      decoded.dispose();
    }
    _decoded.clear();
  }

  void _update() {
    final timeline = widget.timeline;
    final position = widget.position.value;
    final index = timeline.indexAt(position);
    final next = index >= 0 ? (index + 1 < timeline.sets.length ? index + 1 : -1) : timeline.nextIndexAfter(position);
    // Only what is on screen and what comes next are kept.
    final keep = {index, next}..remove(-1);
    for (final stale in _decoded.keys.where((key) => !keep.contains(key)).toList()) {
      _decoded.remove(stale)!.dispose();
    }
    for (final wanted in keep) {
      if (!_decoded.containsKey(wanted)) _startDecode(wanted);
    }
    if (index == _shown) return;
    _shown = index;
    _showDecoded();
  }

  void _showDecoded() {
    final images = _shown < 0 ? null : _decoded[_shown]?.images;
    final set = _shown < 0 ? null : widget.timeline.sets[_shown];
    setState(() {
      _images = images ?? const [];
      if (set != null) {
        _canvas = Size(set.canvasWidth.toDouble(), set.canvasHeight.toDouble());
        _stretch = set.stretchToVideo;
      }
    });
  }

  void _startDecode(int index) {
    final decoded = _Decoded(index);
    _decoded[index] = decoded;
    final set = widget.timeline.sets[index];
    unawaited(_decode(set, decoded));
  }

  Future<void> _decode(PgsDisplaySet set, _Decoded decoded) async {
    try {
      final bitmaps = widget.decodeInBackground ? await compute(_decodeSet, set) : _decodeSet(set);
      final images = <PgsPlacedImage>[];
      for (final bitmap in bitmaps) {
        if (decoded.dropped) break;
        final image = await _toImage(bitmap);
        images.add(
          PgsPlacedImage(
            image,
            Rect.fromLTWH(bitmap.x.toDouble(), bitmap.y.toDouble(), bitmap.width.toDouble(), bitmap.height.toDouble()),
          ),
        );
      }
      if (decoded.dropped || !mounted) {
        for (final image in images) {
          image.image.dispose();
        }
        return;
      }
      decoded.images = images;
      if (decoded.index == _shown) _showDecoded();
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'pgs_subtitles',
          context: ErrorDescription('decoding a PGS display set'),
        ),
      );
    }
  }

  static Future<ui.Image> _toImage(PgsBitmap bitmap) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bitmap.rgba);
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: bitmap.width,
      height: bitmap.height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    try {
      final codec = await descriptor.instantiateCodec();
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
      buffer.dispose();
    }
  }

  @override
  Widget build(BuildContext context) => _PgsPaint(
    images: _images,
    canvas: _canvas,
    stretch: _stretch,
    videoRect: widget.videoRect,
    videoRectChanges: widget.videoRectChanges,
    lift: widget.lift,
    keepClearBottom: widget.keepClearBottom,
    padding: widget.padding,
    filterQuality: widget.filterQuality,
  );
}

class _PgsPaint extends LeafRenderObjectWidget {
  const _PgsPaint({
    required this.images,
    required this.canvas,
    required this.stretch,
    required this.videoRect,
    required this.videoRectChanges,
    required this.lift,
    required this.keepClearBottom,
    required this.padding,
    required this.filterQuality,
  });

  final List<PgsPlacedImage> images;
  final Size canvas;
  final bool stretch;
  final PgsVideoRectResolver? videoRect;
  final Listenable? videoRectChanges;
  final double lift;
  final double keepClearBottom;
  final EdgeInsets padding;
  final FilterQuality filterQuality;

  @override
  RenderPgsSubtitles createRenderObject(BuildContext context) => RenderPgsSubtitles(
    images: images,
    canvas: canvas,
    stretch: stretch,
    videoRect: videoRect,
    videoRectChanges: videoRectChanges,
    lift: lift,
    keepClearBottom: keepClearBottom,
    padding: padding,
    filterQuality: filterQuality,
  );

  @override
  void updateRenderObject(BuildContext context, RenderPgsSubtitles renderObject) {
    renderObject
      ..images = images
      ..canvas = canvas
      ..stretch = stretch
      ..videoRect = videoRect
      ..videoRectChanges = videoRectChanges
      ..lift = lift
      ..keepClearBottom = keepClearBottom
      ..padding = padding
      ..filterQuality = filterQuality;
  }
}

/// Paints placed PGS pictures. Fills its parent and takes no touches.
class RenderPgsSubtitles extends RenderBox {
  RenderPgsSubtitles({
    required List<PgsPlacedImage> images,
    required Size canvas,
    bool stretch = false,
    PgsVideoRectResolver? videoRect,
    Listenable? videoRectChanges,
    double lift = 0,
    double keepClearBottom = 0,
    EdgeInsets padding = EdgeInsets.zero,
    FilterQuality filterQuality = FilterQuality.medium,
  }) : _images = images,
       _canvas = canvas,
       _stretch = stretch,
       _videoRect = videoRect,
       _videoRectChanges = videoRectChanges,
       _lift = lift,
       _keepClearBottom = keepClearBottom,
       _padding = padding,
       _filterQuality = filterQuality;

  List<PgsPlacedImage> _images;
  List<PgsPlacedImage> get images => _images;
  set images(List<PgsPlacedImage> value) {
    if (identical(value, _images)) return;
    _images = value;
    markNeedsPaint();
  }

  Size _canvas;
  set canvas(Size value) {
    if (value == _canvas) return;
    _canvas = value;
    markNeedsPaint();
  }

  /// See PgsDisplaySet.stretchToVideo.
  bool _stretch;
  set stretch(bool value) {
    if (value == _stretch) return;
    _stretch = value;
    markNeedsPaint();
  }

  PgsVideoRectResolver? _videoRect;
  set videoRect(PgsVideoRectResolver? value) {
    if (value == _videoRect) return;
    _videoRect = value;
    markNeedsPaint();
  }

  Listenable? _videoRectChanges;
  set videoRectChanges(Listenable? value) {
    if (value == _videoRectChanges) return;
    if (attached) _videoRectChanges?.removeListener(markNeedsPaint);
    _videoRectChanges = value;
    if (attached) _videoRectChanges?.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  double _lift;
  set lift(double value) {
    if (value == _lift) return;
    _lift = value;
    markNeedsPaint();
  }

  double _keepClearBottom;
  set keepClearBottom(double value) {
    if (value == _keepClearBottom) return;
    _keepClearBottom = value;
    markNeedsPaint();
  }

  EdgeInsets _padding;
  set padding(EdgeInsets value) {
    if (value == _padding) return;
    _padding = value;
    markNeedsPaint();
  }

  FilterQuality _filterQuality;
  set filterQuality(FilterQuality value) {
    if (value == _filterQuality) return;
    _filterQuality = value;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _videoRectChanges?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _videoRectChanges?.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  bool hitTestSelf(Offset position) => false;

  /// Where the pictures are drawn, in this box's coordinates.
  @visibleForTesting
  List<Rect> placedRects() {
    if (_images.isEmpty || !hasSize) return const [];
    final box = Offset.zero & size;
    final video = _videoRect?.call(this) ?? _fitted(box);
    return pgsPlaceObjects(
      canvas: _canvas,
      videoRect: video,
      objects: [for (final image in _images) image.rect],
      bounds: _padding.deflateRect(box),
      lift: _lift,
      keepClearBottom: _keepClearBottom,
      stretch: _stretch,
    );
  }

  Rect _fitted(Rect box) {
    if (_canvas.isEmpty) return box;
    final fitted = applyBoxFit(BoxFit.contain, _canvas, box.size).destination;
    return Alignment.center.inscribe(fitted, box);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final rects = placedRects();
    if (rects.isEmpty) return;
    final canvas = context.canvas;
    final paint = Paint()..filterQuality = _filterQuality;
    for (var i = 0; i < rects.length; i++) {
      final image = _images[i].image;
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        rects[i].shift(offset),
        paint,
      );
    }
  }
}
