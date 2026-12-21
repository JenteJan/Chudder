import 'dart:typed_data';

import 'pgs_palette.dart';
import 'pgs_rle.dart';

/// A decoded picture, placed on the presentation canvas.
class PgsBitmap {
  const PgsBitmap({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.rgba,
    required this.premultiplied,
    this.forced = false,
  });

  /// Where the picture's top left corner goes, in canvas pixels.
  final int x;
  final int y;
  final int width;
  final int height;

  /// Four bytes a pixel, red, green, blue, alpha, row after row.
  final Uint8List rgba;

  /// Whether the colours are premultiplied by alpha.
  final bool premultiplied;

  /// Whether the disc marks this picture as one to show even with subtitles
  /// off (a forced subtitle, for dialogue in another language).
  final bool forced;
}

/// One picture of a display set: an object, cropped, at a place on the
/// canvas, in the colours of a palette. Kept encoded until it is drawn.
class PgsObjectPlacement {
  PgsObjectPlacement({
    required this.objectId,
    required this.windowId,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.cropX,
    required this.cropY,
    required this.objectWidth,
    required this.objectHeight,
    required this.rle,
    required this.palette,
    this.forced = false,
  });

  final int objectId;
  final int windowId;

  /// Where the visible part of the object goes on the canvas.
  final int x;
  final int y;

  /// The size of the visible part: the whole object, or the part the
  /// composition crops it to.
  final int width;
  final int height;

  /// Where the visible part starts inside the object.
  final int cropX;
  final int cropY;

  final int objectWidth;
  final int objectHeight;

  /// The object's run-length encoded picture.
  final Uint8List rle;
  final PgsPalette palette;
  final bool forced;

  /// One palette index per pixel. DVD subpictures use interlaced fields.
  Uint8List decodeIndices() => decodePgsRle(rle, objectWidth, objectHeight);

  /// Decodes the visible part to RGBA.
  PgsBitmap decode({bool premultiplied = true}) {
    final indices = decodeIndices();
    final words = palette.toRgbaWords(premultiplied: premultiplied);
    final rgba = Uint8List(width * height * 4);
    if (Endian.host == Endian.little) {
      final out = rgba.buffer.asUint32List();
      for (var row = 0; row < height; row++) {
        final from = (cropY + row) * objectWidth + cropX;
        final to = row * width;
        for (var col = 0; col < width; col++) {
          out[to + col] = words[indices[from + col]];
        }
      }
    } else {
      for (var row = 0; row < height; row++) {
        final from = (cropY + row) * objectWidth + cropX;
        for (var col = 0; col < width; col++) {
          final word = words[indices[from + col]];
          final at = (row * width + col) * 4;
          rgba[at] = word & 0xff;
          rgba[at + 1] = (word >> 8) & 0xff;
          rgba[at + 2] = (word >> 16) & 0xff;
          rgba[at + 3] = word >>> 24;
        }
      }
    }
    return PgsBitmap(
      x: x,
      y: y,
      width: width,
      height: height,
      rgba: rgba,
      premultiplied: premultiplied,
      forced: forced,
    );
  }

  /// Whether both draw the same picture in the same place: the repeats an
  /// acquisition point sends of what is already on screen.
  bool samePictureAs(PgsObjectPlacement other) {
    if (x != other.x ||
        y != other.y ||
        width != other.width ||
        height != other.height ||
        cropX != other.cropX ||
        cropY != other.cropY ||
        objectWidth != other.objectWidth ||
        objectHeight != other.objectHeight ||
        forced != other.forced ||
        rle.length != other.rle.length) {
      return false;
    }
    if (!palette.sameColorsAs(other.palette)) return false;
    if (identical(rle, other.rle)) return true;
    for (var i = 0; i < rle.length; i++) {
      if (rle[i] != other.rle[i]) return false;
    }
    return true;
  }
}

/// What is on screen from [start] until [end]: zero or more pictures on a
/// canvas of [canvasWidth] by [canvasHeight].
class PgsDisplaySet {
  PgsDisplaySet({
    required this.start,
    required this.end,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.objects,
    this.stretchToVideo = false,
  });

  final Duration start;

  /// When the next display set replaces this one; null when nothing does.
  final Duration? end;

  /// The presentation size the positions are counted in: the video the disc
  /// was authored for, which is not always the video that plays (an encode
  /// with the black bars cropped off keeps the disc's 1920x1080 canvas).
  final int canvasWidth;
  final int canvasHeight;

  final List<PgsObjectPlacement> objects;

  /// Whether the canvas covers the video's picture exactly, whatever their
  /// shapes: a DVD's subpictures are drawn on the video's storage frame
  /// (720x480 or 720x576), which is shown at the video's display aspect,
  /// 4:3 or 16:9 - and on any re-encode of it, at any size. mpv stretches
  /// them over the picture the same way. Otherwise the canvas keeps its
  /// own shape (see pgsCanvasRect).
  final bool stretchToVideo;

  bool get isEmpty => objects.isEmpty;

  /// Whether every picture of the set is a forced one.
  bool get forced => objects.isNotEmpty && objects.every((object) => object.forced);

  bool contains(Duration time) => time >= start && (end == null || time < end!);

  /// Decodes every picture of the set.
  List<PgsBitmap> decode({bool premultiplied = true}) => [
    for (final object in objects) object.decode(premultiplied: premultiplied),
  ];

  PgsDisplaySet _until(Duration? end) => PgsDisplaySet(
    start: start,
    end: end,
    canvasWidth: canvasWidth,
    canvasHeight: canvasHeight,
    objects: objects,
    stretchToVideo: stretchToVideo,
  );

  bool _samePicturesAs(PgsDisplaySet other) {
    if (canvasWidth != other.canvasWidth ||
        canvasHeight != other.canvasHeight ||
        stretchToVideo != other.stretchToVideo) {
      return false;
    }
    if (objects.length != other.objects.length) return false;
    for (var i = 0; i < objects.length; i++) {
      if (!objects[i].samePictureAs(other.objects[i])) return false;
    }
    return true;
  }
}

/// The subtitles of a whole stream: what is shown when, in order, with no
/// two display sets overlapping and none of them empty.
class PgsTimeline {
  PgsTimeline(this.sets);

  final List<PgsDisplaySet> sets;

  bool get isEmpty => sets.isEmpty;

  /// The canvas of the first display set; null for a stream with none.
  (int, int)? get canvasSize => sets.isEmpty ? null : (sets.first.canvasWidth, sets.first.canvasHeight);

  /// What is known for certain of a stream read only as far as it has been
  /// downloaded: without a last set that nothing has ended yet. Its end is
  /// in the part still to come, and shown until then it would stay on
  /// screen past the end of what was read, however far that is.
  PgsTimeline get settled =>
      sets.isEmpty || sets.last.end != null ? this : PgsTimeline(sets.sublist(0, sets.length - 1));

  /// The index of the display set on screen at [time], or -1 for none.
  int indexAt(Duration time) {
    final i = _lastStartingBy(time);
    if (i < 0) return -1;
    return sets[i].contains(time) ? i : -1;
  }

  PgsDisplaySet? at(Duration time) {
    final i = indexAt(time);
    return i < 0 ? null : sets[i];
  }

  /// The index of the first display set that starts after [time], or -1.
  int nextIndexAfter(Duration time) {
    final i = _lastStartingBy(time) + 1;
    return i < sets.length ? i : -1;
  }

  /// The first moment after [time] at which what is on screen changes, or
  /// null when nothing will any more.
  Duration? nextChangeAfter(Duration time) {
    final current = indexAt(time);
    final next = nextIndexAfter(time);
    final nextStart = next < 0 ? null : sets[next].start;
    final end = current < 0 ? null : sets[current].end;
    if (end == null) return nextStart;
    if (nextStart == null) return end;
    return end < nextStart ? end : nextStart;
  }

  /// The last display set to start at or before [time], by binary search.
  int _lastStartingBy(Duration time) {
    var low = 0, high = sets.length - 1, found = -1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      if (sets[mid].start <= time) {
        found = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return found;
  }
}

/// Builds a [PgsTimeline] out of display sets as they come, each shown until
/// the next one starts: a set with no pictures is how a stream clears the
/// screen. A set that repeats what is already shown - an acquisition point,
/// which a disc sends so a player that jumped in can pick up - only carries
/// it on, so the picture is not taken down and decoded again.
class PgsTimelineBuilder {
  PgsTimelineBuilder({this.mergeRepeats = true});

  final bool mergeRepeats;
  final List<PgsDisplaySet> _sets = [];

  /// Whether the last set added is still on screen.
  bool _open = false;

  void add(Duration start, int canvasWidth, int canvasHeight, List<PgsObjectPlacement> objects) {
    if (_open) {
      final last = _sets.last;
      if (start < last.start) {
        // Out of order: a broken stream. Nothing sensible to end it with.
        return;
      }
      final candidate = PgsDisplaySet(
        start: start,
        end: null,
        canvasWidth: canvasWidth,
        canvasHeight: canvasHeight,
        objects: objects,
      );
      if (objects.isNotEmpty && mergeRepeats && last._samePicturesAs(candidate)) return;
      if (start == last.start) {
        // Replaced before it was ever on screen.
        _sets.removeLast();
      } else {
        _sets[_sets.length - 1] = last._until(start);
      }
      _open = false;
    }
    if (objects.isEmpty) return;
    if (_sets.isNotEmpty && start < _sets.last.start) return;
    _sets.add(
      PgsDisplaySet(
        start: start,
        end: null,
        canvasWidth: canvasWidth,
        canvasHeight: canvasHeight,
        objects: List.unmodifiable(objects),
      ),
    );
    _open = true;
  }

  PgsTimeline build() => PgsTimeline(List.unmodifiable(_sets));
}
