import 'package:flutter/widgets.dart';

class GuideConstants {
  /// Between two programmes in a row, and above each row.
  static const double padding = 4;

  /// The gap left between two neighbouring programme cells.
  static const double cellGap = 2;

  /// The ruler's height above the rows.
  static const double rulerHeight = 60;
}

/// The guide's measures for the room it has. A phone held upright got the
/// desktop's: a channel column of 175 of its ~400 points and ten points a
/// minute, which left one programme a row, cut to a few letters, and not one
/// mark on the ruler. Narrow, the column is the channel's logo alone and an
/// hour fits across what is left.
class GuideMetrics {
  const GuideMetrics._({
    required this.rowHeight,
    required this.widthPerMinute,
    required this.channelColumn,
    required this.compact,
  });

  static const _wide = GuideMetrics._(rowHeight: 90, widthPerMinute: 10, channelColumn: 200, compact: false);
  static const _narrow = GuideMetrics._(rowHeight: 72, widthPerMinute: 5, channelColumn: 64, compact: true);

  static GuideMetrics of(BuildContext context) => MediaQuery.sizeOf(context).width < 600 ? _narrow : _wide;

  final double rowHeight;
  final double widthPerMinute;
  final double channelColumn;

  /// Logo only in the channel column, and one line less in a programme.
  final bool compact;

  double widthOf(Duration duration) => duration.inSeconds * widthPerMinute / 60;
}
