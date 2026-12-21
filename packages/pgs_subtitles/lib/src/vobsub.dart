import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'pgs_palette.dart';
import 'pgs_timeline.dart';
import 'vobsub_inflate_web.dart' if (dart.library.io) 'vobsub_inflate_io.dart';

/// Reads DVD subpictures (VobSub) out of Matroska: what Jellyfin delivers
/// as Stream.dvdsub, a subtitle-only file with the S_VOBSUB track. Only the
/// subtitle blocks are unpacked, never the corresponding movie.
///
/// The pictures are kept encoded until they are drawn. Each display set is
/// marked [PgsDisplaySet.stretchToVideo]: a DVD's subpicture frame is the
/// video's storage frame, shown at the video's display aspect.
///
/// The first S_VOBSUB track is read; any others are left alone. Throws a
/// [FormatException] for a file it cannot read at all; a picture it cannot
/// read is left out.
PgsTimeline parseVobSub(Uint8List bytes) => _VobSubReader(inflateZlib).read(bytes);

/// [parseVobSub] of the start of a file that is still being downloaded:
/// what its whole clusters hold, up to where it is cut. Nothing is read of a
/// block that is cut short, nor of an SPU that goes on past the cut; an
/// empty timeline while not even the track's header is in.
PgsTimeline parseVobSubPrefix(Uint8List bytes) => _VobSubReader(inflateZlib, partial: true).read(bytes);

/// How Matroska's zlib is undone: up to a limit of bytes, a [FormatException]
/// past it or for data that is not zlib.
typedef ZlibInflater = Uint8List Function(Uint8List data, int limit);

/// [parseVobSub] with [inflate] for zlib: for tests of the web's inflater,
/// where dart:io has one of its own.
PgsTimeline parseVobSubWith(Uint8List bytes, ZlibInflater inflate) => _VobSubReader(inflate).read(bytes);

/// How many lines a track may have: some fifty times a long film's.
const _maxCues = 50000;

/// How long a line without an end is shown, unless the next one comes first.
const _openEnded = Duration(seconds: 5);

/// What FFmpeg (and so mpv) draws a track without a palette in: shades of
/// grey up to white.
const _guessColor = 0xffffff;

/// One of a track's ContentEncodings: a transformation of its frames (and
/// maybe its CodecPrivate) to undo before reading them.
class _Encoding {
  _Encoding(this.order, this.scope, this.algo, this.settings);

  final int order;

  /// 1: the frames, 2: the CodecPrivate.
  final int scope;

  /// 0: zlib, 3: header stripping ([settings] go in front of each frame).
  final int algo;
  final Uint8List settings;

  Uint8List undo(Uint8List data, int limit, ZlibInflater inflate) =>
      algo == 0 ? inflate(data, limit) : Uint8List.fromList([...settings, ...data]);
}

/// What one compressed frame or header may inflate to: an SPU is at most
/// 64 KiB, an .idx header a few.
const _maxInflated = 1 << 20;

/// What a whole compressed track may inflate to: a long film's lines take
/// some ten megabytes.
const _maxInflatedTrack = 128 << 20;

/// A subpicture as its control sequences leave it.
class _Spu {
  _Spu({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.even,
    required this.odd,
    required this.colors,
    required this.alpha,
    required this.rle,
  });

  final int x, y, width, height;

  /// Where each field's runs start, in bytes from the packet's start.
  final int even, odd;

  /// Four palette indices and four alphas, a nibble each.
  int colors, alpha;
  final Uint8List rle;
  bool forced = false;
  Duration delay = Duration.zero;
  Duration? stop;
}

class _Cue {
  _Cue(this.start, this.end, this.spu);

  final Duration start;
  final Duration? end;
  final _Spu spu;
}

class _VobSubReader {
  _VobSubReader(this._inflate, {this.partial = false});

  final ZlibInflater _inflate;

  /// The bytes are the start of a file: the element they end in is cut short
  /// (see [parseVobSubPrefix]).
  final bool partial;

  int? _track;

  /// Nanoseconds per Matroska tick.
  var _scale = 1000000;
  int? _width, _height;
  List<int>? _palette;
  List<_Encoding> _encodings = const [];
  final List<_Cue> _cues = [];

  /// Bytes inflated so far, against [_maxInflatedTrack].
  var _inflated = 0;

  /// An SPU bigger than the block it came in, waiting for the rest.
  BytesBuilder? _pending;
  var _pendingTicks = 0;
  int? _pendingDuration;

  PgsTimeline read(Uint8List bytes) {
    for (final element in _elements(bytes, partial: partial)) {
      if (element.id != 0x18538067) continue;
      _segment(element.data);
      return _timeline();
    }
    if (partial) return PgsTimeline(const []);
    throw const FormatException('Not a Matroska file');
  }

  void _segment(Uint8List data) {
    Uint8List? rest = data;
    while (rest != null) {
      final level1 = rest;
      rest = null;
      for (final element in _elements(level1, partial: partial)) {
        // Only a cluster is read as far as it goes: the header elements
        // are read once they are whole.
        if (element.cut && element.id != 0x1f43b675) break;
        switch (element.id) {
          case 0x1549a966: // Info
            for (final field in _elements(element.data)) {
              if (field.id == 0x2ad7b1) _scale = _uint(field.data);
            }
          case 0x1654ae6b: // Tracks
            _tracks(element.data);
          case 0x1f43b675: // Cluster
            rest = _cluster(element.data);
        }
        // A cluster of unknown size runs on over the elements after it.
        if (rest != null) break;
      }
    }
  }

  void _tracks(Uint8List data) {
    for (final entry in _elements(data)) {
      if (entry.id != 0xae || _track != null) continue;
      final fields = {for (final e in _elements(entry.data)) e.id: e.data};
      if (ascii.decode(fields[0x86] ?? const [], allowInvalid: true) != 'S_VOBSUB') continue;
      final number = fields[0xd7];
      if (number == null) throw const FormatException('DVD track without a number');
      _encodings = _contentEncodings(fields[0x6d80]);
      _header(latin1.decode(_undo(fields[0x63a2] ?? Uint8List(0), 2)));
      _track = _uint(number);
    }
  }

  /// The .idx header mkvmerge and FFmpeg keep: `size:` and `palette:` are
  /// what drawing needs. FFmpeg reads no others either ("custom colors",
  /// "forced subs" and the like).
  void _header(String text) {
    for (final line in const LineSplitter().convert(text)) {
      final colon = line.indexOf(':');
      if (colon < 0) continue;
      final value = line.substring(colon + 1);
      switch (line.substring(0, colon).trim().toLowerCase()) {
        case 'size':
          final size = RegExp(r'^\s*(\d+)\s*x\s*(\d+)').firstMatch(value);
          final width = int.tryParse(size?[1] ?? ''), height = int.tryParse(size?[2] ?? '');
          if (width != null && height != null && width > 0 && height > 0 && width <= 4096 && height <= 4096) {
            _width = width;
            _height = height;
          }
        case 'palette':
          final colors = <int>[];
          for (final entry in value.split(',').take(16)) {
            final color = int.tryParse(entry.trim(), radix: 16);
            if (color == null) break;
            colors.add(color & 0xffffff);
          }
          if (colors.isNotEmpty) _palette = [...colors, ...List.filled(16 - colors.length, 0)];
      }
    }
  }

  List<_Encoding> _contentEncodings(Uint8List? data) {
    if (data == null) return const [];
    final encodings = <_Encoding>[];
    for (final encoding in _elements(data)) {
      if (encoding.id != 0x6240) continue;
      var order = 0, scope = 1, type = 0, algo = 0;
      var settings = Uint8List(0);
      for (final field in _elements(encoding.data)) {
        switch (field.id) {
          case 0x5031:
            order = _uint(field.data);
          case 0x5032:
            scope = _uint(field.data);
          case 0x5033:
            type = _uint(field.data);
          case 0x5034:
            for (final compression in _elements(field.data)) {
              if (compression.id == 0x4254) algo = _uint(compression.data);
              if (compression.id == 0x4255) settings = compression.data;
            }
        }
      }
      if (type != 0) throw const FormatException('Encrypted DVD subtitles');
      if (algo != 0 && algo != 3) throw FormatException('DVD subtitles compressed with algorithm $algo');
      encodings.add(_Encoding(order, scope, algo, settings));
    }
    // Undone from the highest order down.
    return encodings..sort((a, b) => b.order.compareTo(a.order));
  }

  Uint8List _undo(Uint8List data, int scope) {
    for (final encoding in _encodings) {
      if (encoding.scope & scope == 0) continue;
      if (encoding.algo == 0) {
        data = encoding.undo(data, math.min(_maxInflated, _maxInflatedTrack - _inflated), _inflate);
        _inflated += data.length;
      } else {
        data = encoding.undo(data, 0, _inflate);
      }
    }
    return data;
  }

  /// Reads a cluster's blocks. Returns where the elements after it start
  /// when it has no size of its own and runs on over them.
  Uint8List? _cluster(Uint8List data) {
    var base = 0;
    for (final child in _elements(data, partial: partial)) {
      // A block cut short is read once it is whole.
      if (child.cut) break;
      switch (child.id) {
        case 0xe7: // Timestamp
          base = _uint(child.data);
        case 0xa3: // SimpleBlock
          _block(base, child.data, null);
        case 0xa0: // BlockGroup
          Uint8List? block;
          int? duration;
          for (final field in _elements(child.data)) {
            if (field.id == 0xa1) block = field.data;
            if (field.id == 0x9b) duration = _uint(field.data);
          }
          if (block != null) _block(base, block, duration);
        case 0x1f43b675 || 0x1c53bb6b || 0x1254c367 || 0x1941a469 || 0x1043a770:
          return Uint8List.sublistView(data, child.at);
      }
    }
    return null;
  }

  void _block(int base, Uint8List block, int? duration) {
    final track = _track;
    if (track == null) return;
    final (number, at) = _vint(block, 0);
    if (number != track) return;
    if (at + 3 > block.length) throw const FormatException('Truncated Matroska block');
    final ticks = base + ByteData.sublistView(block).getInt16(at);
    for (final frame in _laced(block, at + 3, (block[at + 2] >> 1) & 3)) {
      _frame(ticks, duration, _undo(frame, 1));
    }
  }

  /// The frames of a block: one, or several laced (Xiph, fixed or EBML).
  /// Subtitle tracks should not lace, but a laced frame is still an SPU.
  static List<Uint8List> _laced(Uint8List block, int pos, int lacing) {
    if (lacing == 0) return [Uint8List.sublistView(block, pos)];
    if (pos >= block.length) throw const FormatException('Truncated Matroska lacing');
    final count = block[pos++] + 1;
    final sizes = <int>[];
    switch (lacing) {
      case 1: // Xiph
        for (var i = 0; i < count - 1; i++) {
          var size = 0;
          int byte;
          do {
            if (pos >= block.length) throw const FormatException('Truncated Matroska lacing');
            byte = block[pos++];
            size += byte;
          } while (byte == 255);
          sizes.add(size);
        }
      case 3: // EBML: the first size, then each one's difference from the last.
        if (count > 1) {
          final (first, next) = _vint(block, pos);
          sizes.add(first);
          pos = next;
          for (var i = 1; i < count - 1; i++) {
            final (raw, next) = _vint(block, pos);
            final bits = 7 * (next - pos);
            sizes.add(sizes.last + raw - ((1 << (bits - 1)) - 1));
            pos = next;
          }
        }
      case 2: // Fixed
        if ((block.length - pos) % count != 0) throw const FormatException('Uneven Matroska lacing');
        sizes.addAll(List.filled(count - 1, (block.length - pos) ~/ count));
    }
    final frames = <Uint8List>[];
    for (final size in sizes) {
      if (size < 0 || pos + size > block.length) throw const FormatException('Invalid Matroska lacing');
      frames.add(Uint8List.sublistView(block, pos, pos + size));
      pos += size;
    }
    frames.add(Uint8List.sublistView(block, pos));
    return frames;
  }

  /// One SPU: each frame is one, but an SPU larger than its frame is
  /// joined with the next ones (as FFmpeg's decoder does), and starts when
  /// its first part does.
  void _frame(int ticks, int? duration, Uint8List frame) {
    final pending = _pending;
    if (pending != null) {
      pending.add(frame);
      frame = pending.toBytes();
      ticks = _pendingTicks;
      duration = _pendingDuration;
      _pending = null;
    }
    if (frame.length >= 2 && (frame[0] << 8 | frame[1]) > frame.length) {
      _pending = BytesBuilder()..add(frame);
      _pendingTicks = ticks;
      _pendingDuration = duration;
      return;
    }
    final spu = _readSpu(frame);
    if (spu == null) return;
    final at = _time(ticks);
    final start = at + spu.delay;
    // The SPU's own stop date first, as FFmpeg, then the block's duration:
    // FFmpeg takes a stop date of zero for none. An end that is not after
    // the start is no end at all, as in mpv: the line stays until the next.
    final stop = spu.stop != null && spu.stop! > Duration.zero
        ? spu.stop
        : (duration == null || duration <= 0 ? null : _time(duration));
    var end = stop == null ? null : at + stop;
    if (end != null && end <= start) end = null;
    if (_cues.length >= _maxCues) throw const FormatException('Too many DVD subtitles');
    _cues.add(_Cue(start, end, spu));
  }

  Duration _time(int ticks) => Duration(microseconds: ticks * _scale ~/ 1000);

  PgsTimeline _timeline() {
    if (_cues.isEmpty) return PgsTimeline(const []);
    // Without a size: the DVD frame the pictures fit, NTSC or PAL.
    final width = _width ?? 720;
    final height = _height ?? (_cues.any((cue) => cue.spu.y + cue.spu.height > 480) ? 576 : 480);
    // In time order, in file order where two start together.
    final order = List.generate(_cues.length, (i) => i)
      ..sort((a, b) {
        final byStart = _cues[a].start.compareTo(_cues[b].start);
        return byStart != 0 ? byStart : a.compareTo(b);
      });
    final sets = <PgsDisplaySet>[];
    for (var k = 0; k < order.length; k++) {
      final cue = _cues[order[k]];
      final next = k + 1 < order.length ? _cues[order[k + 1]].start : null;
      // A DVD shows one subpicture at a time: the next replaces this one.
      if (next == cue.start) continue;
      var end = cue.end ?? cue.start + _openEnded;
      if (next != null && next < end) end = next;
      sets.add(
        PgsDisplaySet(
          start: cue.start,
          end: end,
          // A picture past the canvas widens it, for that picture, as mpv does.
          canvasWidth: math.max(width, cue.spu.x + cue.spu.width),
          canvasHeight: math.max(height, cue.spu.y + cue.spu.height),
          stretchToVideo: true,
          objects: [_DvdPicture(cue.spu, PgsPalette(0, 0, _colors(cue.spu)))],
        ),
      );
    }
    return PgsTimeline(sets);
  }

  /// The SPU's four colours as ARGB, from the track's palette or, without
  /// one, guessed as FFmpeg does.
  Uint32List _colors(_Spu spu) {
    final argb = Uint32List(256);
    final palette = _palette;
    int index(int i) => (spu.colors >> (4 * i)) & 15;
    int alpha(int i) => ((spu.alpha >> (4 * i)) & 15) * 17;
    if (palette != null) {
      for (var i = 0; i < 4; i++) {
        argb[i] = (alpha(i) << 24) | palette[index(i)];
      }
      return argb;
    }
    // Grey levels of one colour, darkest first, for the distinct visible
    // indices in order; a repeated index takes the colour it had.
    const levels = [
      [0xff],
      [0x00, 0xff],
      [0x00, 0x80, 0xff],
      [0x00, 0x55, 0xaa, 0xff],
    ];
    final visible = {
      for (var i = 0; i < 4; i++)
        if (alpha(i) != 0) index(i),
    };
    final shades = <int, int>{};
    for (var i = 0; i < 4; i++) {
      if (alpha(i) == 0) continue;
      final shade = shades.putIfAbsent(index(i), () {
        final level = levels[visible.length - 1][shades.length];
        int channel(int shift) => ((((_guessColor >> shift) & 255) * level) >> 8) << shift;
        return channel(16) | channel(8) | channel(0);
      });
      argb[i] = (alpha(i) << 24) | shade;
    }
    return argb;
  }
}

/// Reads an SPU's control sequences, as FFmpeg's dvdsub decoder does: the
/// picture is the one the last sequence with field offsets (SET_DSPXA)
/// describes, in the colours and alphas in force there. A sequence after
/// it that only changes those - a fade, mostly to nothing as the line
/// goes - does not change the picture; one that brings a fully
/// transparent picture in (a fade in) gives it its first visible alphas.
/// Null when there is no visible picture to read.
_Spu? _readSpu(Uint8List packet) {
  if (packet.length < 4) return null;
  final view = ByteData.sublistView(packet);
  final size = view.getUint16(0);
  final controls = view.getUint16(2);
  // A size of 0 marks HD-DVD's 32-bit offsets, which this does not read.
  if (size < 4 || size > packet.length || controls < 4 || controls >= size) return null;
  // A copy: a view would carry the whole download into every decode's
  // isolate, which copies a view's whole backing buffer.
  final rle = Uint8List.fromList(Uint8List.sublistView(packet, 0, controls));
  var x = 0, y = 0, w = 0, h = 0, colors = 0, alpha = 0;
  var forced = false;
  var delay = Duration.zero;
  Duration? stop;
  _Spu? spu;
  var pos = controls;
  while (pos + 4 <= size) {
    final date = Duration(microseconds: view.getUint16(pos) * 1024000 ~/ 90);
    final next = view.getUint16(pos + 2);
    int? even, odd;
    var i = pos + 4;
    commands:
    while (i < size) {
      switch (packet[i++]) {
        case 0: // FSTA_DSP: start, forced (FFmpeg's "menu").
          forced = true;
          delay = date;
        case 1: // STA_DSP
          delay = date;
        case 2: // STP_DSP
          stop = date;
        case 3: // SET_COLOR
          if (i + 2 > size) break commands;
          colors = view.getUint16(i);
          i += 2;
        case 4: // SET_CONTR
          if (i + 2 > size) break commands;
          alpha = view.getUint16(i);
          i += 2;
        case 5: // SET_DAREA
          if (i + 6 > size) break commands;
          x = view.getUint16(i) >> 4;
          w = (view.getUint16(i + 1) & 4095) - x + 1;
          y = view.getUint16(i + 3) >> 4;
          h = (view.getUint16(i + 4) & 4095) - y + 1;
          i += 6;
        case 6: // SET_DSPXA
          if (i + 4 > size) break commands;
          even = view.getUint16(i);
          odd = view.getUint16(i + 2);
          i += 4;
        default: // CMD_END, or one this does not know.
          break commands;
      }
    }
    if (even != null && odd != null) {
      spu = _Spu(x: x, y: y, width: w, height: h, even: even, odd: odd, colors: colors, alpha: alpha, rle: rle);
    } else if (spu != null && spu.alpha == 0 && alpha != 0) {
      spu
        ..colors = colors
        ..alpha = alpha;
    }
    if (next <= pos) break;
    pos = next;
  }
  if (spu == null ||
      spu.alpha == 0 ||
      spu.width <= 0 ||
      spu.height <= 0 ||
      spu.width * spu.height > 4096 * 2160 ||
      spu.even < 4 ||
      spu.even >= controls ||
      (spu.height > 1 && (spu.odd < 4 || spu.odd >= controls))) {
    return null;
  }
  return spu
    ..forced = forced
    ..delay = delay
    ..stop = stop;
}

class _DvdPicture extends PgsObjectPlacement {
  _DvdPicture(this.spu, PgsPalette palette)
    : super(
        objectId: 0,
        windowId: 0,
        x: spu.x,
        y: spu.y,
        width: spu.width,
        height: spu.height,
        cropX: 0,
        cropY: 0,
        objectWidth: spu.width,
        objectHeight: spu.height,
        rle: spu.rle,
        palette: palette,
        forced: spu.forced,
      );

  final _Spu spu;

  /// The two interlaced fields: even rows, then odd ones. A field that runs
  /// out of data leaves the rest of its rows transparent.
  @override
  Uint8List decodeIndices() {
    final pixels = Uint8List(width * height);
    final nibbles = rle.length * 2;
    fields:
    for (var field = 0; field < 2; field++) {
      var cursor = (field == 0 ? spu.even : spu.odd) * 2;
      for (var row = field; row < height; row += 2) {
        var col = 0;
        while (col < width) {
          var code = 0;
          // Each run uses one to four nibbles. Its low two bits select
          // the color and a zero length fills the remainder of this row.
          for (var limit = 4; limit <= 256; limit *= 4) {
            if (cursor >= nibbles) continue fields;
            final byte = rle[cursor >> 1];
            code = (code << 4) | (cursor.isEven ? byte >> 4 : byte & 15);
            cursor++;
            if (code >= limit) break;
          }
          final count = code >> 2;
          final end = count == 0 || col + count > width ? width : col + count;
          pixels.fillRange(row * width + col, row * width + end, code & 3);
          col = end;
        }
        // Each row starts on a whole byte.
        if (cursor.isOdd) cursor++;
      }
    }
    return pixels;
  }
}

int _uint(Uint8List data) {
  if (data.isEmpty || data.length > 8) {
    throw const FormatException('Invalid Matroska integer');
  }
  return data.fold<int>(0, (n, byte) => n * 256 + byte);
}

(int, int) _vint(Uint8List data, int at, {bool id = false}) {
  if (at >= data.length) throw const FormatException('Truncated Matroska');
  final first = data[at++];
  if (first == 0) throw const FormatException('Invalid Matroska marker');
  final count = 8 - first.bitLength;
  if (at + count > data.length) throw const FormatException('Truncated Matroska');
  var value = id ? first : first ^ (128 >> count);
  for (var i = 0; i < count; i++) {
    value = value * 256 + data[at++];
  }
  if (!id && value == (1 << (7 * (count + 1))) - 1) value = -1;
  return (value, at);
}

/// The elements in [data]: each one's id, its content and where its header
/// starts. An element of unknown size runs to the end of [data].
///
/// [partial]: [data] is the start of a file. The element it ends in comes
/// as far as it goes, marked [cut], and is the last; a header cut short
/// ends the elements before it.
Iterable<({int id, Uint8List data, int at, bool cut})> _elements(Uint8List data, {bool partial = false}) sync* {
  var pos = 0;
  while (pos < data.length) {
    final ({int id, int size, int start}) header;
    try {
      final (id, next) = _vint(data, pos, id: true);
      final (size, start) = _vint(data, next);
      header = (id: id, size: size, start: start);
    } on FormatException {
      if (partial) return;
      rethrow;
    }
    final (:id, :size, :start) = header;
    final end = size == -1 ? data.length : start + size;
    if (end > data.length) {
      if (!partial) throw const FormatException('Truncated Matroska element');
      yield (id: id, data: Uint8List.sublistView(data, start), at: pos, cut: true);
      return;
    }
    yield (id: id, data: Uint8List.sublistView(data, start, end), at: pos, cut: false);
    pos = end;
  }
}
