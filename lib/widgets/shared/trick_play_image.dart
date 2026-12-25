import 'dart:async';
import 'dart:developer';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/models/items/trick_play_model.dart';
import 'package:chudder/util/recyclable_http_client.dart';

class TrickPlayImage extends ConsumerStatefulWidget {
  final TrickPlayModel trickPlay;
  final Duration? position;

  const TrickPlayImage(this.trickPlay, {this.position, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _TrickPlayImageState();
}

/// The last few sheets as the server sent them. Scrubbing goes back and forth
/// round one spot, and the preview is gone between two scrubs: each time it
/// came back, its sheet was downloaded again.
class TrickPlaySheets {
  static const _maxSheets = 4;
  static const _maxBytes = 4 << 20;

  @visibleForTesting
  static Future<http.Response> Function(Uri url) fetch = recyclableHttpClient.get;

  static final Map<String, Uint8List> _kept = {};
  static final Map<String, Future<Uint8List>> _coming = {};

  @visibleForTesting
  static void clear() => _kept.clear();

  static bool has(String url) => _kept.containsKey(url);

  static Future<Uint8List> get(String url) {
    final kept = _kept.remove(url);
    if (kept != null) return SynchronousFuture(_kept[url] = kept);
    // Without a body the removed future is what [whenComplete] waits for: itself.
    return _coming[url] ??= _download(url).whenComplete(() {
      _coming.remove(url);
    });
  }

  static Future<Uint8List> _download(String url) async {
    final response = await fetch(Uri.parse(url));
    if (response.statusCode != 200) throw Exception('Trickplay sheet: ${response.statusCode}');
    final bytes = response.bodyBytes;
    _kept[url] = bytes;
    while (_kept.length > _maxSheets || _kept.values.fold(0, (sum, sheet) => sum + sheet.length) > _maxBytes) {
      _kept.remove(_kept.keys.first);
    }
    return bytes;
  }
}

/// A sheet on screen, and which of its frames.
typedef _Shown = ({ui.Image image, String url, TrickPlayModel model, Offset offset});

class _TrickPlayImageState extends ConsumerState<TrickPlayImage> {
  _Shown? _shown;

  /// The sheet the preview is at, on screen or on its way.
  String? _wanted;
  Timer? _passing;

  String? _failedUrl;
  DateTime? _failedAt;

  /// How long the preview stays on a sheet before that is downloaded: a sweep
  /// through the film passes most of them.
  static const _passingTime = Duration(milliseconds: 80);

  static const _retryAfter = Duration(seconds: 2);

  Duration get _time => widget.position ?? Duration.zero;

  @override
  void initState() {
    super.initState();
    _goToSheet();
  }

  @override
  void dispose() {
    _passing?.cancel();
    _shown?.image.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant TrickPlayImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.position?.inMilliseconds != widget.position?.inMilliseconds ||
        !identical(oldWidget.trickPlay, widget.trickPlay)) {
      _goToSheet();
    }
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    return Container(
      child: shown != null
          ? CustomPaint(
              painter: _TrickPlayPainter(shown.image, shown.offset, shown.model),
            )
          : const SizedBox.shrink(),
    );
  }

  /// Shows the frame at the position, or gets the sheet it is on; until that
  /// is there the last frame stays, rather than another one of the old sheet.
  void _goToSheet() {
    final model = widget.trickPlay;
    if (model.images.isEmpty) return;
    final url = model.getTile(_time);
    final shown = _shown;
    if (url != null && url == shown?.url) {
      _passing?.cancel();
      _wanted = url;
      _shown = (image: shown!.image, url: url, model: model, offset: model.offset(_time));
      return;
    }
    if (url == _wanted) return;
    if (url == _failedUrl && clock.now().difference(_failedAt!) < _retryAfter) return;
    _passing?.cancel();
    _wanted = url;
    if (url == null) return;
    if (shown == null || !url.startsWith('http') || TrickPlaySheets.has(url)) {
      unawaited(_load(url));
    } else {
      _passing = Timer(_passingTime, () => _load(url));
    }
  }

  bool _stillWanted(String url) => mounted && url == _wanted;

  Future<void> _load(String url) async {
    try {
      final bytes = await (url.startsWith('http') ? TrickPlaySheets.get(url) : File(url).readAsBytes());
      if (!_stillWanted(url)) return;
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      _show(frame.image, url);
    } catch (error) {
      log('Trickplay sheet not shown: ${error.runtimeType}');
      if (!_stillWanted(url)) return;
      // Asked for again as the preview moves on.
      _wanted = null;
      _failedUrl = url;
      _failedAt = clock.now();
    }
  }

  /// Puts [decoded], the sheet at [url], on screen - unless the preview has
  /// moved on to another sheet while it loaded, or is gone. A sheet is a grid
  /// of frames at full size, megabytes each: the one it replaces is let go of
  /// at once rather than whenever the collector gets to it.
  void _show(ui.Image decoded, String url) {
    if (!_stillWanted(url)) {
      decoded.dispose();
      return;
    }
    final previous = _shown;
    final model = widget.trickPlay;
    setState(() => _shown = (image: decoded, url: url, model: model, offset: model.offset(_time)));
    previous?.image.dispose();
  }
}

class _TrickPlayPainter extends CustomPainter {
  final ui.Image image;
  final Offset offset;
  final TrickPlayModel model;

  _TrickPlayPainter(this.image, this.offset, this.model);

  @override
  void paint(Canvas canvas, Size size) {
    Rect srcRect = Rect.fromLTWH(
      offset.dx,
      offset.dy,
      model.width.toDouble(),
      model.height.toDouble(),
    );

    Paint paint = Paint();
    Rect dstRect = Rect.fromLTWH(0, 0, size.width, size.height);
    canvas.drawImageRect(image, srcRect, dstRect, paint);
  }

  // Another frame of the same sheet is another offset: never repainting left
  // the preview on the first frame it showed until the sheet changed.
  @override
  bool shouldRepaint(_TrickPlayPainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.offset != offset || oldDelegate.model != model;
}
