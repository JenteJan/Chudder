// A season's pictures: its own, and the show's for every kind it has none
// of. Jellyfin 12 sends seasons without a poster of their own, and the whole
// images object of the season stood in the way of the show's.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/items/season_model.dart';
import 'package:chudder/models/items/series_model.dart';

ImageData _image(String key) => ImageData(path: 'https://media.example/$key', key: key);

SeasonModel _season({ImagesData? images, ImagesData? parentImages, UserData userData = const UserData()}) =>
    SeasonModel(
      parentImages: parentImages,
      seasonName: 'Season 1',
      episodeCount: 10,
      seriesId: 'show',
      season: 1,
      seriesName: 'Show',
      name: 'Season 1',
      id: 'season',
      overview: const OverviewModel(),
      parentId: 'show',
      playlistId: null,
      images: images,
      childCount: 10,
      primaryRatio: null,
      userData: userData,
      canDelete: null,
      canDownload: null,
    );

void main() {
  final show = ImagesData(
    primary: _image('show-poster'),
    thumb: _image('show-thumb'),
    backDrop: [_image('show-backdrop-1'), _image('show-backdrop-2')],
    logo: _image('show-logo'),
  );

  test('a season with no poster of its own shows the show\'s', () {
    final season = _season(
      images: ImagesData(backDrop: const []),
      parentImages: show,
    );
    expect(season.getPosters?.primary?.key, 'show-poster');
    expect(season.getPosters?.thumb?.key, 'show-thumb');
    expect(season.getPosters?.logo?.key, 'show-logo');
    expect(season.getPosters?.backDrop?.map((image) => image.key), ['show-backdrop-1', 'show-backdrop-2']);
  });

  test('what the season has of its own comes first, kind by kind', () {
    final season = _season(
      images: ImagesData(primary: _image('season-poster'), backDrop: [_image('season-backdrop')]),
      parentImages: show,
    );
    expect(season.getPosters?.primary?.key, 'season-poster');
    expect(season.getPosters?.backDrop?.single.key, 'season-backdrop');
    expect(season.getPosters?.logo?.key, 'show-logo');
  });

  test('no images at all is the show\'s, and none from either is none', () {
    expect(_season(parentImages: show).getPosters?.primary?.key, 'show-poster');
    expect(_season().getPosters, isNull);
    expect(_season(images: ImagesData()).getPosters?.primary, isNull);
  });

  test('the backdrop picked from the show\'s stays the same one', () {
    final season = _season(images: ImagesData(), parentImages: show);
    final first = season.getPosters?.randomBackDrop;
    for (var i = 0; i < 20; i++) {
      expect(season.getPosters?.randomBackDrop, same(first));
    }
  });

  test('a show or a season has no resume bar, whatever the server says', () {
    const halfWatched = UserData(progress: 40);
    expect(_season(userData: halfWatched).progress, 0);
    const series = SeriesModel(
      originalTitle: 'Show',
      sortName: 'Show',
      status: '',
      name: 'Show',
      id: 'show',
      overview: OverviewModel(),
      parentId: null,
      playlistId: null,
      images: null,
      childCount: 10,
      primaryRatio: null,
      userData: halfWatched,
    );
    expect(series.progress, 0);
  });
}
