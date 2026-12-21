import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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

class _TrickPlayImageState extends ConsumerState<TrickPlayImage> {
  ui.Image? image;
  late TrickPlayModel model = widget.trickPlay;
  late Duration time = widget.position ?? Duration.zero;
  late Offset currentOffset = const Offset(0, 0);
  String? currentUrl;

  bool _isMounted = true;

  @override
  void initState() {
    super.initState();
    loadImage();
  }

  @override
  void dispose() {
    image?.dispose();
    _isMounted = false;
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant TrickPlayImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.position?.inMilliseconds != widget.position?.inMilliseconds) {
      time = widget.position ?? Duration.zero;
      model = widget.trickPlay;
      loadImage();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      child: image != null
          ? CustomPaint(
              painter: _TrickPlayPainter(image!, currentOffset, widget.trickPlay),
            )
          : const SizedBox.shrink(),
    );
  }

  Future<void> loadImage() async {
    if (!_isMounted) return;
    if (model.images.isEmpty) return;
    final newUrl = model.getTile(time);
    currentOffset = model.offset(time);
    if (newUrl != currentUrl) {
      currentUrl = newUrl;
      final tempUrl = currentUrl;
      if (tempUrl == null) return;
      if (tempUrl.startsWith('http')) {
        await loadNetworkImage(tempUrl);
      } else {
        await loadFileImage(tempUrl);
      }
    }
  }

  Future<void> loadNetworkImage(String url) async {
    final http.Response response = await recyclableHttpClient.get(Uri.parse(url));
    if (response.statusCode == 200) {
      final Uint8List bytes = response.bodyBytes;
      final ui.Codec codec = await ui.instantiateImageCodec(bytes);
      final ui.FrameInfo frameInfo = await codec.getNextFrame();
      _show(frameInfo.image, url);
    } else {
      throw Exception('Failed to load network image');
    }
  }

  Future<void> loadFileImage(String path) async {
    final Uint8List bytes = await File(path).readAsBytes();
    final ui.Codec codec = await ui.instantiateImageCodec(bytes);
    final ui.FrameInfo frameInfo = await codec.getNextFrame();
    _show(frameInfo.image, path);
  }

  /// Puts [decoded], the sheet at [url], on screen - unless the preview has
  /// moved on to another sheet while it loaded, or is gone. A sheet is a grid
  /// of frames at full size, megabytes each: the one it replaces is let go of
  /// at once rather than whenever the collector gets to it.
  void _show(ui.Image decoded, String url) {
    if (!_isMounted || url != currentUrl) {
      decoded.dispose();
      return;
    }
    final previous = image;
    setState(() => image = decoded);
    previous?.dispose();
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
