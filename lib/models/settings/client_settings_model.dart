import 'dart:convert';
import 'dart:developer';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/profiles/format_choices.dart';
import 'package:chudder/models/settings/button_look_type.dart';
import 'package:chudder/models/settings/episode_view_type.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/key_combinations.dart';
import 'package:chudder/models/settings/keyboard_layout_style.dart';
import 'package:chudder/models/settings/library_view_type.dart';
import 'package:chudder/models/syncing/transcode_download_model.dart';
import 'package:chudder/models/syncing/transcode_music_download_model.dart';
import 'package:chudder/util/custom_cache_manager.dart';
import 'package:chudder/util/custom_color_themes.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/sync_folder_bookmark.dart';

part 'client_settings_model.freezed.dart';
part 'client_settings_model.g.dart';

enum GlobalHotKeys {
  search,
  closeWindow,
  exit,
  toggleSideBar;

  const GlobalHotKeys();

  String label(BuildContext context) {
    return switch (this) {
      GlobalHotKeys.search => context.localized.search,
      GlobalHotKeys.closeWindow => context.localized.closeWindow,
      GlobalHotKeys.exit => context.localized.exitFladderTitle,
      GlobalHotKeys.toggleSideBar => context.localized.toggleSidebar,
    };
  }
}

/// How long the app waits, with nothing pressed, before its screensaver.
enum ScreensaverDelay {
  /// After five minutes on a television, never elsewhere.
  auto(null),
  off(null),
  two(2),
  five(5),
  ten(10),
  fifteen(15),
  thirty(30);

  const ScreensaverDelay(this.minutes);

  final int? minutes;

  /// The wait on this device, or null for none.
  Duration? resolve({required bool television}) => switch (this) {
        ScreensaverDelay.auto => television ? const Duration(minutes: 5) : null,
        ScreensaverDelay.off => null,
        _ => Duration(minutes: minutes!),
      };

  String label(BuildContext context) => switch (this) {
        ScreensaverDelay.auto => context.localized.screensaverAuto,
        ScreensaverDelay.off => context.localized.screensaverOff,
        _ => context.localized.screensaverAfter(minutes!),
      };
}

/// What happens with a subtitle a cast device can only show drawn into the
/// picture, which has the server convert a film it could send as it is.
enum CastSubtitleChoice {
  /// A text subtitle in its language goes instead, and without one the viewer
  /// is asked.
  keepQuality,

  /// It is drawn in.
  alwaysShow,
  ask,
}

/// What the screensaver shows once [ScreensaverDelay] has passed.
enum ScreensaverStyle {
  /// Backdrops slowly panning, the logo wandering over them.
  drift,

  /// A walk through a maze walled with posters, after the old desktop one.
  posterMaze;

  String label(BuildContext context) => switch (this) {
        ScreensaverStyle.drift => context.localized.screensaverStyleDrift,
        ScreensaverStyle.posterMaze => context.localized.screensaverStylePosterMaze,
      };
}

/// When the app gives up some of what it keeps in memory for looks and speed.
enum LowMemoryMode {
  /// While the machine is running out of memory.
  auto,

  /// Always.
  on,

  /// Never.
  off;

  String label(BuildContext context) => switch (this) {
        LowMemoryMode.auto => context.localized.lowMemoryModeAuto,
        LowMemoryMode.on => context.localized.lowMemoryModeOn,
        LowMemoryMode.off => context.localized.lowMemoryModeOff,
      };
}

enum BackgroundType {
  disabled,
  enabled,
  blurred;

  const BackgroundType();

  double get opacityValues => switch (this) {
        BackgroundType.disabled => 1.0,
        BackgroundType.enabled => 0.75,
        BackgroundType.blurred => 0.75,
      };

  String label(BuildContext context) {
    return switch (this) {
      BackgroundType.disabled => context.localized.off,
      BackgroundType.enabled => context.localized.enabled,
      BackgroundType.blurred => context.localized.blurred,
    };
  }
}

@Freezed(copyWith: true)
abstract class ClientSettingsModel with _$ClientSettingsModel {
  const ClientSettingsModel._();

  /// How long after a show was last watched its next episode stays on Home,
  /// for who never chose: a break of a few weeks is no goodbye, and the rows
  /// go by date, so an older show is at their end.
  static const defaultNextUpWindow = Duration(days: 90);

  /// What is offered for it. The last, a century, is "always": a length of
  /// time like the others, so that older versions following the same profile
  /// take it for what it is.
  static const nextUpAlways = Duration(days: 36500);
  static const nextUpWindows = [Duration(days: 30), defaultNextUpWindow, Duration(days: 365), nextUpAlways];

  /// The one in force; see [defaultNextUpWindow].
  Duration get nextUpWindow => nextUpDateCutoff ?? defaultNextUpWindow;

  factory ClientSettingsModel({
    String? syncPath,
    required TranscodeDownloadModel transcodeDownloadModel,
    @Default(TranscodeMusicDownloadModel()) TranscodeMusicDownloadModel transcodeMusicDownloadModel,
    @Default(Vector2(x: 1280, y: 720)) Vector2 size,
    @Default(Duration(seconds: 30)) Duration? timeOut,
    Duration? nextUpDateCutoff,
    @Default(Duration(hours: 1)) Duration updateNotificationsInterval,
    @Default(ThemeMode.system) ThemeMode themeMode,
    ColorThemes? themeColor,

    /// Collapses a two-colour preset down to its primary. The preset itself is
    /// left alone, so turning this back off restores the pair.
    @Default(true) bool singleColorTheme,
    @Default(false) bool deriveColorsFromItem,
    @Default(false) bool dynamicPosterColors,
    @Default(false) bool amoledBlack,

    /// How every button in the app looks: classic, glass or spotlight.
    @Default(ButtonLook.glass) ButtonLook buttonLook,
    @Default(true) bool blurPlaceHolders,

    /// How much disk and memory artwork is allowed to occupy. A new install
    /// starts at [ImageCacheSize.forDevice].
    @Default(ImageCacheSize.balanced) ImageCacheSize imageCacheSize,

    /// How long a picture is kept after it was last shown.
    @Default(ImageKeepTime.threeMonths) ImageKeepTime imageKeepTime,

    /// When to give up memory-hungry extras; see lowMemoryProvider.
    @Default(LowMemoryMode.auto) LowMemoryMode lowMemoryMode,

    /// When artwork takes over the screen while nothing is pressed.
    @Default(ScreensaverDelay.auto) ScreensaverDelay screensaver,

    /// What it shows when it does.
    @Default(ScreensaverStyle.drift) ScreensaverStyle screensaverStyle,

    /// Seerr and other outside artwork: browsing Discover would otherwise
    /// push library posters out of the cache for pictures of things you do
    /// not have.
    @Default(ImageCachePolicy.day) ImageCachePolicy discoverImageCache,

    /// Photos opened full size, a few megabytes each.
    @Default(ImageCachePolicy.day) ImageCachePolicy photoImageCache,
    @Default(ImageCachePolicy.keep) ImageCachePolicy chapterImageCache,
    @Default(false) bool blurUpcomingEpisodes,

    /// Whether a show's page lists the specials the server knows of but that
    /// are not in the library. Off by default: a Specials season is often
    /// nothing but these, and they crowded "All". Missing episodes of the
    /// show's own seasons always show.
    @Default(false) bool showMissingSpecials,
    @LocaleConvert() Locale? selectedLocale,
    @Default(true) bool enableMediaKeys,
    @Default(0.7) double posterSize,

    /// The poster size in grids - a library, search, a collection - when it
    /// is set apart from [posterSize]; null is the same size as everywhere
    /// else. See [gridPosterMultiplier].
    double? gridPosterSize,
    @Default(false) bool pinchPosterZoom,

    /// A show's episodes as a row or a list, as last picked on a show page.
    @Default(EpisodeDetailsViewType.row) EpisodeDetailsViewType episodeViewType,

    /// A library as a grid, a list or masonry, as last picked in one.
    @Default(LibraryViewTypes.grid) LibraryViewTypes libraryViewType,
    @Default(false) bool mouseDragSupport,
    @Default(true) bool requireWifi,

    /// Whether pressing download asks for the quality first. Cleared by the
    /// "always use these settings" box in that dialog, and restorable from
    /// Settings so the choice is not a one-way door.
    @Default(true) bool askDownloadQuality,
    @Default(false) bool expandSideBar,
    @Default(false) bool showAllCollectionTypes,
    @Default(2) int maxConcurrentDownloads,
    @Default(DynamicSchemeVariant.rainbow) DynamicSchemeVariant schemeVariant,
    @Default(BackgroundType.blurred) BackgroundType backgroundImage,
    @Default(true) bool enableBlurEffects,
    @Default(true) bool checkForUpdates,
    @Default(false) bool useSystemIME,

    /// The order of the letters on the app's on-screen keyboard.
    @Default(KeyboardLayoutStyle.alphabetical) KeyboardLayoutStyle keyboardLayout,

    /// The app's keyboard opens from a field chosen with the arrow keys too,
    /// not only with a controller's or a remote's OK: for a controller that
    /// reaches the computer as a keyboard. See OnScreenKeyboardPolicy.
    @Default(false) bool keyboardWithArrowKeys,
    @Default(false) bool forceLeanBackMode,
    String? lastViewedUpdate,
    String? castServerUrl,

    /// A Chromecast plays the file itself on Google's receiver, handed over
    /// by this app, instead of Jellyfin's receiver playing from the server.
    @Default(false) bool castOriginalFiles,

    /// What happens with a subtitle a cast device can only show drawn into
    /// the picture, and whether one with a look of its own (ASS) keeps it,
    /// which takes the same.
    @Default(CastSubtitleChoice.keepQuality) CastSubtitleChoice castSubtitles,
    @Default(false) bool castStyledSubtitles,

    /// What the viewer says about a format on a device that is cast to, by
    /// the device's id (see [StoredFormatChoices]).
    @Default({}) Map<String, Map<String, String>> castFormats,

    /// What the test found there: "original" played, "convert" did not.
    @Default({}) Map<String, Map<String, String>> castFormatTests,

    /// Kinds of file such a device did not play, by its id, and the step
    /// ([CastStreamStep]) that did.
    @Default({}) Map<String, Map<String, String>> castLearned,

    /// The cast devices, by id, for which it was told once that the film
    /// goes through this device.
    @Default({}) Set<String> castFeedTold,

    /// Televisions that did not get to a server themselves, and until when that
    /// is taken for granted: finding it out takes a while each time.
    @Default({}) Map<String, DateTime> castNoWay,

    /// The same two for this device's own players, by the player's name.
    @Default({}) Map<String, Map<String, String>> playerFormats,
    @Default({}) Map<String, Map<String, String>> playerFormatTests,

    /// A key for omdbapi.com, so a film's IMDb, Rotten Tomatoes and Metacritic
    /// scores can be shown without Jellyseerr. Free keys exist; none is shipped.
    String? omdbApiKey,

    /// Posters loaded at a time in a library; 0 loads all of it at once.
    /// Unset is 100.
    int? libraryPageSize,
    @Default({}) Map<GlobalHotKeys, KeyCombination> shortcuts,

    /// Per-show answer to "favorite the episode or the whole show?" —
    /// showId → true when the user chose the show, false for the episode.
    /// Asked once per show, remembered here.
    @Default({}) Map<String, bool> episodeFavoritePrefersShow,

    /// Backdrops taken out of rotation, by server image tag. The file stays
    /// on the server; the app just never picks it as a background. Jellyfin
    /// has nowhere to keep this per user, so it travels with the settings.
    @Default({}) Set<String> hiddenBackdropTags,

    /// Libraries taken off the side bar, by id: "Remove from sidebar" on the
    /// library's entry, undone by "Add to sidebar" on its card in the Library
    /// tab. Every library is listed until it is taken off.
    @Default({}) Set<String> sideBarHiddenLibraries,
  }) = _ClientSettingsModel;

  static ClientSettingsModel defaultModel() {
    return ClientSettingsModel(
      transcodeDownloadModel: TranscodeDownloadModel.fromDefaults(),
      blurPlaceHolders: leanBackMode ? false : true,
      backgroundImage: leanBackMode ? BackgroundType.disabled : BackgroundType.blurred,
      themeMode: leanBackMode ? ThemeMode.dark : ThemeMode.system,
      enableBlurEffects: leanBackMode ? false : true,
      dynamicPosterColors: leanBackMode ? false : true,
      imageCacheSize: ImageCacheSize.forDevice,
    );
  }

  /// The choices about one of this device's players, what the test found
  /// under what was chosen.
  FormatChoices playerFormatChoices(String player) => {...playerFormatTests.of(player), ...playerFormats.of(player)};

  /// The same about a device that is cast to, by its id.
  FormatChoices castFormatChoices(String device) => {...castFormatTests.of(device), ...castFormats.of(device)};

  /// What the device with this id did not play before (see RemoteStreamLadder).
  Map<String, CastStreamStep> castLearnedFor(String device) => {
        for (final MapEntry(:key, :value) in (castLearned[device] ?? const <String, String>{}).entries)
          key: ?CastStreamStep.values.asNameMap()[value],
      };

  Map<ImageKind, ImageCachePolicy> get imageCachePolicies => {
        ImageKind.library: ImageCachePolicy.keep,
        ImageKind.discover: discoverImageCache,
        ImageKind.photos: photoImageCache,
        ImageKind.chapters: chapterImageCache,
      };

  Future<String?> getSavePath() async {
    if (kIsWeb && syncPath == null) return null;
    if (SyncFolderBookmark.supported) return SyncFolderBookmark.resolve();
    return syncPath;
  }

  factory ClientSettingsModel.fromJson(Map<String, dynamic> json) => _$ClientSettingsModelFromJson(json);

  /// The poster size multiplier a grid uses: its own when one is set, else
  /// the one every row uses.
  double get gridPosterMultiplier => gridPosterSize ?? posterSize;

  Map<GlobalHotKeys, KeyCombination> get currentShortcuts =>
      _defaultGlobalHotKeys.map((key, value) => MapEntry(key, shortcuts[key] ?? value));

  Map<GlobalHotKeys, KeyCombination> get defaultShortCuts => _defaultGlobalHotKeys;

  Brightness statusBarBrightness(BuildContext context) {
    return switch (themeMode) {
      ThemeMode.dark => Brightness.light,
      ThemeMode.light => Brightness.dark,
      _ => MediaQuery.platformBrightnessOf(context) == Brightness.dark ? Brightness.light : Brightness.dark,
    };
  }
}

class LocaleConvert implements JsonConverter<Locale?, String?> {
  const LocaleConvert();

  @override
  Locale? fromJson(String? json) {
    if (json == null || json.isEmpty) return null;

    final parts = json.split('_');

    if (parts.isEmpty) return null;

    final languageCode = parts[0].toLowerCase();
    String? scriptCode;
    String? countryCode;

    if (parts.length >= 2) {
      final second = parts[1];

      if (second.length == 4) {
        scriptCode = second[0].toUpperCase() + second.substring(1).toLowerCase();
      } else {
        countryCode = second.toUpperCase();
      }
    }

    if (parts.length >= 3) {
      countryCode = parts[2].toUpperCase();
    }

    if (parts.length > 3) {
      log('Invalid Locale format: $json');
      return null;
    }

    return Locale.fromSubtags(
      languageCode: languageCode,
      scriptCode: scriptCode,
      countryCode: countryCode,
    );
  }

  @override
  String? toJson(Locale? object) {
    return object?.toDisplayCode();
  }
}

class Vector2 {
  final double x;
  final double y;
  const Vector2({
    required this.x,
    required this.y,
  });

  Vector2 copyWith({
    double? x,
    double? y,
  }) {
    return Vector2(
      x: x ?? this.x,
      y: y ?? this.y,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'x': x,
      'y': y,
    };
  }

  factory Vector2.fromMap(Map<String, dynamic> map) {
    return Vector2(
      x: (map['x'] as num).toDouble(),
      y: (map['y'] as num).toDouble(),
    );
  }

  String toJson() => json.encode(toMap());

  factory Vector2.fromJson(String source) => Vector2.fromMap(json.decode(source) as Map<String, dynamic>);

  factory Vector2.fromSize(Size size) => Vector2(x: size.width, y: size.height);

  @override
  String toString() => 'Vector2(x: $x, y: $y)';

  @override
  bool operator ==(covariant Vector2 other) {
    if (identical(this, other)) return true;

    return other.x == x && other.y == y;
  }

  @override
  int get hashCode => x.hashCode ^ y.hashCode;
}

Map<GlobalHotKeys, KeyCombination> get _defaultGlobalHotKeys => switch (defaultTargetPlatform) {
      TargetPlatform.macOS => {
          for (var hotKey in GlobalHotKeys.values)
            hotKey: switch (hotKey) {
              GlobalHotKeys.toggleSideBar => KeyCombination(key: LogicalKeyboardKey.keyQ),
              GlobalHotKeys.search =>
                KeyCombination(key: LogicalKeyboardKey.keyK, modifier: LogicalKeyboardKey.superKey),
              GlobalHotKeys.closeWindow =>
                KeyCombination(key: LogicalKeyboardKey.keyW, modifier: LogicalKeyboardKey.superKey),
              GlobalHotKeys.exit => KeyCombination(key: LogicalKeyboardKey.keyQ, modifier: LogicalKeyboardKey.superKey),
            },
        },
      _ => {
          for (var hotKey in GlobalHotKeys.values)
            hotKey: switch (hotKey) {
              GlobalHotKeys.toggleSideBar => KeyCombination(key: LogicalKeyboardKey.keyQ),
              GlobalHotKeys.search =>
                KeyCombination(key: LogicalKeyboardKey.keyK, modifier: LogicalKeyboardKey.controlLeft),
              GlobalHotKeys.closeWindow =>
                KeyCombination(key: LogicalKeyboardKey.keyW, modifier: LogicalKeyboardKey.controlLeft),
              GlobalHotKeys.exit =>
                KeyCombination(key: LogicalKeyboardKey.keyQ, modifier: LogicalKeyboardKey.controlLeft),
            },
        }
    };
