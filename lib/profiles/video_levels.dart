import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// What one H.264 or HEVC level allows a stream, from the standards' level
/// tables (H.264 Table A-1, HEVC Table A.8, Main tier), in ffprobe's level
/// numbers (H.264 4.1 is 41, 1b is 9; HEVC 4.1 is 123).
///
/// A file's level is a label its encoder wrote: x265 and many WEBRips put 5.1
/// on a 1080p picture that needs no more than 4.1. A decoder that is good for
/// a level is good for what the level allows, so a stream labelled above it
/// still decodes when its real size, frame rate, bit rate and reference
/// frames stay inside that level's limits - which these turn into the checks
/// the server can make.
@immutable
class LevelLimits {
  const LevelLimits._({
    required this.level,
    required this.maxPictureSize,
    required this.maxSampleRate,
    required this.maxBitrate,
    this.maxDpbMacroblocks,
    required this.macroblocks,
  });

  /// The level these are for, in ffprobe's numbers.
  final int level;

  /// Largest picture: luma samples (HEVC) or macroblocks (H.264).
  final int maxPictureSize;

  /// Samples (HEVC) or macroblocks (H.264) decoded per second.
  final int maxSampleRate;

  /// Bits per second (the video coding layer's, the lower of the two rates
  /// the standards give).
  final int maxBitrate;

  /// H.264's decoded picture buffer in macroblocks; null for HEVC, whose
  /// reference frames ffprobe does not report.
  final int? maxDpbMacroblocks;

  /// Whether sizes count in 16x16 macroblocks (H.264) or samples (HEVC).
  final bool macroblocks;

  /// The limits of [level] for [codec], or of the highest level in the table
  /// at or below it; null for another codec or a level below the table.
  static LevelLimits? of(String codec, int level) {
    final table = switch (codec) {
      'h264' => _h264,
      'hevc' => _hevc,
      _ => null,
    };
    if (table == null) return null;
    LevelLimits? found;
    for (final limits in table) {
      if (limits.level <= level && (found == null || limits.level > found.level)) found = limits;
    }
    return found;
  }

  int _size(int width, int height) => macroblocks ? _mbs(width) * _mbs(height) : width * height;

  static int _mbs(int samples) => (samples + 15) ~/ 16;

  /// Whether a [width]x[height] picture is inside the level: its area, and
  /// each side no longer than the square root of eight times the largest area
  /// (both standards' limit on a very long, thin picture).
  bool fits(int width, int height) {
    final side = math.sqrt(8 * maxPictureSize);
    final w = macroblocks ? _mbs(width) : width, h = macroblocks ? _mbs(height) : height;
    return _size(width, height) <= maxPictureSize && w <= side && h <= side;
  }

  /// Highest frame rate the level allows at [width]x[height].
  int frameRate(int width, int height) => maxSampleRate ~/ _size(width, height);

  /// Most reference frames the level allows at [width]x[height] (H.264);
  /// null where it cannot be checked.
  int? referenceFrames(int width, int height) {
    final dpb = maxDpbMacroblocks;
    if (dpb == null) return null;
    return math.min(16, dpb ~/ _size(width, height));
  }

  static LevelLimits _avc(int level, int mbps, int frameSize, int dpb, int kbps) => LevelLimits._(
    level: level,
    maxPictureSize: frameSize,
    maxSampleRate: mbps,
    maxBitrate: kbps * 1000,
    maxDpbMacroblocks: dpb,
    macroblocks: true,
  );

  static LevelLimits _hvc(int level, int pictureSize, int sampleRate, int kbps) => LevelLimits._(
    level: level,
    maxPictureSize: pictureSize,
    maxSampleRate: sampleRate,
    maxBitrate: kbps * 1000,
    macroblocks: false,
  );

  // H.264 Table A-1: MaxMBPS, MaxFS, MaxDpbMbs, MaxBR (kbit/s).
  static final _h264 = [
    _avc(9, 1485, 99, 396, 128),
    _avc(10, 1485, 99, 396, 64),
    _avc(11, 3000, 396, 900, 192),
    _avc(12, 6000, 396, 2376, 384),
    _avc(13, 11880, 396, 2376, 768),
    _avc(20, 11880, 396, 2376, 2000),
    _avc(21, 19800, 792, 4752, 4000),
    _avc(22, 20250, 1620, 8100, 4000),
    _avc(30, 40500, 1620, 8100, 10000),
    _avc(31, 108000, 3600, 18000, 14000),
    _avc(32, 216000, 5120, 20480, 20000),
    _avc(40, 245760, 8192, 32768, 20000),
    _avc(41, 245760, 8192, 32768, 50000),
    _avc(42, 522240, 8704, 34816, 50000),
    _avc(50, 589824, 22080, 110400, 135000),
    _avc(51, 983040, 36864, 184320, 240000),
    _avc(52, 2073600, 36864, 184320, 240000),
    _avc(60, 4177920, 139264, 696320, 240000),
    _avc(61, 8355840, 139264, 696320, 480000),
    _avc(62, 16711680, 139264, 696320, 800000),
  ];

  // HEVC Table A.8 (Main tier): MaxLumaPs, MaxLumaSr, MaxBR (kbit/s).
  static final _hevc = [
    _hvc(30, 36864, 552960, 128),
    _hvc(60, 122880, 3686400, 1500),
    _hvc(63, 245760, 7372800, 3000),
    _hvc(90, 552960, 16588800, 6000),
    _hvc(93, 983040, 33177600, 10000),
    _hvc(120, 2228224, 66846720, 12000),
    _hvc(123, 2228224, 133693440, 20000),
    _hvc(150, 8912896, 267386880, 25000),
    _hvc(153, 8912896, 534773760, 40000),
    _hvc(156, 8912896, 1069547520, 60000),
    _hvc(180, 35651584, 1069547520, 60000),
    _hvc(183, 35651584, 2139095040, 120000),
    _hvc(186, 35651584, 4278190080, 240000),
  ];
}
