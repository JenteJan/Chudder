// One poster size for rows and grids: a grid's card aims at the width the
// same poster has in a row, and fits whole columns to the nearest count.

import 'dart:convert';

import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/screens/shared/media/poster_grid.dart';
import 'package:chudder/util/poster_defaults.dart';

const _defaults = PosterDefaults(size: 350, ratio: 0.55);

SliverGridGeometry _firstCell(SliverGridDelegate delegate, double width) => delegate
    .getLayout(
      SliverConstraints(
        axisDirection: AxisDirection.down,
        growthDirection: GrowthDirection.forward,
        userScrollDirection: ScrollDirection.idle,
        scrollOffset: 0,
        precedingScrollExtent: 0,
        overlap: 0,
        remainingPaintExtent: 1000,
        crossAxisExtent: width,
        crossAxisDirection: AxisDirection.right,
        viewportMainAxisExtent: 1000,
        remainingCacheExtent: 1000,
        cacheOrigin: 0,
      ),
    )
    .getGeometryForChildIndex(0);

void main() {
  group('card width', () {
    test('is what a row of its shape makes it', () {
      for (final multiplier in [0.5, 0.7, 1.0, 1.5]) {
        for (final shape in [0.55, 0.8, 16 / 9]) {
          expect(
            _defaults.cardWidth(multiplier, shape: shape),
            closeTo(_defaults.rowHeight(multiplier, shape: shape) * shape, 1e-9),
          );
        }
      }
      // A portrait poster at the default size and at 1.
      expect(_defaults.cardWidth(0.7), closeTo(134.8, 0.1));
      expect(_defaults.cardWidth(1.0), closeTo(192.6, 0.1));
    });

    test('grows with the multiplier and with a wider shape', () {
      expect(_defaults.cardWidth(1.2), greaterThan(_defaults.cardWidth(1.0)));
      expect(_defaults.cardWidth(1.0, shape: 0.8), greaterThan(_defaults.cardWidth(1.0)));
    });
  });

  group('columns', () {
    test('round to the nearest count, at least two', () {
      // 3.4 cards of 100 with 8 between: 3; 3.6: 4.
      expect(posterGridColumns(3.4 * 108 - 8, 100), 3);
      expect(posterGridColumns(3.6 * 108 - 8, 100), 4);
      expect(posterGridColumns(100, 100), 2);
      expect(posterGridColumns(0, 100), 2);
    });

    test('have no ceiling: a wide window gets more posters, not bigger ones', () {
      expect(posterGridColumns(2400, 134.8), greaterThan(10));
    });
  });

  test('a grid card is within half a column of a row card at every width', () {
    for (final multiplier in [0.7, 1.0, 1.3]) {
      final target = _defaults.cardWidth(multiplier);
      final delegate = PosterGridDelegate(cellWidth: target, artRatio: 2 / 3, textBlockHeight: 40);
      for (var width = 500.0; width <= 3000; width += 37) {
        final count = posterGridColumns(width, target);
        final card = _firstCell(delegate, width).crossAxisExtent;
        // Whole columns fill the width: the nearest count misses the target
        // by at most half a column's share.
        expect((card - target).abs(), lessThanOrEqualTo((target + 8) / (2 * count) + 0.01),
            reason: 'at $width wide, $multiplier');
      }
      // Where many columns fit, that is a few percent.
      final wide = _firstCell(delegate, 2400).crossAxisExtent;
      expect((wide - target).abs() / target, lessThan(0.04));
    }
  });

  test('the cell is the picture whole and the text under it', () {
    const delegate = PosterGridDelegate(cellWidth: 150, artRatio: 2 / 3, textBlockHeight: 40);
    final cell = _firstCell(delegate, 1000);
    expect(cell.mainAxisExtent, closeTo(cell.crossAxisExtent * 3 / 2 + 40, 1e-9));
  });

  group('grid poster size setting', () {
    test('null follows the poster size', () {
      final settings = ClientSettingsModel.defaultModel().copyWith(posterSize: 1.2);
      expect(settings.gridPosterSize, isNull);
      expect(settings.gridPosterMultiplier, 1.2);
    });

    test('a value overrides it for grids only', () {
      final settings = ClientSettingsModel.defaultModel().copyWith(posterSize: 0.7, gridPosterSize: 1.1);
      expect(settings.gridPosterMultiplier, 1.1);
      expect(settings.posterSize, 0.7);
    });

    test('is stored and read back, and an old store has none', () {
      final settings = ClientSettingsModel.defaultModel().copyWith(gridPosterSize: 0.9);
      Map<String, dynamic> stored(ClientSettingsModel model) =>
          jsonDecode(jsonEncode(model.toJson())) as Map<String, dynamic>;
      expect(ClientSettingsModel.fromJson(stored(settings)).gridPosterSize, 0.9);
      final old = stored(settings)..remove('gridPosterSize');
      expect(ClientSettingsModel.fromJson(old).gridPosterSize, isNull);
    });
  });
}
