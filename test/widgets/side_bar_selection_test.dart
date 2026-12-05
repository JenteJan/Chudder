// Which side bar entry is lit on a library page: the library's own, and only
// it. The bar lit Home and the library together on a library opened from
// Home. Found from what the page was opened on (see libraryPageParents), not
// from its address, which auto_route empties when a page above it is popped:
// test/screens_render/library_tab_back_test.dart walks that through the app.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/models/library_filters_model.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_items.dart';

void main() {
  final movies = ViewModel.createEmpty('lib-movies', CollectionType.movies);
  final shows = ViewModel.createEmpty('lib-shows', CollectionType.tvshows);

  test('a library page opened on one library is its page', () {
    expect(isLibraryPageOf(['lib-shows'], 'lib-shows'), isTrue);
  });

  test(
    'another library, several at once, a saved filter or no library page is not',
    () {
      expect(isLibraryPageOf(['lib-movies'], 'lib-shows'), isFalse);
      expect(
        isLibraryPageOf(['lib-movies', 'lib-shows'], 'lib-movies'),
        isFalse,
      );
      expect(
        isLibraryPageOf(['lib-movies', "[<'filter-1'>]"], 'lib-movies'),
        isFalse,
      );
      expect(isLibraryPageOf(const [], 'lib-movies'), isFalse);
      expect(isLibraryPageOf(null, 'lib-movies'), isFalse);
    },
  );

  test(
    'a listed library or a saved filter claims the page, so the tab under it is not lit too',
    () {
      expect(
        sideBarEntryClaims(['lib-movies'], [movies, shows], const []),
        isTrue,
      );
      // A collection's page is no entry's: the tab it was opened on stays lit.
      expect(
        sideBarEntryClaims(['boxset-1'], [movies, shows], const []),
        isFalse,
      );
      expect(sideBarEntryClaims(null, [movies, shows], const []), isFalse);

      final filter = LibraryFiltersModel(
        id: 'f1',
        name: 'Unwatched',
        isFavourite: false,
        ids: ['lib-movies'],
      );
      expect(
        sideBarEntryClaims(
          ['lib-movies', filter.navKey.toString()],
          [movies, shows],
          [filter],
        ),
        isTrue,
      );
    },
  );
}
