// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'client_settings_model.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_ClientSettingsModel _$ClientSettingsModelFromJson(
  Map<String, dynamic> json,
) => _ClientSettingsModel(
  syncPath: json['syncPath'] as String?,
  transcodeDownloadModel: TranscodeDownloadModel.fromJson(
    json['transcodeDownloadModel'] as Map<String, dynamic>,
  ),
  transcodeMusicDownloadModel: json['transcodeMusicDownloadModel'] == null
      ? const TranscodeMusicDownloadModel()
      : TranscodeMusicDownloadModel.fromJson(
          json['transcodeMusicDownloadModel'] as Map<String, dynamic>,
        ),
  size: json['size'] == null
      ? const Vector2(x: 1280, y: 720)
      : Vector2.fromJson(json['size'] as String),
  timeOut: json['timeOut'] == null
      ? const Duration(seconds: 30)
      : Duration(microseconds: (json['timeOut'] as num).toInt()),
  nextUpDateCutoff: json['nextUpDateCutoff'] == null
      ? null
      : Duration(microseconds: (json['nextUpDateCutoff'] as num).toInt()),
  updateNotificationsInterval: json['updateNotificationsInterval'] == null
      ? const Duration(hours: 1)
      : Duration(
          microseconds: (json['updateNotificationsInterval'] as num).toInt(),
        ),
  themeMode:
      $enumDecodeNullable(_$ThemeModeEnumMap, json['themeMode']) ??
      ThemeMode.system,
  themeColor: $enumDecodeNullable(_$ColorThemesEnumMap, json['themeColor']),
  singleColorTheme: json['singleColorTheme'] as bool? ?? true,
  deriveColorsFromItem: json['deriveColorsFromItem'] as bool? ?? false,
  dynamicPosterColors: json['dynamicPosterColors'] as bool? ?? false,
  amoledBlack: json['amoledBlack'] as bool? ?? false,
  buttonLook:
      $enumDecodeNullable(_$ButtonLookEnumMap, json['buttonLook']) ??
      ButtonLook.glass,
  blurPlaceHolders: json['blurPlaceHolders'] as bool? ?? true,
  imageCacheSize:
      $enumDecodeNullable(_$ImageCacheSizeEnumMap, json['imageCacheSize']) ??
      ImageCacheSize.balanced,
  imageKeepTime:
      $enumDecodeNullable(_$ImageKeepTimeEnumMap, json['imageKeepTime']) ??
      ImageKeepTime.threeMonths,
  lowMemoryMode:
      $enumDecodeNullable(_$LowMemoryModeEnumMap, json['lowMemoryMode']) ??
      LowMemoryMode.auto,
  screensaver:
      $enumDecodeNullable(_$ScreensaverDelayEnumMap, json['screensaver']) ??
      ScreensaverDelay.auto,
  screensaverStyle:
      $enumDecodeNullable(
        _$ScreensaverStyleEnumMap,
        json['screensaverStyle'],
      ) ??
      ScreensaverStyle.drift,
  discoverImageCache:
      $enumDecodeNullable(
        _$ImageCachePolicyEnumMap,
        json['discoverImageCache'],
      ) ??
      ImageCachePolicy.day,
  photoImageCache:
      $enumDecodeNullable(_$ImageCachePolicyEnumMap, json['photoImageCache']) ??
      ImageCachePolicy.day,
  chapterImageCache:
      $enumDecodeNullable(
        _$ImageCachePolicyEnumMap,
        json['chapterImageCache'],
      ) ??
      ImageCachePolicy.keep,
  blurUpcomingEpisodes: json['blurUpcomingEpisodes'] as bool? ?? false,
  showMissingSpecials: json['showMissingSpecials'] as bool? ?? false,
  selectedLocale: const LocaleConvert().fromJson(
    json['selectedLocale'] as String?,
  ),
  enableMediaKeys: json['enableMediaKeys'] as bool? ?? true,
  posterSize: (json['posterSize'] as num?)?.toDouble() ?? 0.7,
  gridPosterSize: (json['gridPosterSize'] as num?)?.toDouble(),
  pinchPosterZoom: json['pinchPosterZoom'] as bool? ?? false,
  episodeViewType:
      $enumDecodeNullable(
        _$EpisodeDetailsViewTypeEnumMap,
        json['episodeViewType'],
      ) ??
      EpisodeDetailsViewType.row,
  libraryViewType:
      $enumDecodeNullable(_$LibraryViewTypesEnumMap, json['libraryViewType']) ??
      LibraryViewTypes.grid,
  mouseDragSupport: json['mouseDragSupport'] as bool? ?? false,
  requireWifi: json['requireWifi'] as bool? ?? true,
  askDownloadQuality: json['askDownloadQuality'] as bool? ?? true,
  expandSideBar: json['expandSideBar'] as bool? ?? false,
  showAllCollectionTypes: json['showAllCollectionTypes'] as bool? ?? false,
  maxConcurrentDownloads:
      (json['maxConcurrentDownloads'] as num?)?.toInt() ?? 2,
  schemeVariant:
      $enumDecodeNullable(
        _$DynamicSchemeVariantEnumMap,
        json['schemeVariant'],
      ) ??
      DynamicSchemeVariant.rainbow,
  backgroundImage:
      $enumDecodeNullable(_$BackgroundTypeEnumMap, json['backgroundImage']) ??
      BackgroundType.blurred,
  enableBlurEffects: json['enableBlurEffects'] as bool? ?? true,
  checkForUpdates: json['checkForUpdates'] as bool? ?? true,
  useSystemIME: json['useSystemIME'] as bool? ?? false,
  keyboardLayout:
      $enumDecodeNullable(
        _$KeyboardLayoutStyleEnumMap,
        json['keyboardLayout'],
      ) ??
      KeyboardLayoutStyle.alphabetical,
  keyboardWithArrowKeys: json['keyboardWithArrowKeys'] as bool? ?? false,
  forceLeanBackMode: json['forceLeanBackMode'] as bool? ?? false,
  lastViewedUpdate: json['lastViewedUpdate'] as String?,
  castServerUrl: json['castServerUrl'] as String?,
  castOriginalFiles: json['castOriginalFiles'] as bool? ?? false,
  castSubtitles:
      $enumDecodeNullable(_$CastSubtitleChoiceEnumMap, json['castSubtitles']) ??
      CastSubtitleChoice.keepQuality,
  castStyledSubtitles: json['castStyledSubtitles'] as bool? ?? false,
  castFormats:
      (json['castFormats'] as Map<String, dynamic>?)?.map(
        (k, e) => MapEntry(k, Map<String, String>.from(e as Map)),
      ) ??
      const {},
  castFormatTests:
      (json['castFormatTests'] as Map<String, dynamic>?)?.map(
        (k, e) => MapEntry(k, Map<String, String>.from(e as Map)),
      ) ??
      const {},
  castLearned:
      (json['castLearned'] as Map<String, dynamic>?)?.map(
        (k, e) => MapEntry(k, Map<String, String>.from(e as Map)),
      ) ??
      const {},
  castFeedTold:
      (json['castFeedTold'] as List<dynamic>?)
          ?.map((e) => e as String)
          .toSet() ??
      const {},
  castNoWay:
      (json['castNoWay'] as Map<String, dynamic>?)?.map(
        (k, e) => MapEntry(k, DateTime.parse(e as String)),
      ) ??
      const {},
  playerFormats:
      (json['playerFormats'] as Map<String, dynamic>?)?.map(
        (k, e) => MapEntry(k, Map<String, String>.from(e as Map)),
      ) ??
      const {},
  playerFormatTests:
      (json['playerFormatTests'] as Map<String, dynamic>?)?.map(
        (k, e) => MapEntry(k, Map<String, String>.from(e as Map)),
      ) ??
      const {},
  omdbApiKey: json['omdbApiKey'] as String?,
  libraryPageSize: (json['libraryPageSize'] as num?)?.toInt(),
  shortcuts:
      (json['shortcuts'] as Map<String, dynamic>?)?.map(
        (k, e) => MapEntry(
          $enumDecode(_$GlobalHotKeysEnumMap, k),
          KeyCombination.fromJson(e as Map<String, dynamic>),
        ),
      ) ??
      const {},
  episodeFavoritePrefersShow:
      (json['episodeFavoritePrefersShow'] as Map<String, dynamic>?)?.map(
        (k, e) => MapEntry(k, e as bool),
      ) ??
      const {},
  hiddenBackdropTags:
      (json['hiddenBackdropTags'] as List<dynamic>?)
          ?.map((e) => e as String)
          .toSet() ??
      const {},
  sideBarHiddenLibraries:
      (json['sideBarHiddenLibraries'] as List<dynamic>?)
          ?.map((e) => e as String)
          .toSet() ??
      const {},
);

Map<String, dynamic> _$ClientSettingsModelToJson(
  _ClientSettingsModel instance,
) => <String, dynamic>{
  'syncPath': instance.syncPath,
  'transcodeDownloadModel': instance.transcodeDownloadModel,
  'transcodeMusicDownloadModel': instance.transcodeMusicDownloadModel,
  'size': instance.size,
  'timeOut': instance.timeOut?.inMicroseconds,
  'nextUpDateCutoff': instance.nextUpDateCutoff?.inMicroseconds,
  'updateNotificationsInterval':
      instance.updateNotificationsInterval.inMicroseconds,
  'themeMode': _$ThemeModeEnumMap[instance.themeMode]!,
  'themeColor': _$ColorThemesEnumMap[instance.themeColor],
  'singleColorTheme': instance.singleColorTheme,
  'deriveColorsFromItem': instance.deriveColorsFromItem,
  'dynamicPosterColors': instance.dynamicPosterColors,
  'amoledBlack': instance.amoledBlack,
  'buttonLook': _$ButtonLookEnumMap[instance.buttonLook]!,
  'blurPlaceHolders': instance.blurPlaceHolders,
  'imageCacheSize': _$ImageCacheSizeEnumMap[instance.imageCacheSize]!,
  'imageKeepTime': _$ImageKeepTimeEnumMap[instance.imageKeepTime]!,
  'lowMemoryMode': _$LowMemoryModeEnumMap[instance.lowMemoryMode]!,
  'screensaver': _$ScreensaverDelayEnumMap[instance.screensaver]!,
  'screensaverStyle': _$ScreensaverStyleEnumMap[instance.screensaverStyle]!,
  'discoverImageCache': _$ImageCachePolicyEnumMap[instance.discoverImageCache]!,
  'photoImageCache': _$ImageCachePolicyEnumMap[instance.photoImageCache]!,
  'chapterImageCache': _$ImageCachePolicyEnumMap[instance.chapterImageCache]!,
  'blurUpcomingEpisodes': instance.blurUpcomingEpisodes,
  'showMissingSpecials': instance.showMissingSpecials,
  'selectedLocale': const LocaleConvert().toJson(instance.selectedLocale),
  'enableMediaKeys': instance.enableMediaKeys,
  'posterSize': instance.posterSize,
  'gridPosterSize': instance.gridPosterSize,
  'pinchPosterZoom': instance.pinchPosterZoom,
  'episodeViewType': _$EpisodeDetailsViewTypeEnumMap[instance.episodeViewType]!,
  'libraryViewType': _$LibraryViewTypesEnumMap[instance.libraryViewType]!,
  'mouseDragSupport': instance.mouseDragSupport,
  'requireWifi': instance.requireWifi,
  'askDownloadQuality': instance.askDownloadQuality,
  'expandSideBar': instance.expandSideBar,
  'showAllCollectionTypes': instance.showAllCollectionTypes,
  'maxConcurrentDownloads': instance.maxConcurrentDownloads,
  'schemeVariant': _$DynamicSchemeVariantEnumMap[instance.schemeVariant]!,
  'backgroundImage': _$BackgroundTypeEnumMap[instance.backgroundImage]!,
  'enableBlurEffects': instance.enableBlurEffects,
  'checkForUpdates': instance.checkForUpdates,
  'useSystemIME': instance.useSystemIME,
  'keyboardLayout': _$KeyboardLayoutStyleEnumMap[instance.keyboardLayout]!,
  'keyboardWithArrowKeys': instance.keyboardWithArrowKeys,
  'forceLeanBackMode': instance.forceLeanBackMode,
  'lastViewedUpdate': instance.lastViewedUpdate,
  'castServerUrl': instance.castServerUrl,
  'castOriginalFiles': instance.castOriginalFiles,
  'castSubtitles': _$CastSubtitleChoiceEnumMap[instance.castSubtitles]!,
  'castStyledSubtitles': instance.castStyledSubtitles,
  'castFormats': instance.castFormats,
  'castFormatTests': instance.castFormatTests,
  'castLearned': instance.castLearned,
  'castFeedTold': instance.castFeedTold.toList(),
  'castNoWay': instance.castNoWay.map(
    (k, e) => MapEntry(k, e.toIso8601String()),
  ),
  'playerFormats': instance.playerFormats,
  'playerFormatTests': instance.playerFormatTests,
  'omdbApiKey': instance.omdbApiKey,
  'libraryPageSize': instance.libraryPageSize,
  'shortcuts': instance.shortcuts.map(
    (k, e) => MapEntry(_$GlobalHotKeysEnumMap[k]!, e),
  ),
  'episodeFavoritePrefersShow': instance.episodeFavoritePrefersShow,
  'hiddenBackdropTags': instance.hiddenBackdropTags.toList(),
  'sideBarHiddenLibraries': instance.sideBarHiddenLibraries.toList(),
};

const _$ThemeModeEnumMap = {
  ThemeMode.system: 'system',
  ThemeMode.light: 'light',
  ThemeMode.dark: 'dark',
};

const _$ColorThemesEnumMap = {
  ColorThemes.fladder: 'fladder',
  ColorThemes.chudderReversed: 'chudderReversed',
  ColorThemes.chudderBlue: 'chudderBlue',
  ColorThemes.chudderYellow: 'chudderYellow',
  ColorThemes.deepOrange: 'deepOrange',
  ColorThemes.amber: 'amber',
  ColorThemes.green: 'green',
  ColorThemes.lightGreen: 'lightGreen',
  ColorThemes.lime: 'lime',
  ColorThemes.cyan: 'cyan',
  ColorThemes.blue: 'blue',
  ColorThemes.lightBlue: 'lightBlue',
  ColorThemes.indigo: 'indigo',
  ColorThemes.deepBlue: 'deepBlue',
  ColorThemes.brown: 'brown',
  ColorThemes.purple: 'purple',
  ColorThemes.deepPurple: 'deepPurple',
  ColorThemes.blueGrey: 'blueGrey',
};

const _$ButtonLookEnumMap = {
  ButtonLook.classic: 'classic',
  ButtonLook.glass: 'glass',
  ButtonLook.spotlight: 'spotlight',
};

const _$ImageCacheSizeEnumMap = {
  ImageCacheSize.small: 'small',
  ImageCacheSize.balanced: 'balanced',
  ImageCacheSize.large: 'large',
  ImageCacheSize.everything: 'everything',
};

const _$ImageKeepTimeEnumMap = {
  ImageKeepTime.week: 'week',
  ImageKeepTime.month: 'month',
  ImageKeepTime.threeMonths: 'threeMonths',
  ImageKeepTime.year: 'year',
  ImageKeepTime.forever: 'forever',
};

const _$LowMemoryModeEnumMap = {
  LowMemoryMode.auto: 'auto',
  LowMemoryMode.on: 'on',
  LowMemoryMode.off: 'off',
};

const _$ScreensaverDelayEnumMap = {
  ScreensaverDelay.auto: 'auto',
  ScreensaverDelay.off: 'off',
  ScreensaverDelay.two: 'two',
  ScreensaverDelay.five: 'five',
  ScreensaverDelay.ten: 'ten',
  ScreensaverDelay.fifteen: 'fifteen',
  ScreensaverDelay.thirty: 'thirty',
};

const _$ScreensaverStyleEnumMap = {
  ScreensaverStyle.drift: 'drift',
  ScreensaverStyle.posterMaze: 'posterMaze',
};

const _$ImageCachePolicyEnumMap = {
  ImageCachePolicy.keep: 'keep',
  ImageCachePolicy.day: 'day',
  ImageCachePolicy.session: 'session',
};

const _$EpisodeDetailsViewTypeEnumMap = {
  EpisodeDetailsViewType.row: 'row',
  EpisodeDetailsViewType.list: 'list',
};

const _$LibraryViewTypesEnumMap = {
  LibraryViewTypes.grid: 'grid',
  LibraryViewTypes.list: 'list',
  LibraryViewTypes.masonry: 'masonry',
};

const _$DynamicSchemeVariantEnumMap = {
  DynamicSchemeVariant.tonalSpot: 'tonalSpot',
  DynamicSchemeVariant.fidelity: 'fidelity',
  DynamicSchemeVariant.monochrome: 'monochrome',
  DynamicSchemeVariant.neutral: 'neutral',
  DynamicSchemeVariant.vibrant: 'vibrant',
  DynamicSchemeVariant.expressive: 'expressive',
  DynamicSchemeVariant.content: 'content',
  DynamicSchemeVariant.rainbow: 'rainbow',
  DynamicSchemeVariant.fruitSalad: 'fruitSalad',
};

const _$BackgroundTypeEnumMap = {
  BackgroundType.disabled: 'disabled',
  BackgroundType.enabled: 'enabled',
  BackgroundType.blurred: 'blurred',
};

const _$KeyboardLayoutStyleEnumMap = {
  KeyboardLayoutStyle.alphabetical: 'alphabetical',
  KeyboardLayoutStyle.qwerty: 'qwerty',
};

const _$CastSubtitleChoiceEnumMap = {
  CastSubtitleChoice.keepQuality: 'keepQuality',
  CastSubtitleChoice.alwaysShow: 'alwaysShow',
  CastSubtitleChoice.ask: 'ask',
};

const _$GlobalHotKeysEnumMap = {
  GlobalHotKeys.search: 'search',
  GlobalHotKeys.closeWindow: 'closeWindow',
  GlobalHotKeys.exit: 'exit',
  GlobalHotKeys.toggleSideBar: 'toggleSideBar',
};
