import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/models/settings/home_settings_model.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/home_preferences_provider.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/providers/labels/label_matches_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settings/home_settings_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';

/// Home's rows in the order they stand, those put away among them. Asked for
/// the televisions (true) or for every other device.
final homeArrangementProvider = Provider.family<List<Placed>, bool>((ref, television) {
  final (rows, own, ownOnes, nextUp) = ref.watch(
    homeSettingsProvider.select(
      (settings) => (settings.homeRows, settings.televisionRows, settings.televisionApart, settings.nextUp),
    ),
  );
  final apart = television && ownOnes;
  ref.watch(labelsProvider.select((book) => book.records));
  final labels = {for (final label in ref.read(labelsProvider).labels) label.id: label.onHome};
  final (views, ordered) = ref.watch(viewsProvider.select((value) => (value.views, value.dashboardViews)));
  final onHome = {for (final view in ordered) view.id};
  final libraries = [...ordered, ...views.where((view) => !onHome.contains(view.id))];
  final placed = arrange(apart ? own : rows, [
    (key: HomeRowKeys.carryOn, shown: true),
    for (final MapEntry(:key, :value) in labels.entries) (key: '${HomeRowKeys.label}$key', shown: value),
    if (views.any((view) => view.collectionType == CollectionType.livetv)) (key: HomeRowKeys.liveTv, shown: true),
    for (final library in libraries)
      if (library.collectionType != CollectionType.livetv) (key: '${HomeRowKeys.library}${library.id}', shown: true),
    (key: HomeRowKeys.suggestions, shown: true),
    (key: HomeRowKeys.genres, shown: true),
  ]);
  return [
    for (final place in placed)
      (
        key: place.key,
        shown: switch (place.key) {
          // The label's own to say, but for televisions apart.
          final key when key.startsWith(HomeRowKeys.label) && !apart => labels[key.substring(2)] ?? false,
          // The account's own setting has a say as well.
          final key when key.startsWith(HomeRowKeys.library) => place.shown && onHome.contains(key.substring(2)),
          HomeRowKeys.carryOn => place.shown && nextUp != HomeNextUp.off,
          _ => place.shown,
        },
      ),
  ];
});

/// [homeArrangementProvider] for this device.
final homeRowsProvider = Provider<List<Placed>>(
  (ref) => ref.watch(homeArrangementProvider(ref.watch(televisionProvider))),
);

/// The rows of a library's page on the Library tab, those put away among
/// them.
final libraryRowsProvider = Provider.family<List<Placed>, LibraryKey>((ref, library) {
  final stored = ref.watch(homeSettingsProvider.select((settings) => settings.libraryRows[library.id]));
  final titles = holdsTitles(library.type);
  // What the device can keep whole, and makes rows of itself.
  final keeps = titles || library.type == CollectionType.music;
  if (titles) ref.watch(labelsProvider.select((book) => book.records));
  return arrange(stored ?? const [], [
    for (final key in [
      LibraryRowKeys.carryOn,
      LibraryRowKeys.latest,
      // The server has them for films only, and the device the like of the
      // last one for shows only.
      if (library.type == CollectionType.movies) LibraryRowKeys.suggestions,
      if (keeps) LibraryRowKeys.played,
      LibraryRowKeys.favourites,
      if (library.type == CollectionType.tvshows) LibraryRowKeys.similar,
      if (keeps) LibraryRowKeys.rated,
      LibraryRowKeys.genres,
    ])
      (key: key, shown: true),
    if (titles)
      for (final label in ref.read(labelsProvider).labels) (key: '${LibraryRowKeys.label}${label.id}', shown: false),
  ]);
});

/// Live TV has nothing of its own on the Library tab.
bool hasLibraryPage(CollectionType type) => type != CollectionType.livetv;

/// The libraries that have a page of rows on the Library tab.
final arrangedLibrariesProvider = Provider<List<ViewModel>>(
  (ref) => [
    for (final view in ref.watch(viewsProvider.select((value) => value.views)))
      if (hasLibraryPage(view.collectionType)) view,
  ],
);

final _homeLabelKeysProvider = Provider<String>(
  (ref) => [
    for (final place in ref.watch(homeRowsProvider))
      if (place.shown && place.key.startsWith(HomeRowKeys.label)) place.key.substring(2),
  ].join('\n'),
);

/// The labels with a row on this device's Home, in order. Told only when
/// that changes.
final homeLabelIdsProvider = Provider<List<String>>((ref) {
  final keys = ref.watch(_homeLabelKeysProvider);
  return keys.isEmpty ? const [] : keys.split('\n');
});

/// The bar's entries on a kind of device: the tabs, and under them - on a
/// phone among them - the libraries and labels put in it.
final barArrangementProvider = Provider.family<List<Placed>, BarKind>((ref, kind) {
  final stored = ref.watch(homeSettingsProvider.select((settings) => settings.barOf(kind)));
  final seerr = ref.watch(userProvider.select((user) => user?.seerrCredentials?.isConfigured ?? false));
  final downloads = ref.watch(showSyncButtonProviderProvider) && !kIsWeb;
  final views = ref.watch(viewsProvider.select((value) => value.views));
  final off = ref.watch(clientSettingsProvider.select((value) => value.sideBarHiddenLibraries));
  ref.watch(labelsProvider.select((book) => book.records));
  final phone = kind == BarKind.phone;
  final placed = arrange(stored, [
    for (final tab in const [
      HomeTabs.dashboard,
      // The second thing anyone reaches for.
      HomeTabs.search,
      HomeTabs.library,
      HomeTabs.favorites,
      HomeTabs.seerr,
      HomeTabs.sync,
    ])
      if ((tab != HomeTabs.seerr || seerr) && (tab != HomeTabs.sync || downloads)) (key: tab.name, shown: true),
    for (final view in views) (key: '${BarKeys.library}${view.id}', shown: !phone && !off.contains(view.id)),
    for (final label in ref.read(labelsProvider).labels) (key: '${BarKeys.label}${label.id}', shown: false),
  ]);
  final fitting = phone ? fitPhoneBar(placed, stored) : placed;
  bool isHome(Placed place) => place.key == HomeTabs.dashboard.name;
  final rest = fitting.where((place) => !isHome(place));
  return [
    // Always there and always first: where Back ends up.
    (key: HomeTabs.dashboard.name, shown: true),
    if (phone)
      ...rest
    else ...[
      ...rest.where((place) => !BarKeys.underTabs(place.key)),
      ...rest.where((place) => BarKeys.underTabs(place.key)),
    ],
  ];
});

final arrangementProvider = Provider<Arrangement>(Arrangement.new);

/// Changes where things stand on Home and in the bar.
class Arrangement {
  const Arrangement(this.ref);

  final Ref ref;

  HomeSettingsNotifier get _settings => ref.read(homeSettingsProvider.notifier);

  bool _apart(bool television) => television && ref.read(homeSettingsProvider).televisionApart;

  void setHome(List<Placed> places, {required bool television}) {
    final apart = _apart(television);
    final before = ref.read(homeArrangementProvider(television));
    if (!apart) {
      final labels = ref.read(labelsProvider.notifier);
      for (final place in places) {
        if (!place.key.startsWith(HomeRowKeys.label) || before.shows(place.key) == place.shown) continue;
        labels.setOnHome(place.key.substring(2), place.shown);
      }
    }
    // What a setting of its own keeps off Home is not put away here as well:
    // it is back once that setting says so.
    final kept = [
      for (final place in places)
        if (!place.shown && !before.shows(place.key) && _keptOff(place.key)) (key: place.key, shown: true) else place,
    ];
    _settings.update(
      (current) => apart
          ? current.copyWith(televisionRows: storedArrangement(kept, current.televisionRows))
          : current.copyWith(homeRows: storedArrangement(kept, current.homeRows)),
    );
  }

  bool _keptOff(String key) => key == HomeRowKeys.carryOn
      ? ref.read(homeSettingsProvider).nextUp == HomeNextUp.off
      : key.startsWith(HomeRowKeys.library) &&
            (ref.read(userProvider)?.latestItemsExcludes.contains(key.substring(2)) ?? false);

  /// Home as it is now, to go back to.
  VoidCallback keepHome({required bool television}) {
    final before = ref.read(homeArrangementProvider(television));
    final rows = ref.read(homeSettingsProvider);
    return () {
      setHome(before, television: television);
      _settings.update(
        (current) => current.copyWith(
          homeRows: rows.homeRows,
          televisionRows: rows.televisionRows,
          televisionApart: rows.televisionApart,
        ),
      );
    };
  }

  /// Puts the row [key] on Home, or takes it off. False when the account says
  /// it is not to be there and the server could not be told otherwise.
  Future<bool> showOnHome(String key, bool shown, {required bool television}) async {
    if (shown && key.startsWith(HomeRowKeys.library)) {
      final id = key.substring(2);
      if (ref.read(userProvider)?.latestItemsExcludes.contains(id) ?? false) {
        final account = ref.read(homePreferencesProvider.notifier);
        await account.load();
        account.setLatestItemsExcludes([
          for (final other in ref.read(homePreferencesProvider).latestItemsExcludes)
            if (other != id) other,
        ]);
        if (!(await account.save()).isSuccess) return false;
      }
    }
    if (shown && key == HomeRowKeys.carryOn && ref.read(homeSettingsProvider).nextUp == HomeNextUp.off) {
      _settings.update((current) => current.copyWith(nextUp: HomeNextUp.combined));
    }
    setHome(ref.read(homeArrangementProvider(television)).withShown(key, shown), television: television);
    return true;
  }

  void showLabelOnHome(String id, bool shown) =>
      showOnHome('${HomeRowKeys.label}$id', shown, television: ref.read(televisionProvider)).ignore();

  /// Gives televisions a Home of their own, starting out as the one there is.
  void setTelevisionApart(bool apart) => _settings.update(
    (current) => current.copyWith(
      televisionApart: apart,
      televisionRows: apart && current.televisionRows.isEmpty
          ? storedArrangement(ref.read(homeArrangementProvider(true)), current.homeRows)
          : current.televisionRows,
    ),
  );

  void resetHome({required bool television}) {
    final apart = _apart(television);
    _settings.update(
      (current) => apart ? current.copyWith(televisionRows: const []) : current.copyWith(homeRows: const []),
    );
  }

  void setLibrary(LibraryKey library, List<Placed> places) => _setLibraries({library.id: places});

  void _setLibraries(Map<String, List<Placed>> places) => _settings.update(
    (current) => current.copyWith(
      libraryRows: {
        ...current.libraryRows,
        for (final MapEntry(key: id, value: rows) in places.entries)
          id: storedArrangement(rows, current.libraryRows[id] ?? const []),
      },
    ),
  );

  /// Every library's page as [library]'s is.
  void spreadLibrary(LibraryKey library) {
    final places = ref.read(libraryRowsProvider(library));
    _setLibraries({for (final view in ref.read(arrangedLibrariesProvider)) view.id: places});
  }

  /// [library]'s page as it is now, to go back to.
  VoidCallback keepLibrary(LibraryKey library) {
    final before = ref.read(homeSettingsProvider).libraryRows[library.id];
    return () => _settings.update(
      (current) => current.copyWith(libraryRows: {...current.libraryRows, library.id: before ?? const []}),
    );
  }

  /// The libraries' pages as they are now, to go back to.
  VoidCallback keepLibraries() {
    final before = ref.read(homeSettingsProvider).libraryRows;
    return () => _settings.update((current) => current.copyWith(libraryRows: before));
  }

  void resetLibrary(LibraryKey library) => _settings.update(
    (current) => current.copyWith(libraryRows: {...current.libraryRows}..remove(library.id)),
  );

  void setBar(BarKind kind, List<Placed> places) =>
      _settings.update((current) => current.withBar(kind, storedArrangement(places, current.barOf(kind))));

  /// The bar as it is now, to go back to.
  VoidCallback keepBar(BarKind kind) {
    final before = ref.read(homeSettingsProvider).barOf(kind);
    return () => _settings.update((current) => current.withBar(kind, before));
  }

  /// [key] in a phone's bar in the place of [out].
  void swapInBar(String key, String out) => setBar(
    BarKind.phone,
    ref
        .read(barArrangementProvider(BarKind.phone))
        .beside(key, out, after: false)
        .withShown(key, true)
        .withShown(out, false),
  );

  /// False when the bar has no room for it.
  bool showInBar(BarKind kind, String key, bool shown) {
    final places = ref.read(barArrangementProvider(kind));
    if (shown && kind == BarKind.phone && places.where((place) => place.shown).length >= kPhoneBarEntries) return false;
    var changed = places.withShown(key, shown);
    // At the end of what is there, not in among what was put away.
    if (shown) changed = changed.beside(key, places.lastWhere((place) => place.shown).key, after: true);
    setBar(kind, changed);
    return true;
  }

  /// The usual bar. The libraries taken off it before it could be arranged stay
  /// off: that setting is every device's, and this is one kind's.
  void resetBar(BarKind kind) => _settings.update((current) => current.withBar(kind, const []));
}
