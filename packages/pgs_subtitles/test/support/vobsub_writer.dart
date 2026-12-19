import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Builds DVD subpictures (SPUs) and subtitle-only Matroska files around
/// them, for tests: the bytes Jellyfin's Stream.dvdsub or mkvmerge write.

/// An EBML element with an eight-byte size (any size is allowed to use
/// more bytes than it needs), or of unknown size.
List<int> ebml(int id, List<int> data, {bool unknownSize = false}) => [
  if (id > 0xffffff) id >> 24,
  if (id > 0xffff) (id >> 16) & 255,
  if (id > 0xff) (id >> 8) & 255,
  id & 255,
  ...unknownSize
      ? [0x01, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff]
      : [0x01, for (var shift = 48; shift >= 0; shift -= 8) (data.length >> shift) & 255],
  ...data,
];

/// [value] big-endian, in as few bytes as it takes.
List<int> uint(int value) => [
  for (var shift = 56; shift > 0; shift -= 8)
    if (value >> shift != 0) (value >> shift) & 255,
  value & 255,
];

/// The 2-bit runs of one row, nibble by nibble, padded to a whole byte.
List<int> _rowNibbles(List<int> row, {bool fillLast = false}) {
  final nibbles = <int>[];
  var col = 0;
  while (col < row.length) {
    final color = row[col];
    var end = col;
    while (end < row.length && row[end] == color && end - col < 255) {
      end++;
    }
    final count = end - col;
    if (fillLast && end == row.length) {
      nibbles.addAll([0, 0, 0, color]);
    } else {
      final code = count << 2 | color;
      final digits = code < 16 ? 1 : (code < 64 ? 2 : (code < 256 ? 3 : 4));
      for (var d = digits - 1; d >= 0; d--) {
        nibbles.add((code >> (4 * d)) & 15);
      }
    }
    col = end;
  }
  if (nibbles.length.isOdd) nibbles.add(0);
  return nibbles;
}

List<int> _pack(List<int> nibbles) => [for (var i = 0; i < nibbles.length; i += 2) nibbles[i] << 4 | nibbles[i + 1]];

/// The two fields of [pixels] (palette slots 0-3, [width] a row): even rows,
/// then odd ones.
(List<int>, List<int>) dvdFields(List<int> pixels, int width, {bool fillLast = false}) {
  final rows = [for (var at = 0; at < pixels.length; at += width) pixels.sublist(at, at + width)];
  List<int> field(int first) =>
      _pack([for (var r = first; r < rows.length; r += 2) ..._rowNibbles(rows[r], fillLast: fillLast)]);
  return (field(0), field(1));
}

/// One control sequence: its date in 1024/90000 s units, and its commands
/// (see the helpers below), ending with 0xff.
class SpuSequence {
  const SpuSequence(this.date, this.commands);
  final int date;
  final List<int> commands;
}

const int startDisplay = 1, forcedStartDisplay = 0, stopDisplay = 2;
List<int> setColor(int colors) => [3, colors >> 8, colors & 255];
List<int> setAlpha(int alpha) => [4, alpha >> 8, alpha & 255];
List<int> setArea(int x, int y, int width, int height) {
  final x2 = x + width - 1, y2 = y + height - 1;
  return [5, x >> 4, (x & 15) << 4 | x2 >> 8, x2 & 255, y >> 4, (y & 15) << 4 | y2 >> 8, y2 & 255];
}

/// A stand-in for SET_DSPXA: [spu] puts in the real field offsets.
const int fieldOffsets = 0x106;

/// An SPU of [pixels] with [sequences]; by default one that shows them at
/// once and stops [stop] dates later.
Uint8List spu(
  List<int> pixels,
  int width, {
  int x = 10,
  int y = 5,
  int colors = 0x0210,
  int alpha = 0x08f0,
  int? stop = 88,
  bool forced = false,
  List<SpuSequence>? sequences,
  bool fillLast = false,
}) {
  final height = pixels.length ~/ width;
  final (even, odd) = dvdFields(pixels, width, fillLast: fillLast);
  sequences ??= [
    SpuSequence(0, [
      forced ? forcedStartDisplay : startDisplay,
      ...setColor(colors),
      ...setAlpha(alpha),
      ...setArea(x, y, width, height),
      fieldOffsets,
      0xff,
    ]),
    if (stop != null) SpuSequence(stop, [stopDisplay, 0xff]),
  ];
  final controls = 4 + even.length + odd.length;
  final out = <int>[0, 0, controls >> 8, controls & 255, ...even, ...odd];
  for (var i = 0; i < sequences.length; i++) {
    final start = out.length;
    final commands = [
      for (final command in sequences[i].commands)
        if (command == fieldOffsets) ...[6, 0, 4, (4 + even.length) >> 8, (4 + even.length) & 255] else command,
    ];
    final next = i + 1 < sequences.length ? start + 4 + commands.length : start;
    out.addAll([sequences[i].date >> 8, sequences[i].date & 255, next >> 8, next & 255, ...commands]);
  }
  out[0] = out.length >> 8;
  out[1] = out.length & 255;
  return Uint8List.fromList(out);
}

/// A Matroska block of [frames] on [track] at [time] in the cluster,
/// laced [lacing] (0 none, 1 Xiph, 2 fixed, 3 EBML) when there are several.
List<int> blockBody(int track, int time, List<List<int>> frames, {int lacing = 0}) {
  final header = [0x80 | track, (time >> 8) & 255, time & 255];
  if (frames.length == 1 && lacing == 0) return [...header, 0, ...frames.single];
  final sizes = <int>[];
  switch (lacing) {
    case 1:
      for (final frame in frames.take(frames.length - 1)) {
        var size = frame.length;
        while (size >= 255) {
          sizes.add(255);
          size -= 255;
        }
        sizes.add(size);
      }
    case 3:
      // Two-byte EBML numbers: the first size, then signed differences.
      final first = frames.first.length;
      sizes.addAll([0x40 | first >> 8, first & 255]);
      for (var i = 1; i < frames.length - 1; i++) {
        final raw = frames[i].length - frames[i - 1].length + 8191;
        sizes.addAll([0x40 | raw >> 8, raw & 255]);
      }
  }
  return [...header, lacing << 1, frames.length - 1, ...sizes, for (final frame in frames) ...frame];
}

class VobSubTrack {
  const VobSubTrack({
    this.number = 1,
    this.codec = 'S_VOBSUB',
    this.header =
        'size: 720x480\npalette: 000000, ff0000, 00ff00, 0000ff, ffffff, 808080, 000000, 000000, '
        '000000, 000000, 000000, 000000, 000000, 000000, 000000, 000000\n',
    this.encodings = const [],
  });

  final int number;
  final String codec;
  final String header;

  /// (order, scope, algo, settings) of each ContentEncoding; encryption as
  /// algo -1.
  final List<(int, int, int, List<int>)> encodings;

  List<int> get entry {
    List<int> private = latin1.encode(header);
    for (final (_, scope, algo, settings) in [...encodings]..sort((a, b) => a.$1.compareTo(b.$1))) {
      if (scope & 2 != 0) private = encode(private, algo, settings);
    }
    return ebml(0xae, [
      ...ebml(0xd7, [number]),
      ...ebml(0x83, [0x11]), // TrackType: subtitle
      ...ebml(0x86, ascii.encode(codec)),
      ...ebml(0x63a2, private),
      if (encodings.isNotEmpty)
        ...ebml(0x6d80, [
          for (final (order, scope, algo, settings) in encodings)
            ...ebml(0x6240, [
              ...ebml(0x5031, [order]),
              ...ebml(0x5032, [scope]),
              if (algo < 0)
                ...ebml(0x5033, [1])
              else
                ...ebml(0x5034, [
                  ...ebml(0x4254, [algo]),
                  if (settings.isNotEmpty) ...ebml(0x4255, settings),
                ]),
            ]),
        ]),
    ]);
  }

  /// A frame of this track as it is stored.
  List<int> store(List<int> frame) {
    for (final (_, scope, algo, settings) in [...encodings]..sort((a, b) => a.$1.compareTo(b.$1))) {
      if (scope & 1 != 0) frame = encode(frame, algo, settings);
    }
    return frame;
  }

  static List<int> encode(List<int> data, int algo, List<int> settings) {
    if (algo == 0) return ZLibEncoder().convert(data);
    if (algo == 3) {
      for (var i = 0; i < settings.length; i++) {
        if (data[i] != settings[i]) throw ArgumentError('header does not match');
      }
      return data.sublist(settings.length);
    }
    return data;
  }
}

/// A subtitle-only Matroska file: an EBML header, then a segment with the
/// [tracks] and [clusters] (each the cluster's content after its time).
Uint8List matroska({
  List<VobSubTrack> tracks = const [VobSubTrack()],
  required List<(int, List<int>)> clusters,
  bool unknownClusterSize = false,
}) => Uint8List.fromList([
  ...ebml(0x1a45dfa3, ebml(0x4282, ascii.encode('matroska'))),
  ...ebml(0x18538067, [
    ...ebml(0x1549a966, ebml(0x2ad7b1, [0x0f, 0x42, 0x40])),
    ...ebml(0x1654ae6b, [for (final track in tracks) ...track.entry]),
    for (final (time, content) in clusters)
      ...ebml(0x1f43b675, [...ebml(0xe7, uint(time)), ...content], unknownSize: unknownClusterSize),
  ]),
]);

/// A SimpleBlock.
List<int> simpleBlock(int track, int time, List<int> frame) => ebml(0xa3, blockBody(track, time, [frame]));

/// A BlockGroup, with a duration when given.
List<int> blockGroup(int track, int time, List<int> frame, {int? duration, int lacing = 0, List<List<int>>? frames}) =>
    ebml(0xa0, [
      ...ebml(0xa1, blockBody(track, time, frames ?? [frame], lacing: lacing)),
      if (duration != null) ...ebml(0x9b, uint(duration)),
    ]);
