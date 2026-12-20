import 'dart:typed_data';

import 'pgs_palette.dart';
import 'pgs_timeline.dart';

/// Segment types of a PGS stream.
abstract final class PgsSegmentType {
  static const palette = 0x14;
  static const object = 0x15;
  static const presentation = 0x16;
  static const window = 0x17;
  static const end = 0x80;
}

/// Composition states of a presentation segment.
abstract final class PgsCompositionState {
  /// Changes to what is already on screen; objects and palettes carry on.
  static const normal = 0x00;

  /// A full description of the screen, sent again for a player joining here;
  /// objects and palettes carry on.
  static const acquisitionPoint = 0x40;

  /// A new start: every object, palette and window before it is gone.
  static const epochStart = 0x80;
}

/// Reads a Blu-ray PGS stream (a .sup file: the segments one after another,
/// each behind a 13 byte "PG" header) into a [PgsTimeline].
///
/// Only the layout is read here: the pictures stay run-length encoded, one
/// small copy per object, until [PgsObjectPlacement.decode] - a film's worth
/// of decoded subtitles would be gigabytes. The stream's own bytes are not
/// held on to.
class PgsParser {
  PgsParser._();

  /// Reads [bytes]. Damage is skipped over where it can be: a segment that
  /// does not start with "PG" is looked for further on, and a stream that is
  /// cut short ends where it was cut.
  ///
  /// [clipToWindows] cuts every picture to the window it is composed in, as
  /// the format says a player should. Off by default: FFmpeg (and so mpv
  /// and most players) ignore the windows, and a disc authored with a
  /// picture outside its window shows it everywhere else.
  static PgsTimeline parse(Uint8List bytes, {bool mergeRepeats = true, bool clipToWindows = false}) {
    final parse = PgsParse(bytes, mergeRepeats: mergeRepeats, clipToWindows: clipToWindows);
    for (final _ in parse.steps()) {}
    return parse.result;
  }

  /// The first place at or after [from], and before [until], where a
  /// segment header could start; null when there is none.
  static int? _resync(Uint8List bytes, int from, int until) {
    for (var i = from; i < until && i + 13 <= bytes.length; i++) {
      if (bytes[i] == 0x50 && bytes[i + 1] == 0x47 && _isSegmentType(bytes[i + 10])) return i;
    }
    return null;
  }

  static bool _isSegmentType(int type) =>
      type == PgsSegmentType.palette ||
      type == PgsSegmentType.object ||
      type == PgsSegmentType.presentation ||
      type == PgsSegmentType.window ||
      type == PgsSegmentType.end;

  /// A presentation timestamp (90 kHz) as a duration.
  static Duration ptsToDuration(int pts) => Duration(microseconds: pts * 100 ~/ 9);
}

/// [PgsParser.parse] a step at a time, for a caller with no isolate to run
/// it in (the web): each step reads one segment, or looks through at most
/// [_scanChunk] damaged bytes, so frames can be let in between. The
/// timeline is the same as [PgsParser.parse]'s.
class PgsParse {
  PgsParse(this._bytes, {bool mergeRepeats = true, bool clipToWindows = false})
    : _state = _ParserState(PgsTimelineBuilder(mergeRepeats: mergeRepeats), clipToWindows: clipToWindows);

  static const _scanChunk = 64 * 1024;

  final Uint8List _bytes;
  final _ParserState _state;

  /// Reads the stream, one segment per element; [result] is ready once the
  /// iteration ends.
  Iterable<void> steps() sync* {
    final bytes = _bytes;
    final data = ByteData.sublistView(bytes);
    var offset = 0;
    while (offset + 13 <= bytes.length) {
      if (bytes[offset] != 0x50 || bytes[offset + 1] != 0x47) {
        // Damage: look for the next segment further on.
        var from = offset + 1;
        while (true) {
          final until = from + _scanChunk < bytes.length ? from + _scanChunk : bytes.length;
          final found = PgsParser._resync(bytes, from, until);
          if (found != null || until >= bytes.length) {
            offset = found ?? bytes.length;
            break;
          }
          from = until;
          yield null;
        }
        continue;
      }
      final pts = data.getUint32(offset + 2);
      final type = bytes[offset + 10];
      final size = data.getUint16(offset + 11);
      final start = offset + 13;
      if (start + size > bytes.length) break;
      _state.segment(type, pts, Uint8List.sublistView(bytes, start, start + size));
      offset = start + size;
      yield null;
    }
  }

  /// The timeline read so far: all of it once [steps] has run to its end.
  PgsTimeline get result => _state.builder.build();
}

class _Object {
  _Object(this.width, this.height, this.rle);
  final int width;
  final int height;
  final Uint8List rle;
}

/// An object whose data is still arriving over several segments.
class _PendingObject {
  _PendingObject(this.id, this.width, this.height);
  final int id;
  final int width;
  final int height;
  final BytesBuilder data = BytesBuilder();
}

class _Window {
  const _Window(this.x, this.y, this.width, this.height);
  final int x, y, width, height;
}

class _CompositionObject {
  const _CompositionObject({
    required this.objectId,
    required this.windowId,
    required this.forced,
    required this.x,
    required this.y,
    this.crop,
  });

  final int objectId;
  final int windowId;
  final bool forced;
  final int x, y;

  /// x, y, width, height inside the object, when cropped.
  final (int, int, int, int)? crop;
}

class _Presentation {
  const _Presentation({
    required this.pts,
    required this.width,
    required this.height,
    required this.paletteId,
    required this.objects,
  });

  final int pts;
  final int width, height;
  final int paletteId;
  final List<_CompositionObject> objects;
}

class _ParserState {
  _ParserState(this.builder, {required this.clipToWindows});

  final PgsTimelineBuilder builder;
  final bool clipToWindows;

  final Map<int, _Object> _objects = {};
  final Map<int, _PendingObject> _pending = {};
  final Map<int, PgsPalette> _palettes = {};
  final Map<int, _Window> _windows = {};

  /// The presentation segment of the display set being read.
  _Presentation? _presentation;

  /// The canvas height last seen, for the palette's colour matrix.
  int _canvasHeight = 1080;

  void segment(int type, int pts, Uint8List body) {
    try {
      switch (type) {
        case PgsSegmentType.presentation:
          _readPresentation(pts, body);
        case PgsSegmentType.window:
          _readWindows(body);
        case PgsSegmentType.palette:
          _readPalette(body);
        case PgsSegmentType.object:
          _readObject(body);
        case PgsSegmentType.end:
          _endDisplaySet();
      }
    } on RangeError {
      // A segment shorter than its own fields say: skipped.
    }
  }

  void _readPresentation(int pts, Uint8List body) {
    final data = ByteData.sublistView(body);
    final width = data.getUint16(0);
    final height = data.getUint16(2);
    // 4: frame rate, 5-6: composition number.
    final state = body[7] & 0xc0;
    // 8: palette update flag - the objects below are drawn again in the
    // palette's new colours, which is what reading them again does anyway.
    final paletteId = body[9];
    final count = body[10];
    if (state == PgsCompositionState.epochStart) {
      _objects.clear();
      _pending.clear();
      _palettes.clear();
      _windows.clear();
    }
    _canvasHeight = height;
    final objects = <_CompositionObject>[];
    var at = 11;
    for (var i = 0; i < count; i++) {
      final objectId = data.getUint16(at);
      final windowId = body[at + 2];
      final flags = body[at + 3];
      final x = data.getUint16(at + 4);
      final y = data.getUint16(at + 6);
      at += 8;
      (int, int, int, int)? crop;
      if (flags & 0x80 != 0) {
        crop = (data.getUint16(at), data.getUint16(at + 2), data.getUint16(at + 4), data.getUint16(at + 6));
        at += 8;
      }
      objects.add(
        _CompositionObject(objectId: objectId, windowId: windowId, forced: flags & 0x40 != 0, x: x, y: y, crop: crop),
      );
    }
    _presentation = _Presentation(pts: pts, width: width, height: height, paletteId: paletteId, objects: objects);
  }

  void _readWindows(Uint8List body) {
    final data = ByteData.sublistView(body);
    final count = body[0];
    var at = 1;
    for (var i = 0; i < count; i++) {
      final id = body[at];
      _windows[id] = _Window(
        data.getUint16(at + 1),
        data.getUint16(at + 3),
        data.getUint16(at + 5),
        data.getUint16(at + 7),
      );
      at += 9;
    }
  }

  void _readPalette(Uint8List body) {
    final id = body[0];
    final version = body[1];
    final matrix = PgsColorMatrix.forHeight(_canvasHeight);
    final entries = <int, int>{};
    for (var at = 2; at + 5 <= body.length; at += 5) {
      // Stored as Y, Cr, Cb, alpha.
      entries[body[at]] = pgsYCbCrToArgb(body[at + 1], body[at + 3], body[at + 2], body[at + 4], matrix);
    }
    _palettes[id] = (_palettes[id] ?? PgsPalette.empty(id)).withEntries(version, entries);
  }

  void _readObject(Uint8List body) {
    final data = ByteData.sublistView(body);
    final id = data.getUint16(0);
    // 2: version.
    final sequence = body[3];
    final first = sequence & 0x80 != 0;
    final last = sequence & 0x40 != 0;
    _PendingObject? pending;
    if (first) {
      // 4-6: the length of the object data, its width and height included.
      final width = data.getUint16(7);
      final height = data.getUint16(9);
      pending = _PendingObject(id, width, height)..data.add(Uint8List.sublistView(body, 11));
      _pending[id] = pending;
    } else {
      pending = _pending[id];
      if (pending == null) return;
      pending.data.add(Uint8List.sublistView(body, 4));
    }
    if (last) {
      _pending.remove(id);
      if (pending.width > 0 && pending.height > 0) {
        _objects[id] = _Object(pending.width, pending.height, pending.data.takeBytes());
      }
    }
  }

  void _endDisplaySet() {
    final presentation = _presentation;
    _presentation = null;
    if (presentation == null) return;
    final placements = <PgsObjectPlacement>[];
    final palette = _palettes[presentation.paletteId];
    for (final composition in presentation.objects) {
      final object = _objects[composition.objectId];
      if (object == null || palette == null) continue;
      final placement = _place(composition, object, palette);
      if (placement != null) placements.add(placement);
    }
    builder.add(PgsParser.ptsToDuration(presentation.pts), presentation.width, presentation.height, placements);
  }

  /// The visible part of [object] as [composition] places it: cropped as it
  /// says, and to its window when [clipToWindows].
  PgsObjectPlacement? _place(_CompositionObject composition, _Object object, PgsPalette palette) {
    var cropX = 0, cropY = 0, width = object.width, height = object.height;
    final crop = composition.crop;
    if (crop != null) {
      cropX = crop.$1.clamp(0, object.width);
      cropY = crop.$2.clamp(0, object.height);
      width = crop.$3.clamp(0, object.width - cropX);
      height = crop.$4.clamp(0, object.height - cropY);
    }
    var x = composition.x, y = composition.y;
    final window = clipToWindows ? _windows[composition.windowId] : null;
    if (window != null) {
      final left = x < window.x ? window.x : x;
      final top = y < window.y ? window.y : y;
      final right = x + width < window.x + window.width ? x + width : window.x + window.width;
      final bottom = y + height < window.y + window.height ? y + height : window.y + window.height;
      if (right <= left || bottom <= top) return null;
      cropX += left - x;
      cropY += top - y;
      width = right - left;
      height = bottom - top;
      x = left;
      y = top;
    }
    if (width <= 0 || height <= 0) return null;
    return PgsObjectPlacement(
      objectId: composition.objectId,
      windowId: composition.windowId,
      x: x,
      y: y,
      width: width,
      height: height,
      cropX: cropX,
      cropY: cropY,
      objectWidth: object.width,
      objectHeight: object.height,
      rle: object.rle,
      palette: palette,
      forced: composition.forced,
    );
  }
}
