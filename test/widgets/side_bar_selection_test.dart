// Which side bar entry is lit on a library page: the library's own, and only
// it. The bar lit Home and the library together on a library opened from
// Home, and nothing at all on one whose address had no parameter after the
// library's id.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_items.dart';

void main() {
  final movies = ViewModel.createEmpty('lib-movies', CollectionType.movies);
  final shows = ViewModel.createEmpty('lib-shows', CollectionType.tvshows);

  test('a library opened with nothing after its id is still its page', () {
    expect(isLibraryPageOf('/dashboard/library?parentId=lib-shows', 'lib-shows'), isTrue);
    expect(isLibraryPageOf('/dashboard/library?parentId=lib-movies&sortOptions=sortName', 'lib-movies'), isTrue);
  });

  test('another library, several at once, or a saved filter is not', () {
    expect(isLibraryPageOf('/dashboard/library?parentId=lib-movies', 'lib-shows'), isFalse);
    expect(isLibraryPageOf('/dashboard/library?parentId=lib-movies&parentId=lib-shows', 'lib-movies'), isFalse);
    expect(isLibraryPageOf('/dashboard/library?parentId=lib-movies&parentId=filter-1', 'lib-movies'), isFalse);
    expect(isLibraryPageOf('/dashboard/library?parentIdx=lib-movies', 'lib-movies'), isFalse);
  });

  test('a listed library claims the page, so the tab under it is not lit too', () {
    expect(sideBarEntryClaims('/dashboard/library?parentId=lib-movies', [movies, shows], const []), isTrue);
    // A collection's page is no entry's: the tab it was opened on stays lit.
    expect(sideBarEntryClaims('/dashboard/library?parentId=boxset-1', [movies, shows], const []), isFalse);
    expect(sideBarEntryClaims('/dashboard', [movies, shows], const []), isFalse);
  });
}
