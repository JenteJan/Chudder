// The other tabs and pages: favourites, downloads, live TV and Seerr.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/providers/sync/downloads_overview_provider.dart';

import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/providers/seerr_dashboard_provider.dart';
import 'package:chudder/screens/live_tv/widgets/channel_row.dart';
import 'package:chudder/seerr/seerr_models.dart';

import 'harness/art.dart';
import 'harness/screen_app.dart';

/// Discover rows without a Seerr server: the rows the tab shows, filled in.
class _SeerrRows extends SeerrDashboard {
  static const _titles = [
    'Salt Road',
    'The Ninth Bridge',
    'Lowlands',
    'Comet Season',
    'Orchard Street',
    'Halfway House',
    'Blue Hour',
    'The Signal Keepers',
    'Riverlight',
    'Ashfall',
  ];

  static List<SeerrDashboardPosterModel> _row(String key, SeerrMediaType type, {int offset = 0}) => [
    for (var i = 0; i < 10; i++)
      SeerrDashboardPosterModel(
        id: '$key-$i',
        type: type,
        tmdbId: 1000 + i,
        title: _titles[(i + offset) % _titles.length],
        overview: 'A story about ${_titles[(i + offset) % _titles.length].toLowerCase()}.',
        images: ImagesData(
          primary: ImageData(path: artFile('seerr-$key-$i', ArtShape.poster), key: 'seerr-$key-$i'),
          backDrop: [ImageData(path: artFile('seerr-$key-$i-b', ArtShape.backdrop), key: 'seerr-$key-$i-b')],
        ),
        mediaStatus: SeerrMediaStatus.values[(i + offset) % 5],
        requestStatus: i % 3 == 0 ? SeerrRequestStatus.pending : SeerrRequestStatus.approved,
        jellyfinItemId: null,
        releaseYear: '${2020 + (i + offset) % 6}',
      ),
  ];

  @override
  SeerrDashboardModel build() => SeerrDashboardModel(
    recentRequests: _row('requests', SeerrMediaType.movie, offset: 3),
    trending: _row('trending', SeerrMediaType.movie),
    popularMovies: _row('movies', SeerrMediaType.movie, offset: 5),
    popularSeries: _row('series', SeerrMediaType.tvshow, offset: 2),
    expectedMovies: _row('expected', SeerrMediaType.movie, offset: 7),
  );

  @override
  Future<void> fetchDashboard() async {}
}

void main() {
  renderScreen('favourites', (r) async {
    await r.open('/favourites');
    await r.capture('favourites');
  });

  renderScreen('downloads', (r) async {
    // Two films and three episodes of a show "on the device": the overview
    // the tab reads, made from the catalogue rather than a database.
    final dir = Directory.systemTemp.path;
    SyncedItem synced(ItemBaseModel model, {String? parentId}) => SyncedItem(
      id: model.id,
      userId: 'user',
      parentId: parentId,
      path: dir,
      videoFileName: 'video.mkv',
      fileSize: 4 * 1024 * 1024 * 1024,
      fImages: model.images,
      userData: model.userData,
      itemModel: model,
    );
    final rootsOf = <SyncedItem>[];
    var workedOut = 0;
    await r.open(
      '/synced',
      overrides: [
        downloadsOverviewProvider.overrideWith((ref) async {
          workedOut++;
          DownloadedEntry entry(String id, [List<String> children = const []]) {
            final root = synced(ItemBaseModel.fromBaseDto(r.cat.get(id), ref));
            rootsOf.add(root);
            final files = children.isEmpty
                ? [root]
                : [for (final c in children) synced(ItemBaseModel.fromBaseDto(r.cat.get(c), ref), parentId: id)];
            return DownloadedEntry(
              root: root,
              files: files,
              onDevice: files,
              bytes: files.length * 4 * 1024 * 1024 * 1024,
              watchedOnDevice: children.isEmpty ? 0 : 1,
              heightLabel: '2160p',
              next: files.first,
            );
          }

          return DownloadsOverview(
            entries: [
              entry('movie-0'),
              entry('movie-7'),
              entry('show-0', ['ep-0-2-2', 'ep-0-2-3', 'ep-0-2-4']),
              entry('album-1-0'),
            ],
            labels: const {},
            pendingUserData: 0,
          );
        }),
      ],
      synced: rootsOf,
    );
    // Once: opening the page used to go over every download three times.
    expect(workedOut, 1);
    await r.capture('downloads');
  });

  renderScreen('live_tv', (r) async {
    // Opened from the library, on its tab, as the app opens it.
    await r.open('/libraries/live-tv?viewId=lib-livetv');
    await r.capture('live_tv');
  });

  // The guide by remote: down into the rows lands on a programme, right
  // moves along the row to the next one, and the cell shows the look's mark.
  renderScreen('live_tv_focus', sizes: [ScreenSize.tv], (r) async {
    // The library first, then the guide opened over it, as the remote gets
    // there: a link to both at once leaves the selection on the library.
    await r.open('/libraries');
    await r.go('/libraries/live-tv?viewId=lib-livetv');
    bool inGuide() {
      final focused = FocusManager.instance.primaryFocus?.context;
      return focused != null && focused.findAncestorWidgetOfExactType<ChannelRow>() != null;
    }

    for (var i = 0; i < 6 && !inGuide(); i++) {
      await press(r, LogicalKeyboardKey.arrowDown);
    }
    expect(inGuide(), isTrue, reason: 'down never reached a programme');
    final first = FocusManager.instance.primaryFocus;
    await press(r, LogicalKeyboardKey.arrowRight);
    expect(inGuide(), isTrue);
    expect(FocusManager.instance.primaryFocus, isNot(same(first)), reason: 'right did not move along the row');
    await r.capture('live_tv_focus');
  });

  renderScreen('seerr', (r) async {
    await r.open('/seerr', seerr: true, overrides: [seerrDashboardProvider.overrideWith(_SeerrRows.new)]);
    await r.capture('seerr');
  });
}
