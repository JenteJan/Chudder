// The top of a detail page in a portrait window - a phone at its real density
// with a short and a tall status bar, and a desktop window dragged tall and
// narrow - and in landscape windows, which keep the band they had.
//
// With real Blender artwork (fixtures/blender): a portrait window cuts the
// backdrop in at the sides to a tall box from the window's very top edge, and
// draws the poster there only when there is no backdrop. Posters carry their
// own title and credits, which landed under the page's title and buttons.

import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/screens/shared/detail_scaffold.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/widgets/shared/edge_faded_image.dart';

import 'harness/art.dart';
import 'harness/screen_app.dart';

const _fixtures = 'test/screens_render/fixtures/blender';

/// What a picture is: how it is decoded, and the file under it.
String _describe(ImageProvider image) => switch (image) {
  CoverResizeImage(:final imageProvider) => 'CoverResizeImage(${_describe(imageProvider)})',
  ResizeImage(:final imageProvider) => 'ResizeImage(${_describe(imageProvider)})',
  _ => '$image',
};

/// The sharp pictures at the top of the page, with where each starts.
List<(String, double)> _sharpArt() => [
  for (final element in find.byType(EdgeFadedImage).evaluate())
    (
      _describe((element.widget as EdgeFadedImage).image),
      (element.renderObject! as RenderBox).localToGlobal(Offset.zero).dy,
    ),
];

/// Gives film [id] a Blender film's name and art: its poster, its backdrop
/// unless [backdrop] is false, and its logo where it has one.
void _blenderFilm(ScreenRender r, String id, String slug, String name, {bool backdrop = true, bool logo = true}) {
  useRealArt(id, ArtShape.poster, '$_fixtures/${slug}_poster.jpg');
  useRealArt('$id-0', ArtShape.backdrop, '$_fixtures/${slug}_backdrop.jpg');
  if (logo) useRealArt(id, ArtShape.logo, '$_fixtures/${slug}_logo.png');
  r.cat.byId[id] = r.cat
      .get(id)
      .copyWith(
        name: name,
        originalTitle: name,
        imageTags: {'Primary': 'p1', if (logo) 'Logo': 'l1'},
        backdropImageTags: backdrop ? null : const [],
      );
}

void main() {
  // The page, the film it shows, and the file the tall art should come from.
  final pages = {
    'tall_bunny': ('movie-0', ('big_buck_bunny', 'Big Buck Bunny', true), 'big_buck_bunny_backdrop'),
    'tall_steel': ('movie-1', ('tears_of_steel', 'Tears of Steel', true), 'tears_of_steel_backdrop'),
    // No backdrop at all: the poster stands in.
    'tall_wing_it': ('movie-2', ('wing_it', 'Wing It!', false), 'wing_it_poster'),
    // An episode is drawn with its show's backdrop.
    'tall_episode': ('ep-0-2-3', null, 'show-0-0_backdrop'),
  };

  for (final MapEntry(key: screen, value: (id, film, expected)) in pages.entries) {
    Future<void> open(ScreenRender r, {double ratio = 1, double? statusBar}) async {
      if (film case (final slug, final name, final backdrop)) {
        _blenderFilm(r, id, slug, name, backdrop: backdrop, logo: slug != 'wing_it');
      }
      await r.open('/details?id=$id', devicePixelRatio: ratio, statusBar: statusBar);
    }

    void expectTallArt(ScreenRender r) {
      final art = _sharpArt();
      final tall = art.where((a) => a.$1.startsWith('CoverResizeImage') && a.$1.contains(expected)).toList();
      expect(tall, hasLength(1), reason: 'one tall picture, from $expected: $art');
      expect(tall.single.$2, 0, reason: 'from the window\'s top edge');
      expect(art, hasLength(1), reason: 'nothing else sharp at the top: $art');
    }

    for (final statusBar in [24.0, 52.0]) {
      final name = '${screen}_sb${statusBar.round()}';
      renderScreen(name, sizes: const [ScreenSize.phone], (r) async {
        await open(r, ratio: 2.625, statusBar: statusBar);
        await r.capture(name);
        expectTallArt(r);
        // Decoded for the phone's own pixels, in steps, and capped: across
        // the width, and the tall box's height.
        final size = r.size.size;
        final image = find
            .byType(EdgeFadedImage)
            .evaluate()
            .map((e) => (e.widget as EdgeFadedImage).image)
            .whereType<CoverResizeImage>()
            .single;
        expect(image.width, decodeBucket(size.width * 2.625));
        expect(image.height, decodeBucket(detailTallArtworkHeight(size) * 2.625).clamp(1, 1440));
      });
    }

    renderScreen(screen, sizes: const [ScreenSize.narrow, ScreenSize.desktop, ScreenSize.tv], (r) async {
      await open(r);
      await r.capture(screen);
      if (r.size == ScreenSize.narrow) {
        // A desktop window the shape of a phone gets what a phone gets.
        expectTallArt(r);
      } else {
        // Landscape keeps the band it had: the backdrop at the band's own
        // decode, never a tall cut, and never the poster beside one.
        final art = _sharpArt();
        expect(art.where((a) => a.$1.startsWith('CoverResizeImage')), isEmpty, reason: '$art');
        if (film?.$3 ?? true) {
          expect(art.where((a) => a.$1.contains('backdrop')), isNotEmpty, reason: '$art');
          expect(art.where((a) => a.$1.contains('_poster')), isEmpty, reason: '$art');
        }
      }
    });
  }
}
