import 'dart:math' as math;

/// How big the app draws its posters, and the one place their size is worked
/// out: a row's height, a card's width, and how many columns a grid of them
/// takes. Rows and grids both measure from here, so a poster in a library's
/// grid is as wide as the same poster in a row on Home.
class PosterDefaults {
  final double size;
  final double ratio;

  const PosterDefaults({required this.size, required this.ratio});

  /// The height of a row of cards of [shape] (width over height) at
  /// [multiplier], the poster size setting.
  ///
  /// Wider shapes get lower rows, though not by the whole of their width: a
  /// row of wide cards is lower than a row of posters, and each card wider.
  double rowHeight(double multiplier, {double shape = 1.0}) => size * multiplier / math.pow(shape, 0.55) * 0.72;

  /// The width of a card of [shape] at [multiplier]: as wide as it stands in
  /// a row of its kind. A portrait poster's shape is [ratio].
  double cardWidth(double multiplier, {double? shape}) {
    final cardShape = shape ?? ratio;
    return rowHeight(multiplier, shape: cardShape) * cardShape;
  }
}

/// The number of columns of a grid [width] wide whose cards should be as
/// close to [cardWidth] as whole columns allow, with [spacing] between them.
///
/// Rounded to the nearest count, not down: rounding down only ever stretched
/// the cards, by up to half as wide again on a narrow window, where the
/// nearest count keeps them close either way.
int posterGridColumns(double width, double cardWidth, {double spacing = 8, int min = 2}) {
  if (width <= 0 || cardWidth <= 0) return min;
  final count = ((width + spacing) / (cardWidth + spacing)).round();
  return math.max(min, count);
}
