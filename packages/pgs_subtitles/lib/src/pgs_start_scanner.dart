import 'dart:typed_data';

import 'pgs_parser.dart';

/// When each picture of a PGS stream comes up, read as the bytes arrive:
/// the start times [PgsParser.parse] gives its display sets, without
/// keeping the stream or its pictures. Only the segment being read is held
/// (64 KB at most, a segment's size being 16 bits) and, per object, a hash
/// of its picture - so a Blu-ray track of tens of megabytes is read in a
/// few hundred kilobytes.
///
/// A set that repeats the pictures on screen (an acquisition point) is no
/// new start, as in [PgsParser.parse]; unlike it, neither is a set that
/// only recolours them (a fade): it is the same line.
class PgsStartScanner {
  /// Bytes not read yet: the start of a segment cut by the end of a chunk.
  Uint8List _carry = Uint8List(0);

  final List<Duration> _starts = [];

  /// The pictures of each object of the epoch, hashed, by object id.
  final Map<int, _ObjectSignature> _objects = {};
  final Map<int, _PendingObject> _pending = {};
  final Set<int> _palettes = {};

  /// The presentation of the display set being read.
  int? _pts;
  List<_Placement>? _placements;

  /// What the set last started shows, while it is on screen.
  List<Object>? _open;

  /// The start times found so far, in order.
  List<Duration> get starts => List.unmodifiable(_starts);

  /// Reads [chunk], the next bytes of the stream.
  void add(List<int> chunk) {
    final Uint8List bytes;
    if (_carry.isEmpty) {
      bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
    } else {
      bytes = Uint8List(_carry.length + chunk.length)
        ..setAll(0, _carry)
        ..setAll(_carry.length, chunk);
    }
    final data = ByteData.sublistView(bytes);
    var offset = 0;
    while (offset + 13 <= bytes.length) {
      if (bytes[offset] != 0x50 || bytes[offset + 1] != 0x47) {
        offset = _resync(bytes, offset + 1);
        continue;
      }
      final size = data.getUint16(offset + 11);
      final start = offset + 13;
      if (start + size > bytes.length) break;
      try {
        _segment(bytes[offset + 10], data.getUint32(offset + 2), Uint8List.sublistView(bytes, start, start + size));
      } on RangeError {
        // A segment shorter than its own fields say: skipped.
      }
      offset = start + size;
    }
    // A copy: the chunk's buffer is not held on to.
    _carry = Uint8List.fromList(Uint8List.sublistView(bytes, offset));
  }

  static int _resync(Uint8List bytes, int from) {
    for (var i = from; i + 13 <= bytes.length; i++) {
      if (bytes[i] == 0x50 && bytes[i + 1] == 0x47 && _isSegmentType(bytes[i + 10])) return i;
    }
    // The last few bytes may be the start of a header.
    final keep = bytes.length - 12;
    return keep > from ? keep : from;
  }

  static bool _isSegmentType(int type) =>
      type == PgsSegmentType.palette ||
      type == PgsSegmentType.object ||
      type == PgsSegmentType.presentation ||
      type == PgsSegmentType.window ||
      type == PgsSegmentType.end;

  void _segment(int type, int pts, Uint8List body) {
    switch (type) {
      case PgsSegmentType.presentation:
        _readPresentation(pts, body);
      case PgsSegmentType.palette:
        _palettes.add(body[0]);
      case PgsSegmentType.object:
        _readObject(body);
      case PgsSegmentType.end:
        _endDisplaySet();
    }
  }

  void _readPresentation(int pts, Uint8List body) {
    final data = ByteData.sublistView(body);
    final state = body[7] & 0xc0;
    final paletteId = body[9];
    final count = body[10];
    if (state == PgsCompositionState.epochStart) {
      _objects.clear();
      _pending.clear();
      _palettes.clear();
    }
    final placements = <_Placement>[];
    var at = 11;
    for (var i = 0; i < count; i++) {
      final flags = body[at + 3];
      final cropped = flags & 0x80 != 0;
      placements.add(
        _Placement(
          objectId: data.getUint16(at),
          paletteId: paletteId,
          layout: [
            data.getUint16(at + 4),
            data.getUint16(at + 6),
            flags & 0x40,
            if (cropped) ...[
              data.getUint16(at + 8),
              data.getUint16(at + 10),
              data.getUint16(at + 12),
              data.getUint16(at + 14),
            ],
          ],
        ),
      );
      at += cropped ? 16 : 8;
    }
    _pts = pts;
    _placements = placements;
  }

  void _readObject(Uint8List body) {
    final data = ByteData.sublistView(body);
    final id = data.getUint16(0);
    final sequence = body[3];
    _PendingObject? pending;
    if (sequence & 0x80 != 0) {
      pending = _PendingObject(data.getUint16(7), data.getUint16(9))..add(body, 11);
      _pending[id] = pending;
    } else {
      pending = _pending[id];
      if (pending == null) return;
      pending.add(body, 4);
    }
    if (sequence & 0x40 != 0) {
      _pending.remove(id);
      if (pending.width > 0 && pending.height > 0) _objects[id] = pending.signature;
    }
  }

  void _endDisplaySet() {
    final pts = _pts, placements = _placements;
    _pts = null;
    _placements = null;
    if (pts == null || placements == null) return;
    final shown = <Object>[];
    for (final placement in placements) {
      final object = _objects[placement.objectId];
      if (object == null || !_palettes.contains(placement.paletteId)) continue;
      shown
        ..addAll(placement.layout)
        ..add(object);
    }
    final start = PgsParser.ptsToDuration(pts);
    final open = _open;
    if (open != null) {
      if (start < _starts.last) return;
      if (shown.isNotEmpty && _same(open, shown)) return;
      if (start == _starts.last) _starts.removeLast();
      _open = null;
    }
    if (shown.isEmpty) return;
    if (_starts.isNotEmpty && start < _starts.last) return;
    _starts.add(start);
    _open = shown;
  }

  static bool _same(List<Object> a, List<Object> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

class _Placement {
  const _Placement({required this.objectId, required this.paletteId, required this.layout});
  final int objectId;
  final int paletteId;

  /// Where and how it is shown: x, y, forced, and its crop.
  final List<int> layout;
}

/// An object's picture as a size and a hash of its run-length data.
class _ObjectSignature {
  const _ObjectSignature(this.width, this.height, this.length, this.hash);
  final int width, height, length, hash;

  @override
  bool operator ==(Object other) =>
      other is _ObjectSignature &&
      other.width == width &&
      other.height == height &&
      other.length == length &&
      other.hash == hash;

  @override
  int get hashCode => Object.hash(width, height, length, hash);
}

/// An object whose data is still arriving over several segments: hashed as
/// it comes, never kept.
class _PendingObject {
  _PendingObject(this.width, this.height);
  final int width, height;
  int _length = 0;

  // FNV-1a, 32 bits: telling two pictures apart, nothing more.
  int _hash = 0x811c9dc5;

  void add(Uint8List body, int from) {
    var hash = _hash;
    for (var i = from; i < body.length; i++) {
      hash = ((hash ^ body[i]) * 0x01000193) & 0xffffffff;
    }
    _hash = hash;
    if (body.length > from) _length += body.length - from;
  }

  _ObjectSignature get signature => _ObjectSignature(width, height, _length, _hash);
}
