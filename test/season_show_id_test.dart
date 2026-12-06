// The show a season belongs to. Jellyfin 12 leaves ParentId out of a show's
// seasons unless it is asked for, and the series a season handed on to
// syncing was built from that parent: an empty id, and syncing a season
// failed with "something went wrong" (upstream Fladder #1160).

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/items/season_model.dart';

SeasonModel _stored({required String seriesId, required String? parentId}) => SeasonModel(
  parentImages: null,
  seasonName: 'Season 1',
  episodeCount: 10,
  seriesId: seriesId,
  season: 1,
  seriesName: 'Show',
  name: 'Season 1',
  id: 'season',
  overview: const OverviewModel(),
  parentId: parentId,
  playlistId: null,
  images: null,
  childCount: 10,
  primaryRatio: null,
  userData: const UserData(),
  canDelete: null,
  canDownload: null,
);

void main() {
  test('a season from Jellyfin 12 without a parent leads to its show', () {
    final season = SeasonModel.fromBaseDto(
      const dto.BaseItemDto(id: 'season', name: 'Season 1', seriesId: 'show', seriesName: 'Show', indexNumber: 1),
      null,
    );
    expect(season.parentBaseModel.id, 'show');
    expect(season.showId, 'show');
  });

  test('a season whose parent is not the show still leads to the show', () {
    final season = SeasonModel.fromBaseDto(
      const dto.BaseItemDto(id: 'season', name: 'Season 1', seriesId: 'show', parentId: 'folder', indexNumber: 1),
      null,
    );
    expect(season.parentBaseModel.id, 'show');
  });

  test('the parent stands in only for a season stored without a show', () {
    expect(_stored(seriesId: '', parentId: 'show').parentBaseModel.id, 'show');
    expect(_stored(seriesId: 'show', parentId: 'folder').parentBaseModel.id, 'show');
    expect(_stored(seriesId: '', parentId: null).parentBaseModel.id, '');
  });
}
