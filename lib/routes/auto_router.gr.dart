// dart format width=80
// GENERATED CODE - DO NOT MODIFY BY HAND

// **************************************************************************
// AutoRouterGenerator
// **************************************************************************

// ignore_for_file: type=lint
// coverage:ignore-file

// ignore_for_file: no_leading_underscores_for_library_prefixes

import 'package:auto_route/auto_route.dart' as _i34;
import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart' as _i40;
import 'package:chudder/models/item_base_model.dart' as _i36;
import 'package:chudder/models/items/item_shared_models.dart' as _i39;
import 'package:chudder/models/items/photo_queue_source.dart' as _i43;
import 'package:chudder/models/items/photos_model.dart' as _i42;
import 'package:chudder/models/library_search/library_search_options.dart'
    as _i38;
import 'package:chudder/models/seerr/seerr_dashboard_model.dart' as _i44;
import 'package:chudder/routes/nested_details_screen.dart' as _i13;
import 'package:chudder/screens/control_panel/control_active_tasks_page.dart'
    as _i3;
import 'package:chudder/screens/control_panel/control_dashboard_page.dart'
    as _i4;
import 'package:chudder/screens/control_panel/control_libraries_page.dart'
    as _i5;
import 'package:chudder/screens/control_panel/control_livetv_page.dart' as _i6;
import 'package:chudder/screens/control_panel/control_panel_screen.dart' as _i7;
import 'package:chudder/screens/control_panel/control_panel_selection_screen.dart'
    as _i8;
import 'package:chudder/screens/control_panel/control_server_page.dart' as _i9;
import 'package:chudder/screens/control_panel/control_user_edit_page.dart'
    as _i10;
import 'package:chudder/screens/control_panel/control_users_page.dart' as _i11;
import 'package:chudder/screens/dashboard/dashboard_screen.dart' as _i12;
import 'package:chudder/screens/favourites/favourites_screen.dart' as _i14;
import 'package:chudder/screens/home_screen.dart' as _i15;
import 'package:chudder/screens/labels/label_screen.dart' as _i16;
import 'package:chudder/screens/labels/labels_screen.dart' as _i17;
import 'package:chudder/screens/library/library_screen.dart' as _i18;
import 'package:chudder/screens/library_search/library_search_screen.dart'
    as _i19;
import 'package:chudder/screens/live_tv/live_tv_screen.dart' as _i20;
import 'package:chudder/screens/local_media/local_media_screen.dart' as _i21;
import 'package:chudder/screens/login/lock_screen.dart' as _i22;
import 'package:chudder/screens/login/login_screen.dart' as _i23;
import 'package:chudder/screens/photo_viewer/photo_viewer_screen.dart' as _i24;
import 'package:chudder/screens/seerr/seerr_details_screen.dart' as _i27;
import 'package:chudder/screens/seerr/seerr_screen.dart' as _i28;
import 'package:chudder/screens/seerr/seerr_search_screen.dart' as _i29;
import 'package:chudder/screens/settings/about_settings_page.dart' as _i1;
import 'package:chudder/screens/settings/client_settings_page.dart' as _i2;
import 'package:chudder/screens/settings/player_settings_page.dart' as _i25;
import 'package:chudder/screens/settings/profile_settings_page.dart' as _i26;
import 'package:chudder/screens/settings/settings_screen.dart' as _i30;
import 'package:chudder/screens/settings/settings_selection_screen.dart'
    as _i31;
import 'package:chudder/screens/splash_screen.dart' as _i32;
import 'package:chudder/screens/syncing/synced_screen.dart' as _i33;
import 'package:chudder/seerr/seerr_models.dart' as _i45;
import 'package:collection/collection.dart' as _i41;
import 'package:flutter/foundation.dart' as _i37;
import 'package:flutter/widgets.dart' as _i35;

/// generated route for
/// [_i1.AboutSettingsPage]
class AboutSettingsRoute extends _i34.PageRouteInfo<void> {
  const AboutSettingsRoute({List<_i34.PageRouteInfo>? children})
    : super(AboutSettingsRoute.name, initialChildren: children);

  static const String name = 'AboutSettingsRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i1.AboutSettingsPage();
    },
  );
}

/// generated route for
/// [_i2.ClientSettingsPage]
class ClientSettingsRoute extends _i34.PageRouteInfo<void> {
  const ClientSettingsRoute({List<_i34.PageRouteInfo>? children})
    : super(ClientSettingsRoute.name, initialChildren: children);

  static const String name = 'ClientSettingsRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i2.ClientSettingsPage();
    },
  );
}

/// generated route for
/// [_i3.ControlActiveTasksPage]
class ControlActiveTasksRoute extends _i34.PageRouteInfo<void> {
  const ControlActiveTasksRoute({List<_i34.PageRouteInfo>? children})
    : super(ControlActiveTasksRoute.name, initialChildren: children);

  static const String name = 'ControlActiveTasksRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i3.ControlActiveTasksPage();
    },
  );
}

/// generated route for
/// [_i4.ControlDashboardPage]
class ControlDashboardRoute extends _i34.PageRouteInfo<void> {
  const ControlDashboardRoute({List<_i34.PageRouteInfo>? children})
    : super(ControlDashboardRoute.name, initialChildren: children);

  static const String name = 'ControlDashboardRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i4.ControlDashboardPage();
    },
  );
}

/// generated route for
/// [_i5.ControlLibrariesPage]
class ControlLibrariesRoute extends _i34.PageRouteInfo<void> {
  const ControlLibrariesRoute({List<_i34.PageRouteInfo>? children})
    : super(ControlLibrariesRoute.name, initialChildren: children);

  static const String name = 'ControlLibrariesRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i5.ControlLibrariesPage();
    },
  );
}

/// generated route for
/// [_i6.ControlLiveTvPage]
class ControlLiveTvRoute extends _i34.PageRouteInfo<void> {
  const ControlLiveTvRoute({List<_i34.PageRouteInfo>? children})
    : super(ControlLiveTvRoute.name, initialChildren: children);

  static const String name = 'ControlLiveTvRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i6.ControlLiveTvPage();
    },
  );
}

/// generated route for
/// [_i7.ControlPanelScreen]
class ControlPanelRoute extends _i34.PageRouteInfo<void> {
  const ControlPanelRoute({List<_i34.PageRouteInfo>? children})
    : super(ControlPanelRoute.name, initialChildren: children);

  static const String name = 'ControlPanelRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i7.ControlPanelScreen();
    },
  );
}

/// generated route for
/// [_i8.ControlPanelSelectionScreen]
class ControlPanelSelectionRoute extends _i34.PageRouteInfo<void> {
  const ControlPanelSelectionRoute({List<_i34.PageRouteInfo>? children})
    : super(ControlPanelSelectionRoute.name, initialChildren: children);

  static const String name = 'ControlPanelSelectionRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i8.ControlPanelSelectionScreen();
    },
  );
}

/// generated route for
/// [_i9.ControlServerPage]
class ControlServerRoute extends _i34.PageRouteInfo<void> {
  const ControlServerRoute({List<_i34.PageRouteInfo>? children})
    : super(ControlServerRoute.name, initialChildren: children);

  static const String name = 'ControlServerRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i9.ControlServerPage();
    },
  );
}

/// generated route for
/// [_i10.ControlUserEditPage]
class ControlUserEditRoute
    extends _i34.PageRouteInfo<ControlUserEditRouteArgs> {
  ControlUserEditRoute({
    String? userId,
    _i35.Key? key,
    List<_i34.PageRouteInfo>? children,
  }) : super(
         ControlUserEditRoute.name,
         args: ControlUserEditRouteArgs(userId: userId, key: key),
         rawQueryParams: {'userId': userId},
         initialChildren: children,
       );

  static const String name = 'ControlUserEditRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      final queryParams = data.queryParams;
      final args = data.argsAs<ControlUserEditRouteArgs>(
        orElse: () =>
            ControlUserEditRouteArgs(userId: queryParams.optString('userId')),
      );
      return _i10.ControlUserEditPage(userId: args.userId, key: args.key);
    },
  );
}

class ControlUserEditRouteArgs {
  const ControlUserEditRouteArgs({this.userId, this.key});

  final String? userId;

  final _i35.Key? key;

  @override
  String toString() {
    return 'ControlUserEditRouteArgs{userId: $userId, key: $key}';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ControlUserEditRouteArgs) return false;
    return userId == other.userId && key == other.key;
  }

  @override
  int get hashCode => userId.hashCode ^ key.hashCode;
}

/// generated route for
/// [_i11.ControlUsersPage]
class ControlUsersRoute extends _i34.PageRouteInfo<void> {
  const ControlUsersRoute({List<_i34.PageRouteInfo>? children})
    : super(ControlUsersRoute.name, initialChildren: children);

  static const String name = 'ControlUsersRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i11.ControlUsersPage();
    },
  );
}

/// generated route for
/// [_i12.DashboardScreen]
class DashboardRoute extends _i34.PageRouteInfo<void> {
  const DashboardRoute({List<_i34.PageRouteInfo>? children})
    : super(DashboardRoute.name, initialChildren: children);

  static const String name = 'DashboardRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i12.DashboardScreen();
    },
  );
}

/// generated route for
/// [_i13.DetailsScreen]
class DetailsRoute extends _i34.PageRouteInfo<DetailsRouteArgs> {
  DetailsRoute({
    String id = '',
    _i36.ItemBaseModel? item,
    Object? tag,
    _i37.Key? key,
    List<_i34.PageRouteInfo>? children,
  }) : super(
         DetailsRoute.name,
         args: DetailsRouteArgs(id: id, item: item, tag: tag, key: key),
         rawQueryParams: {'id': id},
         initialChildren: children,
       );

  static const String name = 'DetailsRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      final queryParams = data.queryParams;
      final args = data.argsAs<DetailsRouteArgs>(
        orElse: () => DetailsRouteArgs(id: queryParams.getString('id', '')),
      );
      return _i13.DetailsScreen(
        id: args.id,
        item: args.item,
        tag: args.tag,
        key: args.key,
      );
    },
  );
}

class DetailsRouteArgs {
  const DetailsRouteArgs({this.id = '', this.item, this.tag, this.key});

  final String id;

  final _i36.ItemBaseModel? item;

  final Object? tag;

  final _i37.Key? key;

  @override
  String toString() {
    return 'DetailsRouteArgs{id: $id, item: $item, tag: $tag, key: $key}';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! DetailsRouteArgs) return false;
    return id == other.id &&
        item == other.item &&
        tag == other.tag &&
        key == other.key;
  }

  @override
  int get hashCode => id.hashCode ^ item.hashCode ^ tag.hashCode ^ key.hashCode;
}

/// generated route for
/// [_i14.FavouritesScreen]
class FavouritesRoute extends _i34.PageRouteInfo<void> {
  const FavouritesRoute({List<_i34.PageRouteInfo>? children})
    : super(FavouritesRoute.name, initialChildren: children);

  static const String name = 'FavouritesRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i14.FavouritesScreen();
    },
  );
}

/// generated route for
/// [_i15.HomeScreen]
class HomeRoute extends _i34.PageRouteInfo<void> {
  const HomeRoute({List<_i34.PageRouteInfo>? children})
    : super(HomeRoute.name, initialChildren: children);

  static const String name = 'HomeRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i15.HomeScreen();
    },
  );
}

/// generated route for
/// [_i16.LabelScreen]
class LabelRoute extends _i34.PageRouteInfo<LabelRouteArgs> {
  LabelRoute({
    required String labelId,
    _i35.Key? key,
    List<_i34.PageRouteInfo>? children,
  }) : super(
         LabelRoute.name,
         args: LabelRouteArgs(labelId: labelId, key: key),
         rawPathParams: {'labelId': labelId},
         initialChildren: children,
       );

  static const String name = 'LabelRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      final pathParams = data.inheritedPathParams;
      final args = data.argsAs<LabelRouteArgs>(
        orElse: () => LabelRouteArgs(labelId: pathParams.getString('labelId')),
      );
      return _i16.LabelScreen(labelId: args.labelId, key: args.key);
    },
  );
}

class LabelRouteArgs {
  const LabelRouteArgs({required this.labelId, this.key});

  final String labelId;

  final _i35.Key? key;

  @override
  String toString() {
    return 'LabelRouteArgs{labelId: $labelId, key: $key}';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! LabelRouteArgs) return false;
    return labelId == other.labelId && key == other.key;
  }

  @override
  int get hashCode => labelId.hashCode ^ key.hashCode;
}

/// generated route for
/// [_i17.LabelsScreen]
class LabelsRoute extends _i34.PageRouteInfo<void> {
  const LabelsRoute({List<_i34.PageRouteInfo>? children})
    : super(LabelsRoute.name, initialChildren: children);

  static const String name = 'LabelsRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i17.LabelsScreen();
    },
  );
}

/// generated route for
/// [_i18.LibraryScreen]
class LibraryRoute extends _i34.PageRouteInfo<void> {
  const LibraryRoute({List<_i34.PageRouteInfo>? children})
    : super(LibraryRoute.name, initialChildren: children);

  static const String name = 'LibraryRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i18.LibraryScreen();
    },
  );
}

/// generated route for
/// [_i19.LibrarySearchScreen]
class LibrarySearchRoute extends _i34.PageRouteInfo<LibrarySearchRouteArgs> {
  LibrarySearchRoute({
    String? query,
    List<String>? parentId,
    bool? favourites,
    _i38.SortingOrder? sortOrder,
    _i38.SortingOptions? sortingOptions,
    Map<_i36.FladderItemType, bool>? types,
    Map<String, bool>? genres,
    Map<_i39.Studio, bool>? studios,
    Map<_i40.ItemFilter, bool>? itemFilters,
    Map<String, bool>? tags,
    Map<int, bool>? years,
    bool? recursive,
    bool? isDefault,
    _i36.ItemBaseModel? pickForCollection,
    bool focusSearch = false,
    _i37.Key? key,
    List<_i34.PageRouteInfo>? children,
  }) : super(
         LibrarySearchRoute.name,
         args: LibrarySearchRouteArgs(
           query: query,
           parentId: parentId,
           favourites: favourites,
           sortOrder: sortOrder,
           sortingOptions: sortingOptions,
           types: types,
           genres: genres,
           studios: studios,
           itemFilters: itemFilters,
           tags: tags,
           years: years,
           recursive: recursive,
           isDefault: isDefault,
           pickForCollection: pickForCollection,
           focusSearch: focusSearch,
           key: key,
         ),
         rawQueryParams: {
           'query': query,
           'parentId': parentId,
           'favourites': favourites,
           'sortOrder': sortOrder,
           'sortOptions': sortingOptions,
           'itemTypes': types,
           'genres': genres,
           'studios': studios,
           'itemFilters': itemFilters,
           'tags': tags,
           'years': years,
           'recursive': recursive,
           'isDefault': isDefault,
         },
         initialChildren: children,
       );

  static const String name = 'LibrarySearchRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      final queryParams = data.queryParams;
      final args = data.argsAs<LibrarySearchRouteArgs>(
        orElse: () => LibrarySearchRouteArgs(
          query: queryParams.optString('query'),
          parentId: queryParams.optList('parentId'),
          favourites: queryParams.optBool('favourites'),
          sortOrder: queryParams.get('sortOrder'),
          sortingOptions: queryParams.get('sortOptions'),
          types: queryParams.get('itemTypes'),
          genres: queryParams.get('genres'),
          studios: queryParams.get('studios'),
          itemFilters: queryParams.get('itemFilters'),
          tags: queryParams.get('tags'),
          years: queryParams.get('years'),
          recursive: queryParams.optBool('recursive'),
          isDefault: queryParams.optBool('isDefault'),
        ),
      );
      return _i19.LibrarySearchScreen(
        query: args.query,
        parentId: args.parentId,
        favourites: args.favourites,
        sortOrder: args.sortOrder,
        sortingOptions: args.sortingOptions,
        types: args.types,
        genres: args.genres,
        studios: args.studios,
        itemFilters: args.itemFilters,
        tags: args.tags,
        years: args.years,
        recursive: args.recursive,
        isDefault: args.isDefault,
        pickForCollection: args.pickForCollection,
        focusSearch: args.focusSearch,
        key: args.key,
      );
    },
  );
}

class LibrarySearchRouteArgs {
  const LibrarySearchRouteArgs({
    this.query,
    this.parentId,
    this.favourites,
    this.sortOrder,
    this.sortingOptions,
    this.types,
    this.genres,
    this.studios,
    this.itemFilters,
    this.tags,
    this.years,
    this.recursive,
    this.isDefault,
    this.pickForCollection,
    this.focusSearch = false,
    this.key,
  });

  final String? query;

  final List<String>? parentId;

  final bool? favourites;

  final _i38.SortingOrder? sortOrder;

  final _i38.SortingOptions? sortingOptions;

  final Map<_i36.FladderItemType, bool>? types;

  final Map<String, bool>? genres;

  final Map<_i39.Studio, bool>? studios;

  final Map<_i40.ItemFilter, bool>? itemFilters;

  final Map<String, bool>? tags;

  final Map<int, bool>? years;

  final bool? recursive;

  final bool? isDefault;

  final _i36.ItemBaseModel? pickForCollection;

  final bool focusSearch;

  final _i37.Key? key;

  @override
  String toString() {
    return 'LibrarySearchRouteArgs{query: $query, parentId: $parentId, favourites: $favourites, sortOrder: $sortOrder, sortingOptions: $sortingOptions, types: $types, genres: $genres, studios: $studios, itemFilters: $itemFilters, tags: $tags, years: $years, recursive: $recursive, isDefault: $isDefault, pickForCollection: $pickForCollection, focusSearch: $focusSearch, key: $key}';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! LibrarySearchRouteArgs) return false;
    return query == other.query &&
        const _i41.ListEquality<String>().equals(parentId, other.parentId) &&
        favourites == other.favourites &&
        sortOrder == other.sortOrder &&
        sortingOptions == other.sortingOptions &&
        const _i41.MapEquality<_i36.FladderItemType, bool>().equals(
          types,
          other.types,
        ) &&
        const _i41.MapEquality<String, bool>().equals(genres, other.genres) &&
        const _i41.MapEquality<_i39.Studio, bool>().equals(
          studios,
          other.studios,
        ) &&
        const _i41.MapEquality<_i40.ItemFilter, bool>().equals(
          itemFilters,
          other.itemFilters,
        ) &&
        const _i41.MapEquality<String, bool>().equals(tags, other.tags) &&
        const _i41.MapEquality<int, bool>().equals(years, other.years) &&
        recursive == other.recursive &&
        isDefault == other.isDefault &&
        pickForCollection == other.pickForCollection &&
        focusSearch == other.focusSearch &&
        key == other.key;
  }

  @override
  int get hashCode =>
      query.hashCode ^
      const _i41.ListEquality<String>().hash(parentId) ^
      favourites.hashCode ^
      sortOrder.hashCode ^
      sortingOptions.hashCode ^
      const _i41.MapEquality<_i36.FladderItemType, bool>().hash(types) ^
      const _i41.MapEquality<String, bool>().hash(genres) ^
      const _i41.MapEquality<_i39.Studio, bool>().hash(studios) ^
      const _i41.MapEquality<_i40.ItemFilter, bool>().hash(itemFilters) ^
      const _i41.MapEquality<String, bool>().hash(tags) ^
      const _i41.MapEquality<int, bool>().hash(years) ^
      recursive.hashCode ^
      isDefault.hashCode ^
      pickForCollection.hashCode ^
      focusSearch.hashCode ^
      key.hashCode;
}

/// generated route for
/// [_i20.LiveTvScreen]
class LiveTvRoute extends _i34.PageRouteInfo<LiveTvRouteArgs> {
  LiveTvRoute({
    String viewId = "",
    _i35.Key? key,
    List<_i34.PageRouteInfo>? children,
  }) : super(
         LiveTvRoute.name,
         args: LiveTvRouteArgs(viewId: viewId, key: key),
         rawQueryParams: {'viewId': viewId},
         initialChildren: children,
       );

  static const String name = 'LiveTvRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      final queryParams = data.queryParams;
      final args = data.argsAs<LiveTvRouteArgs>(
        orElse: () =>
            LiveTvRouteArgs(viewId: queryParams.getString('viewId', "")),
      );
      return _i20.LiveTvScreen(viewId: args.viewId, key: args.key);
    },
  );
}

class LiveTvRouteArgs {
  const LiveTvRouteArgs({this.viewId = "", this.key});

  final String viewId;

  final _i35.Key? key;

  @override
  String toString() {
    return 'LiveTvRouteArgs{viewId: $viewId, key: $key}';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! LiveTvRouteArgs) return false;
    return viewId == other.viewId && key == other.key;
  }

  @override
  int get hashCode => viewId.hashCode ^ key.hashCode;
}

/// generated route for
/// [_i21.LocalMediaScreen]
class LocalMediaRoute extends _i34.PageRouteInfo<void> {
  const LocalMediaRoute({List<_i34.PageRouteInfo>? children})
    : super(LocalMediaRoute.name, initialChildren: children);

  static const String name = 'LocalMediaRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i21.LocalMediaScreen();
    },
  );
}

/// generated route for
/// [_i22.LockScreen]
class LockRoute extends _i34.PageRouteInfo<void> {
  const LockRoute({List<_i34.PageRouteInfo>? children})
    : super(LockRoute.name, initialChildren: children);

  static const String name = 'LockRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i22.LockScreen();
    },
  );
}

/// generated route for
/// [_i23.LoginScreen]
class LoginRoute extends _i34.PageRouteInfo<LoginRouteArgs> {
  LoginRoute({
    String? authLink,
    _i35.Key? key,
    List<_i34.PageRouteInfo>? children,
  }) : super(
         LoginRoute.name,
         args: LoginRouteArgs(authLink: authLink, key: key),
         rawQueryParams: {'authLink': authLink},
         initialChildren: children,
       );

  static const String name = 'LoginRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      final queryParams = data.queryParams;
      final args = data.argsAs<LoginRouteArgs>(
        orElse: () =>
            LoginRouteArgs(authLink: queryParams.optString('authLink')),
      );
      return _i23.LoginScreen(authLink: args.authLink, key: args.key);
    },
  );
}

class LoginRouteArgs {
  const LoginRouteArgs({this.authLink, this.key});

  final String? authLink;

  final _i35.Key? key;

  @override
  String toString() {
    return 'LoginRouteArgs{authLink: $authLink, key: $key}';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! LoginRouteArgs) return false;
    return authLink == other.authLink && key == other.key;
  }

  @override
  int get hashCode => authLink.hashCode ^ key.hashCode;
}

/// generated route for
/// [_i24.PhotoViewerScreen]
class PhotoViewerRoute extends _i34.PageRouteInfo<PhotoViewerRouteArgs> {
  PhotoViewerRoute({
    List<_i42.PhotoModel>? items,
    String? selected,
    _i43.PhotoQueueSource? photoQueueSource,
    _i35.Key? key,
    List<_i34.PageRouteInfo>? children,
  }) : super(
         PhotoViewerRoute.name,
         args: PhotoViewerRouteArgs(
           items: items,
           selected: selected,
           photoQueueSource: photoQueueSource,
           key: key,
         ),
         rawQueryParams: {'selectedId': selected},
         initialChildren: children,
       );

  static const String name = 'PhotoViewerRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      final queryParams = data.queryParams;
      final args = data.argsAs<PhotoViewerRouteArgs>(
        orElse: () =>
            PhotoViewerRouteArgs(selected: queryParams.optString('selectedId')),
      );
      return _i24.PhotoViewerScreen(
        items: args.items,
        selected: args.selected,
        photoQueueSource: args.photoQueueSource,
        key: args.key,
      );
    },
  );
}

class PhotoViewerRouteArgs {
  const PhotoViewerRouteArgs({
    this.items,
    this.selected,
    this.photoQueueSource,
    this.key,
  });

  final List<_i42.PhotoModel>? items;

  final String? selected;

  final _i43.PhotoQueueSource? photoQueueSource;

  final _i35.Key? key;

  @override
  String toString() {
    return 'PhotoViewerRouteArgs{items: $items, selected: $selected, photoQueueSource: $photoQueueSource, key: $key}';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! PhotoViewerRouteArgs) return false;
    return const _i41.ListEquality<_i42.PhotoModel>().equals(
          items,
          other.items,
        ) &&
        selected == other.selected &&
        photoQueueSource == other.photoQueueSource &&
        key == other.key;
  }

  @override
  int get hashCode =>
      const _i41.ListEquality<_i42.PhotoModel>().hash(items) ^
      selected.hashCode ^
      photoQueueSource.hashCode ^
      key.hashCode;
}

/// generated route for
/// [_i25.PlayerSettingsPage]
class PlayerSettingsRoute extends _i34.PageRouteInfo<void> {
  const PlayerSettingsRoute({List<_i34.PageRouteInfo>? children})
    : super(PlayerSettingsRoute.name, initialChildren: children);

  static const String name = 'PlayerSettingsRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i25.PlayerSettingsPage();
    },
  );
}

/// generated route for
/// [_i26.ProfileSettingsPage]
class ProfileSettingsRoute extends _i34.PageRouteInfo<void> {
  const ProfileSettingsRoute({List<_i34.PageRouteInfo>? children})
    : super(ProfileSettingsRoute.name, initialChildren: children);

  static const String name = 'ProfileSettingsRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i26.ProfileSettingsPage();
    },
  );
}

/// generated route for
/// [_i27.SeerrDetailsScreen]
class SeerrDetailsRoute extends _i34.PageRouteInfo<SeerrDetailsRouteArgs> {
  SeerrDetailsRoute({
    required String mediaType,
    required int tmdbId,
    _i44.SeerrDashboardPosterModel? poster,
    _i35.Key? key,
    List<_i34.PageRouteInfo>? children,
  }) : super(
         SeerrDetailsRoute.name,
         args: SeerrDetailsRouteArgs(
           mediaType: mediaType,
           tmdbId: tmdbId,
           poster: poster,
           key: key,
         ),
         rawPathParams: {'mediaType': mediaType, 'tmdbId': tmdbId},
         initialChildren: children,
       );

  static const String name = 'SeerrDetailsRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      final pathParams = data.inheritedPathParams;
      final args = data.argsAs<SeerrDetailsRouteArgs>(
        orElse: () => SeerrDetailsRouteArgs(
          mediaType: pathParams.getString('mediaType'),
          tmdbId: pathParams.getInt('tmdbId'),
        ),
      );
      return _i27.SeerrDetailsScreen(
        mediaType: args.mediaType,
        tmdbId: args.tmdbId,
        poster: args.poster,
        key: args.key,
      );
    },
  );
}

class SeerrDetailsRouteArgs {
  const SeerrDetailsRouteArgs({
    required this.mediaType,
    required this.tmdbId,
    this.poster,
    this.key,
  });

  final String mediaType;

  final int tmdbId;

  final _i44.SeerrDashboardPosterModel? poster;

  final _i35.Key? key;

  @override
  String toString() {
    return 'SeerrDetailsRouteArgs{mediaType: $mediaType, tmdbId: $tmdbId, poster: $poster, key: $key}';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! SeerrDetailsRouteArgs) return false;
    return mediaType == other.mediaType &&
        tmdbId == other.tmdbId &&
        poster == other.poster &&
        key == other.key;
  }

  @override
  int get hashCode =>
      mediaType.hashCode ^ tmdbId.hashCode ^ poster.hashCode ^ key.hashCode;
}

/// generated route for
/// [_i28.SeerrScreen]
class SeerrRoute extends _i34.PageRouteInfo<void> {
  const SeerrRoute({List<_i34.PageRouteInfo>? children})
    : super(SeerrRoute.name, initialChildren: children);

  static const String name = 'SeerrRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i28.SeerrScreen();
    },
  );
}

/// generated route for
/// [_i29.SeerrSearchScreen]
class SeerrSearchRoute extends _i34.PageRouteInfo<SeerrSearchRouteArgs> {
  SeerrSearchRoute({
    _i45.SeerrSearchMode? mode,
    int? yearGte,
    _i35.Key? key,
    List<_i34.PageRouteInfo>? children,
  }) : super(
         SeerrSearchRoute.name,
         args: SeerrSearchRouteArgs(mode: mode, yearGte: yearGte, key: key),
         rawQueryParams: {'mode': mode, 'yearGte': yearGte},
         initialChildren: children,
       );

  static const String name = 'SeerrSearchRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      final queryParams = data.queryParams;
      final args = data.argsAs<SeerrSearchRouteArgs>(
        orElse: () => SeerrSearchRouteArgs(
          mode: queryParams.get('mode'),
          yearGte: queryParams.optInt('yearGte'),
        ),
      );
      return _i29.SeerrSearchScreen(
        mode: args.mode,
        yearGte: args.yearGte,
        key: args.key,
      );
    },
  );
}

class SeerrSearchRouteArgs {
  const SeerrSearchRouteArgs({this.mode, this.yearGte, this.key});

  final _i45.SeerrSearchMode? mode;

  final int? yearGte;

  final _i35.Key? key;

  @override
  String toString() {
    return 'SeerrSearchRouteArgs{mode: $mode, yearGte: $yearGte, key: $key}';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! SeerrSearchRouteArgs) return false;
    return mode == other.mode && yearGte == other.yearGte && key == other.key;
  }

  @override
  int get hashCode => mode.hashCode ^ yearGte.hashCode ^ key.hashCode;
}

/// generated route for
/// [_i30.SettingsScreen]
class SettingsRoute extends _i34.PageRouteInfo<void> {
  const SettingsRoute({List<_i34.PageRouteInfo>? children})
    : super(SettingsRoute.name, initialChildren: children);

  static const String name = 'SettingsRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i30.SettingsScreen();
    },
  );
}

/// generated route for
/// [_i31.SettingsSelectionScreen]
class SettingsSelectionRoute extends _i34.PageRouteInfo<void> {
  const SettingsSelectionRoute({List<_i34.PageRouteInfo>? children})
    : super(SettingsSelectionRoute.name, initialChildren: children);

  static const String name = 'SettingsSelectionRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i31.SettingsSelectionScreen();
    },
  );
}

/// generated route for
/// [_i32.SplashScreen]
class SplashRoute extends _i34.PageRouteInfo<SplashRouteArgs> {
  SplashRoute({
    dynamic Function(bool)? loggedIn,
    _i35.Key? key,
    List<_i34.PageRouteInfo>? children,
  }) : super(
         SplashRoute.name,
         args: SplashRouteArgs(loggedIn: loggedIn, key: key),
         initialChildren: children,
       );

  static const String name = 'SplashRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      final args = data.argsAs<SplashRouteArgs>(
        orElse: () => const SplashRouteArgs(),
      );
      return _i32.SplashScreen(loggedIn: args.loggedIn, key: args.key);
    },
  );
}

class SplashRouteArgs {
  const SplashRouteArgs({this.loggedIn, this.key});

  final dynamic Function(bool)? loggedIn;

  final _i35.Key? key;

  @override
  String toString() {
    return 'SplashRouteArgs{loggedIn: $loggedIn, key: $key}';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! SplashRouteArgs) return false;
    return key == other.key;
  }

  @override
  int get hashCode => key.hashCode;
}

/// generated route for
/// [_i33.SyncedScreen]
class SyncedRoute extends _i34.PageRouteInfo<void> {
  const SyncedRoute({List<_i34.PageRouteInfo>? children})
    : super(SyncedRoute.name, initialChildren: children);

  static const String name = 'SyncedRoute';

  static _i34.PageInfo page = _i34.PageInfo(
    name,
    builder: (data) {
      return const _i33.SyncedScreen();
    },
  );
}
