// A collection's header artwork: backdrops may come from a film in it, its
// logo never does - a film's logo is that film's name, not the collection's.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/providers/items/collection_details_provider.dart';

ItemBaseModel _item(String id, ImagesData images, BaseItemKind kind) => ItemBaseModel(
  name: id,
  id: id,
  overview: const OverviewModel(),
  parentId: null,
  playlistId: null,
  images: images,
  childCount: null,
  primaryRatio: null,
  userData: const UserData(),
  canDownload: null,
  canDelete: null,
  jellyType: kind,
);

ImageData _image(String key) => ImageData(path: '/nowhere/$key.png', key: key);

void main() {
  final film = _item(
    'film',
    ImagesData(backDrop: [_image('film_backdrop')], logo: _image('film_logo')),
    BaseItemKind.movie,
  );

  test('a collection without a logo keeps its name, not a film\'s logo', () {
    final details = CollectionDetails(
      collection: _item('set', ImagesData(primary: _image('set_poster')), BaseItemKind.boxset),
      children: [film],
      loading: false,
    );
    final images = details.effectiveImages!;
    expect(images.logo, isNull);
    expect(images.backDrop?.single.key, 'film_backdrop');
    expect(images.primary?.key, 'set_poster');
  });

  test('a collection\'s own logo and backdrops are its own', () {
    final details = CollectionDetails(
      collection: _item(
        'set',
        ImagesData(backDrop: [_image('set_backdrop')], logo: _image('set_logo')),
        BaseItemKind.boxset,
      ),
      children: [film],
      loading: false,
    );
    final images = details.effectiveImages!;
    expect(images.logo?.key, 'set_logo');
    expect(images.backDrop?.single.key, 'set_backdrop');
  });
}
