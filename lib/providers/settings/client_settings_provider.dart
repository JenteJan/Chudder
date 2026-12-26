import 'dart:developer';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/bootstrap/app_bootstrap.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/models/settings/episode_view_type.dart';
import 'package:chudder/models/settings/key_combinations.dart';
import 'package:chudder/models/settings/library_view_type.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/util/custom_cache_manager.dart';
import 'package:chudder/util/custom_color_themes.dart';
import 'package:chudder/util/debouncer.dart';
import 'package:chudder/util/sync_folder_bookmark.dart';

final clientSettingsProvider = StateNotifierProvider<ClientSettingsNotifier, ClientSettingsModel>((ref) {
  return ClientSettingsNotifier(ref);
});

class ClientSettingsNotifier extends StateNotifier<ClientSettingsModel> {
  ClientSettingsNotifier(this.ref) : super(_saved(ref));

  final Ref ref;

  final Debouncer _debouncer = Debouncer(const Duration(seconds: 1));

  /// What was saved, from the first frame on: [initialize] only comes after
  /// it, and that frame was drawn in the default theme and language, which
  /// then faded into the chosen ones.
  static ClientSettingsModel _saved(Ref ref) {
    try {
      return SharedHelper(sharedPreferences: ref.read(sharedPreferencesProvider)).clientSettings;
    } catch (_) {
      return ClientSettingsModel.defaultModel();
    }
  }

  @override
  set state(ClientSettingsModel value) {
    super.state = value;
    _unsaved = true;
    _debouncer.run(saveNow);
  }

  bool _unsaved = false;

  /// Stores a change still waiting for the debouncer: for whoever reads the
  /// stored settings next.
  void saveNow() {
    if (!_unsaved) return;
    _unsaved = false;
    _debouncer.cancel();
    ref.read(sharedUtilityProvider).clientSettings = state;
  }

  Future<void> initialize(ClientSettingsModel value) async {
    ClientSettingsModel newState = value;
    try {
      if (SyncFolderBookmark.supported) {
        newState = newState.copyWith(syncPath: await SyncFolderBookmark.resolve());
      }
    } catch (e) {
      log("Error fetching bookmarks (macOS)");
    } finally {
      // Before anything asks for a picture, so the first screen is already
      // caching at the size that was chosen rather than the default.
      _applyImageCache(newState);
      state = newState;
    }
  }

  void setWindowSize(Size windowSize) {
    // The same size again changes nothing, and wakes nothing that watches.
    if (state.size.x == windowSize.width && state.size.y == windowSize.height) return;
    state = state.copyWith(size: Vector2.fromSize(windowSize));
  }

  void setThemeMode(ThemeMode? themeMode) {
    if (themeMode == null) return;
    state = state.copyWith(themeMode: themeMode);
  }

  void setThemeColor(ColorThemes? themeColor) => state = state.copyWith(themeColor: themeColor);

  void setSingleColorTheme(bool value) => state = state.copyWith(singleColorTheme: value);

  void _applyImageCache(ClientSettingsModel settings) => CustomCacheManager.configure(
        size: settings.imageCacheSize,
        keepTime: settings.imageKeepTime,
        policies: settings.imageCachePolicies,
      );

  void _setImageCache(ClientSettingsModel Function(ClientSettingsModel current) change) {
    final next = change(state);
    _applyImageCache(next);
    state = next;
  }

  void setImageCacheSize(ImageCacheSize size) => _setImageCache((s) => s.copyWith(imageCacheSize: size));

  void setImageKeepTime(ImageKeepTime time) => _setImageCache((s) => s.copyWith(imageKeepTime: time));

  void setImageCachePolicy(ImageKind kind, ImageCachePolicy policy) => _setImageCache((s) => switch (kind) {
        ImageKind.discover => s.copyWith(discoverImageCache: policy),
        ImageKind.photos => s.copyWith(photoImageCache: policy),
        ImageKind.chapters => s.copyWith(chapterImageCache: policy),
        ImageKind.library => s,
      });

  void setLowMemoryMode(LowMemoryMode mode) => state = state.copyWith(lowMemoryMode: mode);

  void setAmoledBlack(bool? value) => state = state.copyWith(amoledBlack: value ?? false);
  void setButtonLook(ButtonLook value) => state = state.copyWith(buttonLook: value);

  void setDerivedColorsFromItem(bool? value) => state = state.copyWith(deriveColorsFromItem: value ?? false);

  void setDynamicPosterColors(bool? value) => state = state.copyWith(dynamicPosterColors: value ?? false);

  void useSystemIME(bool? value) => state = state.copyWith(useSystemIME: value ?? false);

  void setBackdropHidden(String tag, bool hidden) {
    final tags = {...state.hiddenBackdropTags};
    if (hidden) {
      tags.add(tag);
    } else {
      tags.remove(tag);
    }
    state = state.copyWith(hiddenBackdropTags: tags);
  }

  /// Lists the library [id] in the side bar, or takes it off. See
  /// [ClientSettingsModel.sideBarHiddenLibraries].
  void setLibraryInSideBar(String id, bool shown) {
    final hidden = {...state.sideBarHiddenLibraries};
    final changed = shown ? hidden.remove(id) : hidden.add(id);
    if (changed) state = state.copyWith(sideBarHiddenLibraries: hidden);
  }

  void setBlurPlaceholders(bool value) => state = state.copyWith(blurPlaceHolders: value);

  void setTimeOut(Duration? duration) => state = state.copyWith(timeOut: duration);

  void setUpdateNotificationsInterval(Duration duration) =>
      state = state.copyWith(updateNotificationsInterval: duration);

  void setBlurEpisodes(bool value) => state = state.copyWith(blurUpcomingEpisodes: value);

  void setShowMissingSpecials(bool value) => state = state.copyWith(showMissingSpecials: value);

  void setMediaKeys(bool value) => state = state.copyWith(enableMediaKeys: value);

  void setCastServerUrl(String? value) {
    final trimmed = value?.trim();
    state = state.copyWith(castServerUrl: (trimmed == null || trimmed.isEmpty) ? null : trimmed);
  }

  void setCastOriginalFiles(bool value) => state = state.copyWith(castOriginalFiles: value);
  void setCastSubtitles(CastSubtitleChoice value) => state = state.copyWith(castSubtitles: value);
  void setCastStyledSubtitles(bool value) => state = state.copyWith(castStyledSubtitles: value);

  void setOmdbApiKey(String? value) {
    final trimmed = value?.trim();
    state = state.copyWith(omdbApiKey: (trimmed == null || trimmed.isEmpty) ? null : trimmed);
  }

  void setEpisodeViewType(EpisodeDetailsViewType value) => state = state.copyWith(episodeViewType: value);

  void setLibraryViewType(LibraryViewTypes value) => state = state.copyWith(libraryViewType: value);

  void setPosterSize(double value) => state = state.copyWith(posterSize: value.clamp(0.5, 1.5));

  void addPosterSize(double value) => state = state.copyWith(posterSize: (state.posterSize + value).clamp(0.5, 1.5));

  /// The grid poster size set apart from the poster size; null makes grids
  /// follow the poster size again.
  void setGridPosterSize(double? value) => state = state.copyWith(gridPosterSize: value?.clamp(0.5, 1.5));

  /// A pinch on a grid: it sets the grid's own size apart, starting from the
  /// size the grid had.
  void addGridPosterSize(double value) =>
      state = state.copyWith(gridPosterSize: (state.gridPosterMultiplier + value).clamp(0.5, 1.5));

  Future<ClientSettingsModel> setSyncPath(String? path) async {
    String? newPath = path;

    if (path != null) newPath = await SyncFolderBookmark.save(path);

    return state = state.copyWith(syncPath: newPath);
  }

  void update(Function(ClientSettingsModel current) value) => state = value(state);

  void setSchemeVariant(DynamicSchemeVariant? type) =>
      state = state.copyWith(schemeVariant: type ?? state.schemeVariant);

  void setRequireWifi(bool value) => state = state.copyWith(requireWifi: value);

  void setShortcuts(MapEntry<GlobalHotKeys, KeyCombination> newEntry) =>
      state = state.copyWith(shortcuts: state.shortcuts.setOrRemove(newEntry, state.defaultShortCuts));

  Future<void> closeDirectory() => SyncFolderBookmark.close();

  void setBlurEffects(bool value) => state = state.copyWith(enableBlurEffects: value);

  void toggleSideBar() => state = state.copyWith(expandSideBar: !state.expandSideBar);

  Future<void> setForceLeanBackMode(bool value) async {
    final leanBackIsAvailable = await resolveLeanBackEnabled();
    final newLeanBackMode = leanBackIsAvailable ? true : value;
    state = state.copyWith(forceLeanBackMode: newLeanBackMode);
    leanBackMode = newLeanBackMode;
    ref.read(argumentsStateProvider.notifier).update((state) => state.copyWith(leanBackMode: newLeanBackMode));
  }
}
