// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'client_settings_model.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$ClientSettingsModel implements DiagnosticableTreeMixin {

 String? get syncPath; TranscodeDownloadModel get transcodeDownloadModel; TranscodeMusicDownloadModel get transcodeMusicDownloadModel; Vector2 get size; Duration? get timeOut; Duration? get nextUpDateCutoff; Duration get updateNotificationsInterval; ThemeMode get themeMode; ColorThemes? get themeColor;/// Collapses a two-colour preset down to its primary. The preset itself is
/// left alone, so turning this back off restores the pair.
 bool get singleColorTheme; bool get deriveColorsFromItem; bool get dynamicPosterColors; bool get amoledBlack;/// How every button in the app looks: classic, glass or spotlight.
 ButtonLook get buttonLook; bool get blurPlaceHolders;/// How much disk and memory artwork is allowed to occupy. A new install
/// starts at [ImageCacheSize.forDevice].
 ImageCacheSize get imageCacheSize;/// How long a picture is kept after it was last shown.
 ImageKeepTime get imageKeepTime;/// When to give up memory-hungry extras; see lowMemoryProvider.
 LowMemoryMode get lowMemoryMode;/// When artwork takes over the screen while nothing is pressed.
 ScreensaverDelay get screensaver;/// What it shows when it does.
 ScreensaverStyle get screensaverStyle;/// Seerr and other outside artwork: browsing Discover would otherwise
/// push library posters out of the cache for pictures of things you do
/// not have.
 ImageCachePolicy get discoverImageCache;/// Photos opened full size, a few megabytes each.
 ImageCachePolicy get photoImageCache; ImageCachePolicy get chapterImageCache; bool get blurUpcomingEpisodes;/// Whether a show's page lists the specials the server knows of but that
/// are not in the library. Off by default: a Specials season is often
/// nothing but these, and they crowded "All". Missing episodes of the
/// show's own seasons always show.
 bool get showMissingSpecials;@LocaleConvert() Locale? get selectedLocale; bool get enableMediaKeys; double get posterSize;/// The poster size in grids - a library, search, a collection - when it
/// is set apart from [posterSize]; null is the same size as everywhere
/// else. See [gridPosterMultiplier].
 double? get gridPosterSize; bool get pinchPosterZoom;/// A show's episodes as a row or a list, as last picked on a show page.
 EpisodeDetailsViewType get episodeViewType;/// A library as a grid, a list or masonry, as last picked in one.
 LibraryViewTypes get libraryViewType; bool get mouseDragSupport; bool get requireWifi;/// Whether pressing download asks for the quality first. Cleared by the
/// "always use these settings" box in that dialog, and restorable from
/// Settings so the choice is not a one-way door.
 bool get askDownloadQuality; bool get expandSideBar; bool get showAllCollectionTypes; int get maxConcurrentDownloads; DynamicSchemeVariant get schemeVariant; BackgroundType get backgroundImage; bool get enableBlurEffects; bool get checkForUpdates; bool get useSystemIME;/// The order of the letters on the app's on-screen keyboard.
 KeyboardLayoutStyle get keyboardLayout;/// The app's keyboard opens from a field chosen with the arrow keys too,
/// not only with a controller's or a remote's OK: for a controller that
/// reaches the computer as a keyboard. See OnScreenKeyboardPolicy.
 bool get keyboardWithArrowKeys; bool get forceLeanBackMode; String? get lastViewedUpdate; String? get castServerUrl;/// A Chromecast plays the file itself on Google's receiver, handed over
/// by this app, instead of Jellyfin's receiver playing from the server.
 bool get castOriginalFiles;/// What happens with a subtitle a cast device can only show drawn into
/// the picture, and whether one with a look of its own (ASS) keeps it,
/// which takes the same.
 CastSubtitleChoice get castSubtitles; bool get castStyledSubtitles;/// What the viewer says about a format on a device that is cast to, by
/// the device's id (see [StoredFormatChoices]).
 Map<String, Map<String, String>> get castFormats;/// What the test found there: "original" played, "convert" did not.
 Map<String, Map<String, String>> get castFormatTests;/// Kinds of file such a device did not play, by its id, and the step
/// ([CastStreamStep]) that did.
 Map<String, Map<String, String>> get castLearned;/// The cast devices, by id, for which it was told once that the film
/// goes through this device.
 Set<String> get castFeedTold;/// Televisions that did not get to a server themselves, and until when that
/// is taken for granted: finding it out takes a while each time.
 Map<String, DateTime> get castNoWay;/// The same two for this device's own players, by the player's name.
 Map<String, Map<String, String>> get playerFormats; Map<String, Map<String, String>> get playerFormatTests;/// A key for omdbapi.com, so a film's IMDb, Rotten Tomatoes and Metacritic
/// scores can be shown without Jellyseerr. Free keys exist; none is shipped.
 String? get omdbApiKey;/// Posters loaded at a time in a library; 0 loads all of it at once.
/// Unset is 100.
 int? get libraryPageSize; Map<GlobalHotKeys, KeyCombination> get shortcuts;/// Per-show answer to "favorite the episode or the whole show?" —
/// showId → true when the user chose the show, false for the episode.
/// Asked once per show, remembered here.
 Map<String, bool> get episodeFavoritePrefersShow;/// Backdrops taken out of rotation, by server image tag. The file stays
/// on the server; the app just never picks it as a background. Jellyfin
/// has nowhere to keep this per user, so it travels with the settings.
 Set<String> get hiddenBackdropTags;/// Libraries taken off the side bar, by id: "Remove from sidebar" on the
/// library's entry, undone by "Add to sidebar" on its card in the Library
/// tab. Every library is listed until it is taken off.
 Set<String> get sideBarHiddenLibraries;
/// Create a copy of ClientSettingsModel
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ClientSettingsModelCopyWith<ClientSettingsModel> get copyWith => _$ClientSettingsModelCopyWithImpl<ClientSettingsModel>(this as ClientSettingsModel, _$identity);

  /// Serializes this ClientSettingsModel to a JSON map.
  Map<String, dynamic> toJson();

@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
  final _this = this as ClientSettingsModel;
  properties
    ..add(DiagnosticsProperty('type', 'ClientSettingsModel'))
    ..add(DiagnosticsProperty('syncPath', _this.syncPath))..add(DiagnosticsProperty('transcodeDownloadModel', _this.transcodeDownloadModel))..add(DiagnosticsProperty('transcodeMusicDownloadModel', _this.transcodeMusicDownloadModel))..add(DiagnosticsProperty('size', _this.size))..add(DiagnosticsProperty('timeOut', _this.timeOut))..add(DiagnosticsProperty('nextUpDateCutoff', _this.nextUpDateCutoff))..add(DiagnosticsProperty('updateNotificationsInterval', _this.updateNotificationsInterval))..add(DiagnosticsProperty('themeMode', _this.themeMode))..add(DiagnosticsProperty('themeColor', _this.themeColor))..add(DiagnosticsProperty('singleColorTheme', _this.singleColorTheme))..add(DiagnosticsProperty('deriveColorsFromItem', _this.deriveColorsFromItem))..add(DiagnosticsProperty('dynamicPosterColors', _this.dynamicPosterColors))..add(DiagnosticsProperty('amoledBlack', _this.amoledBlack))..add(DiagnosticsProperty('buttonLook', _this.buttonLook))..add(DiagnosticsProperty('blurPlaceHolders', _this.blurPlaceHolders))..add(DiagnosticsProperty('imageCacheSize', _this.imageCacheSize))..add(DiagnosticsProperty('imageKeepTime', _this.imageKeepTime))..add(DiagnosticsProperty('lowMemoryMode', _this.lowMemoryMode))..add(DiagnosticsProperty('screensaver', _this.screensaver))..add(DiagnosticsProperty('screensaverStyle', _this.screensaverStyle))..add(DiagnosticsProperty('discoverImageCache', _this.discoverImageCache))..add(DiagnosticsProperty('photoImageCache', _this.photoImageCache))..add(DiagnosticsProperty('chapterImageCache', _this.chapterImageCache))..add(DiagnosticsProperty('blurUpcomingEpisodes', _this.blurUpcomingEpisodes))..add(DiagnosticsProperty('showMissingSpecials', _this.showMissingSpecials))..add(DiagnosticsProperty('selectedLocale', _this.selectedLocale))..add(DiagnosticsProperty('enableMediaKeys', _this.enableMediaKeys))..add(DiagnosticsProperty('posterSize', _this.posterSize))..add(DiagnosticsProperty('gridPosterSize', _this.gridPosterSize))..add(DiagnosticsProperty('pinchPosterZoom', _this.pinchPosterZoom))..add(DiagnosticsProperty('episodeViewType', _this.episodeViewType))..add(DiagnosticsProperty('libraryViewType', _this.libraryViewType))..add(DiagnosticsProperty('mouseDragSupport', _this.mouseDragSupport))..add(DiagnosticsProperty('requireWifi', _this.requireWifi))..add(DiagnosticsProperty('askDownloadQuality', _this.askDownloadQuality))..add(DiagnosticsProperty('expandSideBar', _this.expandSideBar))..add(DiagnosticsProperty('showAllCollectionTypes', _this.showAllCollectionTypes))..add(DiagnosticsProperty('maxConcurrentDownloads', _this.maxConcurrentDownloads))..add(DiagnosticsProperty('schemeVariant', _this.schemeVariant))..add(DiagnosticsProperty('backgroundImage', _this.backgroundImage))..add(DiagnosticsProperty('enableBlurEffects', _this.enableBlurEffects))..add(DiagnosticsProperty('checkForUpdates', _this.checkForUpdates))..add(DiagnosticsProperty('useSystemIME', _this.useSystemIME))..add(DiagnosticsProperty('keyboardLayout', _this.keyboardLayout))..add(DiagnosticsProperty('keyboardWithArrowKeys', _this.keyboardWithArrowKeys))..add(DiagnosticsProperty('forceLeanBackMode', _this.forceLeanBackMode))..add(DiagnosticsProperty('lastViewedUpdate', _this.lastViewedUpdate))..add(DiagnosticsProperty('castServerUrl', _this.castServerUrl))..add(DiagnosticsProperty('castOriginalFiles', _this.castOriginalFiles))..add(DiagnosticsProperty('castSubtitles', _this.castSubtitles))..add(DiagnosticsProperty('castStyledSubtitles', _this.castStyledSubtitles))..add(DiagnosticsProperty('castFormats', _this.castFormats))..add(DiagnosticsProperty('castFormatTests', _this.castFormatTests))..add(DiagnosticsProperty('castLearned', _this.castLearned))..add(DiagnosticsProperty('castFeedTold', _this.castFeedTold))..add(DiagnosticsProperty('castNoWay', _this.castNoWay))..add(DiagnosticsProperty('playerFormats', _this.playerFormats))..add(DiagnosticsProperty('playerFormatTests', _this.playerFormatTests))..add(DiagnosticsProperty('omdbApiKey', _this.omdbApiKey))..add(DiagnosticsProperty('libraryPageSize', _this.libraryPageSize))..add(DiagnosticsProperty('shortcuts', _this.shortcuts))..add(DiagnosticsProperty('episodeFavoritePrefersShow', _this.episodeFavoritePrefersShow))..add(DiagnosticsProperty('hiddenBackdropTags', _this.hiddenBackdropTags))..add(DiagnosticsProperty('sideBarHiddenLibraries', _this.sideBarHiddenLibraries));
}



@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
  final _this = this as ClientSettingsModel;
  return 'ClientSettingsModel(syncPath: ${_this.syncPath}, transcodeDownloadModel: ${_this.transcodeDownloadModel}, transcodeMusicDownloadModel: ${_this.transcodeMusicDownloadModel}, size: ${_this.size}, timeOut: ${_this.timeOut}, nextUpDateCutoff: ${_this.nextUpDateCutoff}, updateNotificationsInterval: ${_this.updateNotificationsInterval}, themeMode: ${_this.themeMode}, themeColor: ${_this.themeColor}, singleColorTheme: ${_this.singleColorTheme}, deriveColorsFromItem: ${_this.deriveColorsFromItem}, dynamicPosterColors: ${_this.dynamicPosterColors}, amoledBlack: ${_this.amoledBlack}, buttonLook: ${_this.buttonLook}, blurPlaceHolders: ${_this.blurPlaceHolders}, imageCacheSize: ${_this.imageCacheSize}, imageKeepTime: ${_this.imageKeepTime}, lowMemoryMode: ${_this.lowMemoryMode}, screensaver: ${_this.screensaver}, screensaverStyle: ${_this.screensaverStyle}, discoverImageCache: ${_this.discoverImageCache}, photoImageCache: ${_this.photoImageCache}, chapterImageCache: ${_this.chapterImageCache}, blurUpcomingEpisodes: ${_this.blurUpcomingEpisodes}, showMissingSpecials: ${_this.showMissingSpecials}, selectedLocale: ${_this.selectedLocale}, enableMediaKeys: ${_this.enableMediaKeys}, posterSize: ${_this.posterSize}, gridPosterSize: ${_this.gridPosterSize}, pinchPosterZoom: ${_this.pinchPosterZoom}, episodeViewType: ${_this.episodeViewType}, libraryViewType: ${_this.libraryViewType}, mouseDragSupport: ${_this.mouseDragSupport}, requireWifi: ${_this.requireWifi}, askDownloadQuality: ${_this.askDownloadQuality}, expandSideBar: ${_this.expandSideBar}, showAllCollectionTypes: ${_this.showAllCollectionTypes}, maxConcurrentDownloads: ${_this.maxConcurrentDownloads}, schemeVariant: ${_this.schemeVariant}, backgroundImage: ${_this.backgroundImage}, enableBlurEffects: ${_this.enableBlurEffects}, checkForUpdates: ${_this.checkForUpdates}, useSystemIME: ${_this.useSystemIME}, keyboardLayout: ${_this.keyboardLayout}, keyboardWithArrowKeys: ${_this.keyboardWithArrowKeys}, forceLeanBackMode: ${_this.forceLeanBackMode}, lastViewedUpdate: ${_this.lastViewedUpdate}, castServerUrl: ${_this.castServerUrl}, castOriginalFiles: ${_this.castOriginalFiles}, castSubtitles: ${_this.castSubtitles}, castStyledSubtitles: ${_this.castStyledSubtitles}, castFormats: ${_this.castFormats}, castFormatTests: ${_this.castFormatTests}, castLearned: ${_this.castLearned}, castFeedTold: ${_this.castFeedTold}, castNoWay: ${_this.castNoWay}, playerFormats: ${_this.playerFormats}, playerFormatTests: ${_this.playerFormatTests}, omdbApiKey: ${_this.omdbApiKey}, libraryPageSize: ${_this.libraryPageSize}, shortcuts: ${_this.shortcuts}, episodeFavoritePrefersShow: ${_this.episodeFavoritePrefersShow}, hiddenBackdropTags: ${_this.hiddenBackdropTags}, sideBarHiddenLibraries: ${_this.sideBarHiddenLibraries})';
}


}

/// @nodoc
abstract mixin class $ClientSettingsModelCopyWith<$Res>  {
  factory $ClientSettingsModelCopyWith(ClientSettingsModel value, $Res Function(ClientSettingsModel) _then) = _$ClientSettingsModelCopyWithImpl;
@useResult
$Res call({
 String? syncPath, TranscodeDownloadModel transcodeDownloadModel, TranscodeMusicDownloadModel transcodeMusicDownloadModel, Vector2 size, Duration? timeOut, Duration? nextUpDateCutoff, Duration updateNotificationsInterval, ThemeMode themeMode, ColorThemes? themeColor, bool singleColorTheme, bool deriveColorsFromItem, bool dynamicPosterColors, bool amoledBlack, ButtonLook buttonLook, bool blurPlaceHolders, ImageCacheSize imageCacheSize, ImageKeepTime imageKeepTime, LowMemoryMode lowMemoryMode, ScreensaverDelay screensaver, ScreensaverStyle screensaverStyle, ImageCachePolicy discoverImageCache, ImageCachePolicy photoImageCache, ImageCachePolicy chapterImageCache, bool blurUpcomingEpisodes, bool showMissingSpecials,@LocaleConvert() Locale? selectedLocale, bool enableMediaKeys, double posterSize, double? gridPosterSize, bool pinchPosterZoom, EpisodeDetailsViewType episodeViewType, LibraryViewTypes libraryViewType, bool mouseDragSupport, bool requireWifi, bool askDownloadQuality, bool expandSideBar, bool showAllCollectionTypes, int maxConcurrentDownloads, DynamicSchemeVariant schemeVariant, BackgroundType backgroundImage, bool enableBlurEffects, bool checkForUpdates, bool useSystemIME, KeyboardLayoutStyle keyboardLayout, bool keyboardWithArrowKeys, bool forceLeanBackMode, String? lastViewedUpdate, String? castServerUrl, bool castOriginalFiles, CastSubtitleChoice castSubtitles, bool castStyledSubtitles, Map<String, Map<String, String>> castFormats, Map<String, Map<String, String>> castFormatTests, Map<String, Map<String, String>> castLearned, Set<String> castFeedTold, Map<String, DateTime> castNoWay, Map<String, Map<String, String>> playerFormats, Map<String, Map<String, String>> playerFormatTests, String? omdbApiKey, int? libraryPageSize, Map<GlobalHotKeys, KeyCombination> shortcuts, Map<String, bool> episodeFavoritePrefersShow, Set<String> hiddenBackdropTags, Set<String> sideBarHiddenLibraries
});


$TranscodeDownloadModelCopyWith<$Res> get transcodeDownloadModel;

}
/// @nodoc
class _$ClientSettingsModelCopyWithImpl<$Res>
    implements $ClientSettingsModelCopyWith<$Res> {
  _$ClientSettingsModelCopyWithImpl(this._self, this._then);

  final ClientSettingsModel _self;
  final $Res Function(ClientSettingsModel) _then;

/// Create a copy of ClientSettingsModel
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? syncPath = freezed,Object? transcodeDownloadModel = null,Object? transcodeMusicDownloadModel = null,Object? size = null,Object? timeOut = freezed,Object? nextUpDateCutoff = freezed,Object? updateNotificationsInterval = null,Object? themeMode = null,Object? themeColor = freezed,Object? singleColorTheme = null,Object? deriveColorsFromItem = null,Object? dynamicPosterColors = null,Object? amoledBlack = null,Object? buttonLook = null,Object? blurPlaceHolders = null,Object? imageCacheSize = null,Object? imageKeepTime = null,Object? lowMemoryMode = null,Object? screensaver = null,Object? screensaverStyle = null,Object? discoverImageCache = null,Object? photoImageCache = null,Object? chapterImageCache = null,Object? blurUpcomingEpisodes = null,Object? showMissingSpecials = null,Object? selectedLocale = freezed,Object? enableMediaKeys = null,Object? posterSize = null,Object? gridPosterSize = freezed,Object? pinchPosterZoom = null,Object? episodeViewType = null,Object? libraryViewType = null,Object? mouseDragSupport = null,Object? requireWifi = null,Object? askDownloadQuality = null,Object? expandSideBar = null,Object? showAllCollectionTypes = null,Object? maxConcurrentDownloads = null,Object? schemeVariant = null,Object? backgroundImage = null,Object? enableBlurEffects = null,Object? checkForUpdates = null,Object? useSystemIME = null,Object? keyboardLayout = null,Object? keyboardWithArrowKeys = null,Object? forceLeanBackMode = null,Object? lastViewedUpdate = freezed,Object? castServerUrl = freezed,Object? castOriginalFiles = null,Object? castSubtitles = null,Object? castStyledSubtitles = null,Object? castFormats = null,Object? castFormatTests = null,Object? castLearned = null,Object? castFeedTold = null,Object? castNoWay = null,Object? playerFormats = null,Object? playerFormatTests = null,Object? omdbApiKey = freezed,Object? libraryPageSize = freezed,Object? shortcuts = null,Object? episodeFavoritePrefersShow = null,Object? hiddenBackdropTags = null,Object? sideBarHiddenLibraries = null,}) {
  return _then(ClientSettingsModel(
syncPath: freezed == syncPath ? _self.syncPath : syncPath // ignore: cast_nullable_to_non_nullable
as String?,transcodeDownloadModel: null == transcodeDownloadModel ? _self.transcodeDownloadModel : transcodeDownloadModel // ignore: cast_nullable_to_non_nullable
as TranscodeDownloadModel,transcodeMusicDownloadModel: null == transcodeMusicDownloadModel ? _self.transcodeMusicDownloadModel : transcodeMusicDownloadModel // ignore: cast_nullable_to_non_nullable
as TranscodeMusicDownloadModel,size: null == size ? _self.size : size // ignore: cast_nullable_to_non_nullable
as Vector2,timeOut: freezed == timeOut ? _self.timeOut : timeOut // ignore: cast_nullable_to_non_nullable
as Duration?,nextUpDateCutoff: freezed == nextUpDateCutoff ? _self.nextUpDateCutoff : nextUpDateCutoff // ignore: cast_nullable_to_non_nullable
as Duration?,updateNotificationsInterval: null == updateNotificationsInterval ? _self.updateNotificationsInterval : updateNotificationsInterval // ignore: cast_nullable_to_non_nullable
as Duration,themeMode: null == themeMode ? _self.themeMode : themeMode // ignore: cast_nullable_to_non_nullable
as ThemeMode,themeColor: freezed == themeColor ? _self.themeColor : themeColor // ignore: cast_nullable_to_non_nullable
as ColorThemes?,singleColorTheme: null == singleColorTheme ? _self.singleColorTheme : singleColorTheme // ignore: cast_nullable_to_non_nullable
as bool,deriveColorsFromItem: null == deriveColorsFromItem ? _self.deriveColorsFromItem : deriveColorsFromItem // ignore: cast_nullable_to_non_nullable
as bool,dynamicPosterColors: null == dynamicPosterColors ? _self.dynamicPosterColors : dynamicPosterColors // ignore: cast_nullable_to_non_nullable
as bool,amoledBlack: null == amoledBlack ? _self.amoledBlack : amoledBlack // ignore: cast_nullable_to_non_nullable
as bool,buttonLook: null == buttonLook ? _self.buttonLook : buttonLook // ignore: cast_nullable_to_non_nullable
as ButtonLook,blurPlaceHolders: null == blurPlaceHolders ? _self.blurPlaceHolders : blurPlaceHolders // ignore: cast_nullable_to_non_nullable
as bool,imageCacheSize: null == imageCacheSize ? _self.imageCacheSize : imageCacheSize // ignore: cast_nullable_to_non_nullable
as ImageCacheSize,imageKeepTime: null == imageKeepTime ? _self.imageKeepTime : imageKeepTime // ignore: cast_nullable_to_non_nullable
as ImageKeepTime,lowMemoryMode: null == lowMemoryMode ? _self.lowMemoryMode : lowMemoryMode // ignore: cast_nullable_to_non_nullable
as LowMemoryMode,screensaver: null == screensaver ? _self.screensaver : screensaver // ignore: cast_nullable_to_non_nullable
as ScreensaverDelay,screensaverStyle: null == screensaverStyle ? _self.screensaverStyle : screensaverStyle // ignore: cast_nullable_to_non_nullable
as ScreensaverStyle,discoverImageCache: null == discoverImageCache ? _self.discoverImageCache : discoverImageCache // ignore: cast_nullable_to_non_nullable
as ImageCachePolicy,photoImageCache: null == photoImageCache ? _self.photoImageCache : photoImageCache // ignore: cast_nullable_to_non_nullable
as ImageCachePolicy,chapterImageCache: null == chapterImageCache ? _self.chapterImageCache : chapterImageCache // ignore: cast_nullable_to_non_nullable
as ImageCachePolicy,blurUpcomingEpisodes: null == blurUpcomingEpisodes ? _self.blurUpcomingEpisodes : blurUpcomingEpisodes // ignore: cast_nullable_to_non_nullable
as bool,showMissingSpecials: null == showMissingSpecials ? _self.showMissingSpecials : showMissingSpecials // ignore: cast_nullable_to_non_nullable
as bool,selectedLocale: freezed == selectedLocale ? _self.selectedLocale : selectedLocale // ignore: cast_nullable_to_non_nullable
as Locale?,enableMediaKeys: null == enableMediaKeys ? _self.enableMediaKeys : enableMediaKeys // ignore: cast_nullable_to_non_nullable
as bool,posterSize: null == posterSize ? _self.posterSize : posterSize // ignore: cast_nullable_to_non_nullable
as double,gridPosterSize: freezed == gridPosterSize ? _self.gridPosterSize : gridPosterSize // ignore: cast_nullable_to_non_nullable
as double?,pinchPosterZoom: null == pinchPosterZoom ? _self.pinchPosterZoom : pinchPosterZoom // ignore: cast_nullable_to_non_nullable
as bool,episodeViewType: null == episodeViewType ? _self.episodeViewType : episodeViewType // ignore: cast_nullable_to_non_nullable
as EpisodeDetailsViewType,libraryViewType: null == libraryViewType ? _self.libraryViewType : libraryViewType // ignore: cast_nullable_to_non_nullable
as LibraryViewTypes,mouseDragSupport: null == mouseDragSupport ? _self.mouseDragSupport : mouseDragSupport // ignore: cast_nullable_to_non_nullable
as bool,requireWifi: null == requireWifi ? _self.requireWifi : requireWifi // ignore: cast_nullable_to_non_nullable
as bool,askDownloadQuality: null == askDownloadQuality ? _self.askDownloadQuality : askDownloadQuality // ignore: cast_nullable_to_non_nullable
as bool,expandSideBar: null == expandSideBar ? _self.expandSideBar : expandSideBar // ignore: cast_nullable_to_non_nullable
as bool,showAllCollectionTypes: null == showAllCollectionTypes ? _self.showAllCollectionTypes : showAllCollectionTypes // ignore: cast_nullable_to_non_nullable
as bool,maxConcurrentDownloads: null == maxConcurrentDownloads ? _self.maxConcurrentDownloads : maxConcurrentDownloads // ignore: cast_nullable_to_non_nullable
as int,schemeVariant: null == schemeVariant ? _self.schemeVariant : schemeVariant // ignore: cast_nullable_to_non_nullable
as DynamicSchemeVariant,backgroundImage: null == backgroundImage ? _self.backgroundImage : backgroundImage // ignore: cast_nullable_to_non_nullable
as BackgroundType,enableBlurEffects: null == enableBlurEffects ? _self.enableBlurEffects : enableBlurEffects // ignore: cast_nullable_to_non_nullable
as bool,checkForUpdates: null == checkForUpdates ? _self.checkForUpdates : checkForUpdates // ignore: cast_nullable_to_non_nullable
as bool,useSystemIME: null == useSystemIME ? _self.useSystemIME : useSystemIME // ignore: cast_nullable_to_non_nullable
as bool,keyboardLayout: null == keyboardLayout ? _self.keyboardLayout : keyboardLayout // ignore: cast_nullable_to_non_nullable
as KeyboardLayoutStyle,keyboardWithArrowKeys: null == keyboardWithArrowKeys ? _self.keyboardWithArrowKeys : keyboardWithArrowKeys // ignore: cast_nullable_to_non_nullable
as bool,forceLeanBackMode: null == forceLeanBackMode ? _self.forceLeanBackMode : forceLeanBackMode // ignore: cast_nullable_to_non_nullable
as bool,lastViewedUpdate: freezed == lastViewedUpdate ? _self.lastViewedUpdate : lastViewedUpdate // ignore: cast_nullable_to_non_nullable
as String?,castServerUrl: freezed == castServerUrl ? _self.castServerUrl : castServerUrl // ignore: cast_nullable_to_non_nullable
as String?,castOriginalFiles: null == castOriginalFiles ? _self.castOriginalFiles : castOriginalFiles // ignore: cast_nullable_to_non_nullable
as bool,castSubtitles: null == castSubtitles ? _self.castSubtitles : castSubtitles // ignore: cast_nullable_to_non_nullable
as CastSubtitleChoice,castStyledSubtitles: null == castStyledSubtitles ? _self.castStyledSubtitles : castStyledSubtitles // ignore: cast_nullable_to_non_nullable
as bool,castFormats: null == castFormats ? _self.castFormats : castFormats // ignore: cast_nullable_to_non_nullable
as Map<String, Map<String, String>>,castFormatTests: null == castFormatTests ? _self.castFormatTests : castFormatTests // ignore: cast_nullable_to_non_nullable
as Map<String, Map<String, String>>,castLearned: null == castLearned ? _self.castLearned : castLearned // ignore: cast_nullable_to_non_nullable
as Map<String, Map<String, String>>,castFeedTold: null == castFeedTold ? _self.castFeedTold : castFeedTold // ignore: cast_nullable_to_non_nullable
as Set<String>,castNoWay: null == castNoWay ? _self.castNoWay : castNoWay // ignore: cast_nullable_to_non_nullable
as Map<String, DateTime>,playerFormats: null == playerFormats ? _self.playerFormats : playerFormats // ignore: cast_nullable_to_non_nullable
as Map<String, Map<String, String>>,playerFormatTests: null == playerFormatTests ? _self.playerFormatTests : playerFormatTests // ignore: cast_nullable_to_non_nullable
as Map<String, Map<String, String>>,omdbApiKey: freezed == omdbApiKey ? _self.omdbApiKey : omdbApiKey // ignore: cast_nullable_to_non_nullable
as String?,libraryPageSize: freezed == libraryPageSize ? _self.libraryPageSize : libraryPageSize // ignore: cast_nullable_to_non_nullable
as int?,shortcuts: null == shortcuts ? _self.shortcuts : shortcuts // ignore: cast_nullable_to_non_nullable
as Map<GlobalHotKeys, KeyCombination>,episodeFavoritePrefersShow: null == episodeFavoritePrefersShow ? _self.episodeFavoritePrefersShow : episodeFavoritePrefersShow // ignore: cast_nullable_to_non_nullable
as Map<String, bool>,hiddenBackdropTags: null == hiddenBackdropTags ? _self.hiddenBackdropTags : hiddenBackdropTags // ignore: cast_nullable_to_non_nullable
as Set<String>,sideBarHiddenLibraries: null == sideBarHiddenLibraries ? _self.sideBarHiddenLibraries : sideBarHiddenLibraries // ignore: cast_nullable_to_non_nullable
as Set<String>,
  ));
}
/// Create a copy of ClientSettingsModel
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$TranscodeDownloadModelCopyWith<$Res> get transcodeDownloadModel {
  
  return $TranscodeDownloadModelCopyWith<$Res>(_self.transcodeDownloadModel, (value) {
    return _then(_self.copyWith(transcodeDownloadModel: value));
  });
}
}


/// Adds pattern-matching-related methods to [ClientSettingsModel].
extension ClientSettingsModelPatterns on ClientSettingsModel {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _ClientSettingsModel value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _ClientSettingsModel() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _ClientSettingsModel value)  $default,){
final _that = this;
switch (_that) {
case _ClientSettingsModel():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _ClientSettingsModel value)?  $default,){
final _that = this;
switch (_that) {
case _ClientSettingsModel() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String? syncPath,  TranscodeDownloadModel transcodeDownloadModel,  TranscodeMusicDownloadModel transcodeMusicDownloadModel,  Vector2 size,  Duration? timeOut,  Duration? nextUpDateCutoff,  Duration updateNotificationsInterval,  ThemeMode themeMode,  ColorThemes? themeColor,  bool singleColorTheme,  bool deriveColorsFromItem,  bool dynamicPosterColors,  bool amoledBlack,  ButtonLook buttonLook,  bool blurPlaceHolders,  ImageCacheSize imageCacheSize,  ImageKeepTime imageKeepTime,  LowMemoryMode lowMemoryMode,  ScreensaverDelay screensaver,  ScreensaverStyle screensaverStyle,  ImageCachePolicy discoverImageCache,  ImageCachePolicy photoImageCache,  ImageCachePolicy chapterImageCache,  bool blurUpcomingEpisodes,  bool showMissingSpecials, @LocaleConvert()  Locale? selectedLocale,  bool enableMediaKeys,  double posterSize,  double? gridPosterSize,  bool pinchPosterZoom,  EpisodeDetailsViewType episodeViewType,  LibraryViewTypes libraryViewType,  bool mouseDragSupport,  bool requireWifi,  bool askDownloadQuality,  bool expandSideBar,  bool showAllCollectionTypes,  int maxConcurrentDownloads,  DynamicSchemeVariant schemeVariant,  BackgroundType backgroundImage,  bool enableBlurEffects,  bool checkForUpdates,  bool useSystemIME,  KeyboardLayoutStyle keyboardLayout,  bool keyboardWithArrowKeys,  bool forceLeanBackMode,  String? lastViewedUpdate,  String? castServerUrl,  bool castOriginalFiles,  CastSubtitleChoice castSubtitles,  bool castStyledSubtitles,  Map<String, Map<String, String>> castFormats,  Map<String, Map<String, String>> castFormatTests,  Map<String, Map<String, String>> castLearned,  Set<String> castFeedTold,  Map<String, DateTime> castNoWay,  Map<String, Map<String, String>> playerFormats,  Map<String, Map<String, String>> playerFormatTests,  String? omdbApiKey,  int? libraryPageSize,  Map<GlobalHotKeys, KeyCombination> shortcuts,  Map<String, bool> episodeFavoritePrefersShow,  Set<String> hiddenBackdropTags,  Set<String> sideBarHiddenLibraries)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _ClientSettingsModel() when $default != null:
return $default(_that.syncPath,_that.transcodeDownloadModel,_that.transcodeMusicDownloadModel,_that.size,_that.timeOut,_that.nextUpDateCutoff,_that.updateNotificationsInterval,_that.themeMode,_that.themeColor,_that.singleColorTheme,_that.deriveColorsFromItem,_that.dynamicPosterColors,_that.amoledBlack,_that.buttonLook,_that.blurPlaceHolders,_that.imageCacheSize,_that.imageKeepTime,_that.lowMemoryMode,_that.screensaver,_that.screensaverStyle,_that.discoverImageCache,_that.photoImageCache,_that.chapterImageCache,_that.blurUpcomingEpisodes,_that.showMissingSpecials,_that.selectedLocale,_that.enableMediaKeys,_that.posterSize,_that.gridPosterSize,_that.pinchPosterZoom,_that.episodeViewType,_that.libraryViewType,_that.mouseDragSupport,_that.requireWifi,_that.askDownloadQuality,_that.expandSideBar,_that.showAllCollectionTypes,_that.maxConcurrentDownloads,_that.schemeVariant,_that.backgroundImage,_that.enableBlurEffects,_that.checkForUpdates,_that.useSystemIME,_that.keyboardLayout,_that.keyboardWithArrowKeys,_that.forceLeanBackMode,_that.lastViewedUpdate,_that.castServerUrl,_that.castOriginalFiles,_that.castSubtitles,_that.castStyledSubtitles,_that.castFormats,_that.castFormatTests,_that.castLearned,_that.castFeedTold,_that.castNoWay,_that.playerFormats,_that.playerFormatTests,_that.omdbApiKey,_that.libraryPageSize,_that.shortcuts,_that.episodeFavoritePrefersShow,_that.hiddenBackdropTags,_that.sideBarHiddenLibraries);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String? syncPath,  TranscodeDownloadModel transcodeDownloadModel,  TranscodeMusicDownloadModel transcodeMusicDownloadModel,  Vector2 size,  Duration? timeOut,  Duration? nextUpDateCutoff,  Duration updateNotificationsInterval,  ThemeMode themeMode,  ColorThemes? themeColor,  bool singleColorTheme,  bool deriveColorsFromItem,  bool dynamicPosterColors,  bool amoledBlack,  ButtonLook buttonLook,  bool blurPlaceHolders,  ImageCacheSize imageCacheSize,  ImageKeepTime imageKeepTime,  LowMemoryMode lowMemoryMode,  ScreensaverDelay screensaver,  ScreensaverStyle screensaverStyle,  ImageCachePolicy discoverImageCache,  ImageCachePolicy photoImageCache,  ImageCachePolicy chapterImageCache,  bool blurUpcomingEpisodes,  bool showMissingSpecials, @LocaleConvert()  Locale? selectedLocale,  bool enableMediaKeys,  double posterSize,  double? gridPosterSize,  bool pinchPosterZoom,  EpisodeDetailsViewType episodeViewType,  LibraryViewTypes libraryViewType,  bool mouseDragSupport,  bool requireWifi,  bool askDownloadQuality,  bool expandSideBar,  bool showAllCollectionTypes,  int maxConcurrentDownloads,  DynamicSchemeVariant schemeVariant,  BackgroundType backgroundImage,  bool enableBlurEffects,  bool checkForUpdates,  bool useSystemIME,  KeyboardLayoutStyle keyboardLayout,  bool keyboardWithArrowKeys,  bool forceLeanBackMode,  String? lastViewedUpdate,  String? castServerUrl,  bool castOriginalFiles,  CastSubtitleChoice castSubtitles,  bool castStyledSubtitles,  Map<String, Map<String, String>> castFormats,  Map<String, Map<String, String>> castFormatTests,  Map<String, Map<String, String>> castLearned,  Set<String> castFeedTold,  Map<String, DateTime> castNoWay,  Map<String, Map<String, String>> playerFormats,  Map<String, Map<String, String>> playerFormatTests,  String? omdbApiKey,  int? libraryPageSize,  Map<GlobalHotKeys, KeyCombination> shortcuts,  Map<String, bool> episodeFavoritePrefersShow,  Set<String> hiddenBackdropTags,  Set<String> sideBarHiddenLibraries)  $default,) {final _that = this;
switch (_that) {
case _ClientSettingsModel():
return $default(_that.syncPath,_that.transcodeDownloadModel,_that.transcodeMusicDownloadModel,_that.size,_that.timeOut,_that.nextUpDateCutoff,_that.updateNotificationsInterval,_that.themeMode,_that.themeColor,_that.singleColorTheme,_that.deriveColorsFromItem,_that.dynamicPosterColors,_that.amoledBlack,_that.buttonLook,_that.blurPlaceHolders,_that.imageCacheSize,_that.imageKeepTime,_that.lowMemoryMode,_that.screensaver,_that.screensaverStyle,_that.discoverImageCache,_that.photoImageCache,_that.chapterImageCache,_that.blurUpcomingEpisodes,_that.showMissingSpecials,_that.selectedLocale,_that.enableMediaKeys,_that.posterSize,_that.gridPosterSize,_that.pinchPosterZoom,_that.episodeViewType,_that.libraryViewType,_that.mouseDragSupport,_that.requireWifi,_that.askDownloadQuality,_that.expandSideBar,_that.showAllCollectionTypes,_that.maxConcurrentDownloads,_that.schemeVariant,_that.backgroundImage,_that.enableBlurEffects,_that.checkForUpdates,_that.useSystemIME,_that.keyboardLayout,_that.keyboardWithArrowKeys,_that.forceLeanBackMode,_that.lastViewedUpdate,_that.castServerUrl,_that.castOriginalFiles,_that.castSubtitles,_that.castStyledSubtitles,_that.castFormats,_that.castFormatTests,_that.castLearned,_that.castFeedTold,_that.castNoWay,_that.playerFormats,_that.playerFormatTests,_that.omdbApiKey,_that.libraryPageSize,_that.shortcuts,_that.episodeFavoritePrefersShow,_that.hiddenBackdropTags,_that.sideBarHiddenLibraries);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String? syncPath,  TranscodeDownloadModel transcodeDownloadModel,  TranscodeMusicDownloadModel transcodeMusicDownloadModel,  Vector2 size,  Duration? timeOut,  Duration? nextUpDateCutoff,  Duration updateNotificationsInterval,  ThemeMode themeMode,  ColorThemes? themeColor,  bool singleColorTheme,  bool deriveColorsFromItem,  bool dynamicPosterColors,  bool amoledBlack,  ButtonLook buttonLook,  bool blurPlaceHolders,  ImageCacheSize imageCacheSize,  ImageKeepTime imageKeepTime,  LowMemoryMode lowMemoryMode,  ScreensaverDelay screensaver,  ScreensaverStyle screensaverStyle,  ImageCachePolicy discoverImageCache,  ImageCachePolicy photoImageCache,  ImageCachePolicy chapterImageCache,  bool blurUpcomingEpisodes,  bool showMissingSpecials, @LocaleConvert()  Locale? selectedLocale,  bool enableMediaKeys,  double posterSize,  double? gridPosterSize,  bool pinchPosterZoom,  EpisodeDetailsViewType episodeViewType,  LibraryViewTypes libraryViewType,  bool mouseDragSupport,  bool requireWifi,  bool askDownloadQuality,  bool expandSideBar,  bool showAllCollectionTypes,  int maxConcurrentDownloads,  DynamicSchemeVariant schemeVariant,  BackgroundType backgroundImage,  bool enableBlurEffects,  bool checkForUpdates,  bool useSystemIME,  KeyboardLayoutStyle keyboardLayout,  bool keyboardWithArrowKeys,  bool forceLeanBackMode,  String? lastViewedUpdate,  String? castServerUrl,  bool castOriginalFiles,  CastSubtitleChoice castSubtitles,  bool castStyledSubtitles,  Map<String, Map<String, String>> castFormats,  Map<String, Map<String, String>> castFormatTests,  Map<String, Map<String, String>> castLearned,  Set<String> castFeedTold,  Map<String, DateTime> castNoWay,  Map<String, Map<String, String>> playerFormats,  Map<String, Map<String, String>> playerFormatTests,  String? omdbApiKey,  int? libraryPageSize,  Map<GlobalHotKeys, KeyCombination> shortcuts,  Map<String, bool> episodeFavoritePrefersShow,  Set<String> hiddenBackdropTags,  Set<String> sideBarHiddenLibraries)?  $default,) {final _that = this;
switch (_that) {
case _ClientSettingsModel() when $default != null:
return $default(_that.syncPath,_that.transcodeDownloadModel,_that.transcodeMusicDownloadModel,_that.size,_that.timeOut,_that.nextUpDateCutoff,_that.updateNotificationsInterval,_that.themeMode,_that.themeColor,_that.singleColorTheme,_that.deriveColorsFromItem,_that.dynamicPosterColors,_that.amoledBlack,_that.buttonLook,_that.blurPlaceHolders,_that.imageCacheSize,_that.imageKeepTime,_that.lowMemoryMode,_that.screensaver,_that.screensaverStyle,_that.discoverImageCache,_that.photoImageCache,_that.chapterImageCache,_that.blurUpcomingEpisodes,_that.showMissingSpecials,_that.selectedLocale,_that.enableMediaKeys,_that.posterSize,_that.gridPosterSize,_that.pinchPosterZoom,_that.episodeViewType,_that.libraryViewType,_that.mouseDragSupport,_that.requireWifi,_that.askDownloadQuality,_that.expandSideBar,_that.showAllCollectionTypes,_that.maxConcurrentDownloads,_that.schemeVariant,_that.backgroundImage,_that.enableBlurEffects,_that.checkForUpdates,_that.useSystemIME,_that.keyboardLayout,_that.keyboardWithArrowKeys,_that.forceLeanBackMode,_that.lastViewedUpdate,_that.castServerUrl,_that.castOriginalFiles,_that.castSubtitles,_that.castStyledSubtitles,_that.castFormats,_that.castFormatTests,_that.castLearned,_that.castFeedTold,_that.castNoWay,_that.playerFormats,_that.playerFormatTests,_that.omdbApiKey,_that.libraryPageSize,_that.shortcuts,_that.episodeFavoritePrefersShow,_that.hiddenBackdropTags,_that.sideBarHiddenLibraries);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _ClientSettingsModel extends ClientSettingsModel with DiagnosticableTreeMixin {
   _ClientSettingsModel({this.syncPath, required this.transcodeDownloadModel, this.transcodeMusicDownloadModel = const TranscodeMusicDownloadModel(), this.size = const Vector2(x: 1280, y: 720), this.timeOut = const Duration(seconds: 30), this.nextUpDateCutoff, this.updateNotificationsInterval = const Duration(hours: 1), this.themeMode = ThemeMode.system, this.themeColor, this.singleColorTheme = true, this.deriveColorsFromItem = false, this.dynamicPosterColors = false, this.amoledBlack = false, this.buttonLook = ButtonLook.glass, this.blurPlaceHolders = true, this.imageCacheSize = ImageCacheSize.balanced, this.imageKeepTime = ImageKeepTime.threeMonths, this.lowMemoryMode = LowMemoryMode.auto, this.screensaver = ScreensaverDelay.auto, this.screensaverStyle = ScreensaverStyle.drift, this.discoverImageCache = ImageCachePolicy.day, this.photoImageCache = ImageCachePolicy.day, this.chapterImageCache = ImageCachePolicy.keep, this.blurUpcomingEpisodes = false, this.showMissingSpecials = false, @LocaleConvert() this.selectedLocale, this.enableMediaKeys = true, this.posterSize = 0.7, this.gridPosterSize, this.pinchPosterZoom = false, this.episodeViewType = EpisodeDetailsViewType.row, this.libraryViewType = LibraryViewTypes.grid, this.mouseDragSupport = false, this.requireWifi = true, this.askDownloadQuality = true, this.expandSideBar = false, this.showAllCollectionTypes = false, this.maxConcurrentDownloads = 2, this.schemeVariant = DynamicSchemeVariant.rainbow, this.backgroundImage = BackgroundType.blurred, this.enableBlurEffects = true, this.checkForUpdates = true, this.useSystemIME = false, this.keyboardLayout = KeyboardLayoutStyle.alphabetical, this.keyboardWithArrowKeys = false, this.forceLeanBackMode = false, this.lastViewedUpdate, this.castServerUrl, this.castOriginalFiles = false, this.castSubtitles = CastSubtitleChoice.keepQuality, this.castStyledSubtitles = false,  Map<String, Map<String, String>> castFormats = const {},  Map<String, Map<String, String>> castFormatTests = const {},  Map<String, Map<String, String>> castLearned = const {},  Set<String> castFeedTold = const {},  Map<String, DateTime> castNoWay = const {},  Map<String, Map<String, String>> playerFormats = const {},  Map<String, Map<String, String>> playerFormatTests = const {}, this.omdbApiKey, this.libraryPageSize,  Map<GlobalHotKeys, KeyCombination> shortcuts = const {},  Map<String, bool> episodeFavoritePrefersShow = const {},  Set<String> hiddenBackdropTags = const {},  Set<String> sideBarHiddenLibraries = const {}}): _castFormats = castFormats,_castFormatTests = castFormatTests,_castLearned = castLearned,_castFeedTold = castFeedTold,_castNoWay = castNoWay,_playerFormats = playerFormats,_playerFormatTests = playerFormatTests,_shortcuts = shortcuts,_episodeFavoritePrefersShow = episodeFavoritePrefersShow,_hiddenBackdropTags = hiddenBackdropTags,_sideBarHiddenLibraries = sideBarHiddenLibraries,super._();
  factory _ClientSettingsModel.fromJson(Map<String, dynamic> json) => _$ClientSettingsModelFromJson(json);

@override final  String? syncPath;
@override final  TranscodeDownloadModel transcodeDownloadModel;
@override@JsonKey() final  TranscodeMusicDownloadModel transcodeMusicDownloadModel;
@override@JsonKey() final  Vector2 size;
@override@JsonKey() final  Duration? timeOut;
@override final  Duration? nextUpDateCutoff;
@override@JsonKey() final  Duration updateNotificationsInterval;
@override@JsonKey() final  ThemeMode themeMode;
@override final  ColorThemes? themeColor;
/// Collapses a two-colour preset down to its primary. The preset itself is
/// left alone, so turning this back off restores the pair.
@override@JsonKey() final  bool singleColorTheme;
@override@JsonKey() final  bool deriveColorsFromItem;
@override@JsonKey() final  bool dynamicPosterColors;
@override@JsonKey() final  bool amoledBlack;
/// How every button in the app looks: classic, glass or spotlight.
@override@JsonKey() final  ButtonLook buttonLook;
@override@JsonKey() final  bool blurPlaceHolders;
/// How much disk and memory artwork is allowed to occupy. A new install
/// starts at [ImageCacheSize.forDevice].
@override@JsonKey() final  ImageCacheSize imageCacheSize;
/// How long a picture is kept after it was last shown.
@override@JsonKey() final  ImageKeepTime imageKeepTime;
/// When to give up memory-hungry extras; see lowMemoryProvider.
@override@JsonKey() final  LowMemoryMode lowMemoryMode;
/// When artwork takes over the screen while nothing is pressed.
@override@JsonKey() final  ScreensaverDelay screensaver;
/// What it shows when it does.
@override@JsonKey() final  ScreensaverStyle screensaverStyle;
/// Seerr and other outside artwork: browsing Discover would otherwise
/// push library posters out of the cache for pictures of things you do
/// not have.
@override@JsonKey() final  ImageCachePolicy discoverImageCache;
/// Photos opened full size, a few megabytes each.
@override@JsonKey() final  ImageCachePolicy photoImageCache;
@override@JsonKey() final  ImageCachePolicy chapterImageCache;
@override@JsonKey() final  bool blurUpcomingEpisodes;
/// Whether a show's page lists the specials the server knows of but that
/// are not in the library. Off by default: a Specials season is often
/// nothing but these, and they crowded "All". Missing episodes of the
/// show's own seasons always show.
@override@JsonKey() final  bool showMissingSpecials;
@override@LocaleConvert() final  Locale? selectedLocale;
@override@JsonKey() final  bool enableMediaKeys;
@override@JsonKey() final  double posterSize;
/// The poster size in grids - a library, search, a collection - when it
/// is set apart from [posterSize]; null is the same size as everywhere
/// else. See [gridPosterMultiplier].
@override final  double? gridPosterSize;
@override@JsonKey() final  bool pinchPosterZoom;
/// A show's episodes as a row or a list, as last picked on a show page.
@override@JsonKey() final  EpisodeDetailsViewType episodeViewType;
/// A library as a grid, a list or masonry, as last picked in one.
@override@JsonKey() final  LibraryViewTypes libraryViewType;
@override@JsonKey() final  bool mouseDragSupport;
@override@JsonKey() final  bool requireWifi;
/// Whether pressing download asks for the quality first. Cleared by the
/// "always use these settings" box in that dialog, and restorable from
/// Settings so the choice is not a one-way door.
@override@JsonKey() final  bool askDownloadQuality;
@override@JsonKey() final  bool expandSideBar;
@override@JsonKey() final  bool showAllCollectionTypes;
@override@JsonKey() final  int maxConcurrentDownloads;
@override@JsonKey() final  DynamicSchemeVariant schemeVariant;
@override@JsonKey() final  BackgroundType backgroundImage;
@override@JsonKey() final  bool enableBlurEffects;
@override@JsonKey() final  bool checkForUpdates;
@override@JsonKey() final  bool useSystemIME;
/// The order of the letters on the app's on-screen keyboard.
@override@JsonKey() final  KeyboardLayoutStyle keyboardLayout;
/// The app's keyboard opens from a field chosen with the arrow keys too,
/// not only with a controller's or a remote's OK: for a controller that
/// reaches the computer as a keyboard. See OnScreenKeyboardPolicy.
@override@JsonKey() final  bool keyboardWithArrowKeys;
@override@JsonKey() final  bool forceLeanBackMode;
@override final  String? lastViewedUpdate;
@override final  String? castServerUrl;
/// A Chromecast plays the file itself on Google's receiver, handed over
/// by this app, instead of Jellyfin's receiver playing from the server.
@override@JsonKey() final  bool castOriginalFiles;
/// What happens with a subtitle a cast device can only show drawn into
/// the picture, and whether one with a look of its own (ASS) keeps it,
/// which takes the same.
@override@JsonKey() final  CastSubtitleChoice castSubtitles;
@override@JsonKey() final  bool castStyledSubtitles;
/// What the viewer says about a format on a device that is cast to, by
/// the device's id (see [StoredFormatChoices]).
 final  Map<String, Map<String, String>> _castFormats;
/// What the viewer says about a format on a device that is cast to, by
/// the device's id (see [StoredFormatChoices]).
@override@JsonKey() Map<String, Map<String, String>> get castFormats {
  if (_castFormats is EqualUnmodifiableMapView) return _castFormats;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_castFormats);
}

/// What the test found there: "original" played, "convert" did not.
 final  Map<String, Map<String, String>> _castFormatTests;
/// What the test found there: "original" played, "convert" did not.
@override@JsonKey() Map<String, Map<String, String>> get castFormatTests {
  if (_castFormatTests is EqualUnmodifiableMapView) return _castFormatTests;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_castFormatTests);
}

/// Kinds of file such a device did not play, by its id, and the step
/// ([CastStreamStep]) that did.
 final  Map<String, Map<String, String>> _castLearned;
/// Kinds of file such a device did not play, by its id, and the step
/// ([CastStreamStep]) that did.
@override@JsonKey() Map<String, Map<String, String>> get castLearned {
  if (_castLearned is EqualUnmodifiableMapView) return _castLearned;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_castLearned);
}

/// The cast devices, by id, for which it was told once that the film
/// goes through this device.
 final  Set<String> _castFeedTold;
/// The cast devices, by id, for which it was told once that the film
/// goes through this device.
@override@JsonKey() Set<String> get castFeedTold {
  if (_castFeedTold is EqualUnmodifiableSetView) return _castFeedTold;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableSetView(_castFeedTold);
}

/// Televisions that did not get to a server themselves, and until when that
/// is taken for granted: finding it out takes a while each time.
 final  Map<String, DateTime> _castNoWay;
/// Televisions that did not get to a server themselves, and until when that
/// is taken for granted: finding it out takes a while each time.
@override@JsonKey() Map<String, DateTime> get castNoWay {
  if (_castNoWay is EqualUnmodifiableMapView) return _castNoWay;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_castNoWay);
}

/// The same two for this device's own players, by the player's name.
 final  Map<String, Map<String, String>> _playerFormats;
/// The same two for this device's own players, by the player's name.
@override@JsonKey() Map<String, Map<String, String>> get playerFormats {
  if (_playerFormats is EqualUnmodifiableMapView) return _playerFormats;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_playerFormats);
}

 final  Map<String, Map<String, String>> _playerFormatTests;
@override@JsonKey() Map<String, Map<String, String>> get playerFormatTests {
  if (_playerFormatTests is EqualUnmodifiableMapView) return _playerFormatTests;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_playerFormatTests);
}

/// A key for omdbapi.com, so a film's IMDb, Rotten Tomatoes and Metacritic
/// scores can be shown without Jellyseerr. Free keys exist; none is shipped.
@override final  String? omdbApiKey;
/// Posters loaded at a time in a library; 0 loads all of it at once.
/// Unset is 100.
@override final  int? libraryPageSize;
 final  Map<GlobalHotKeys, KeyCombination> _shortcuts;
@override@JsonKey() Map<GlobalHotKeys, KeyCombination> get shortcuts {
  if (_shortcuts is EqualUnmodifiableMapView) return _shortcuts;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_shortcuts);
}

/// Per-show answer to "favorite the episode or the whole show?" —
/// showId → true when the user chose the show, false for the episode.
/// Asked once per show, remembered here.
 final  Map<String, bool> _episodeFavoritePrefersShow;
/// Per-show answer to "favorite the episode or the whole show?" —
/// showId → true when the user chose the show, false for the episode.
/// Asked once per show, remembered here.
@override@JsonKey() Map<String, bool> get episodeFavoritePrefersShow {
  if (_episodeFavoritePrefersShow is EqualUnmodifiableMapView) return _episodeFavoritePrefersShow;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_episodeFavoritePrefersShow);
}

/// Backdrops taken out of rotation, by server image tag. The file stays
/// on the server; the app just never picks it as a background. Jellyfin
/// has nowhere to keep this per user, so it travels with the settings.
 final  Set<String> _hiddenBackdropTags;
/// Backdrops taken out of rotation, by server image tag. The file stays
/// on the server; the app just never picks it as a background. Jellyfin
/// has nowhere to keep this per user, so it travels with the settings.
@override@JsonKey() Set<String> get hiddenBackdropTags {
  if (_hiddenBackdropTags is EqualUnmodifiableSetView) return _hiddenBackdropTags;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableSetView(_hiddenBackdropTags);
}

/// Libraries taken off the side bar, by id: "Remove from sidebar" on the
/// library's entry, undone by "Add to sidebar" on its card in the Library
/// tab. Every library is listed until it is taken off.
 final  Set<String> _sideBarHiddenLibraries;
/// Libraries taken off the side bar, by id: "Remove from sidebar" on the
/// library's entry, undone by "Add to sidebar" on its card in the Library
/// tab. Every library is listed until it is taken off.
@override@JsonKey() Set<String> get sideBarHiddenLibraries {
  if (_sideBarHiddenLibraries is EqualUnmodifiableSetView) return _sideBarHiddenLibraries;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableSetView(_sideBarHiddenLibraries);
}


/// Create a copy of ClientSettingsModel
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$ClientSettingsModelCopyWith<_ClientSettingsModel> get copyWith => __$ClientSettingsModelCopyWithImpl<_ClientSettingsModel>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$ClientSettingsModelToJson(this, );
}
@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    properties
    ..add(DiagnosticsProperty('type', 'ClientSettingsModel'))
    ..add(DiagnosticsProperty('syncPath', syncPath))..add(DiagnosticsProperty('transcodeDownloadModel', transcodeDownloadModel))..add(DiagnosticsProperty('transcodeMusicDownloadModel', transcodeMusicDownloadModel))..add(DiagnosticsProperty('size', size))..add(DiagnosticsProperty('timeOut', timeOut))..add(DiagnosticsProperty('nextUpDateCutoff', nextUpDateCutoff))..add(DiagnosticsProperty('updateNotificationsInterval', updateNotificationsInterval))..add(DiagnosticsProperty('themeMode', themeMode))..add(DiagnosticsProperty('themeColor', themeColor))..add(DiagnosticsProperty('singleColorTheme', singleColorTheme))..add(DiagnosticsProperty('deriveColorsFromItem', deriveColorsFromItem))..add(DiagnosticsProperty('dynamicPosterColors', dynamicPosterColors))..add(DiagnosticsProperty('amoledBlack', amoledBlack))..add(DiagnosticsProperty('buttonLook', buttonLook))..add(DiagnosticsProperty('blurPlaceHolders', blurPlaceHolders))..add(DiagnosticsProperty('imageCacheSize', imageCacheSize))..add(DiagnosticsProperty('imageKeepTime', imageKeepTime))..add(DiagnosticsProperty('lowMemoryMode', lowMemoryMode))..add(DiagnosticsProperty('screensaver', screensaver))..add(DiagnosticsProperty('screensaverStyle', screensaverStyle))..add(DiagnosticsProperty('discoverImageCache', discoverImageCache))..add(DiagnosticsProperty('photoImageCache', photoImageCache))..add(DiagnosticsProperty('chapterImageCache', chapterImageCache))..add(DiagnosticsProperty('blurUpcomingEpisodes', blurUpcomingEpisodes))..add(DiagnosticsProperty('showMissingSpecials', showMissingSpecials))..add(DiagnosticsProperty('selectedLocale', selectedLocale))..add(DiagnosticsProperty('enableMediaKeys', enableMediaKeys))..add(DiagnosticsProperty('posterSize', posterSize))..add(DiagnosticsProperty('gridPosterSize', gridPosterSize))..add(DiagnosticsProperty('pinchPosterZoom', pinchPosterZoom))..add(DiagnosticsProperty('episodeViewType', episodeViewType))..add(DiagnosticsProperty('libraryViewType', libraryViewType))..add(DiagnosticsProperty('mouseDragSupport', mouseDragSupport))..add(DiagnosticsProperty('requireWifi', requireWifi))..add(DiagnosticsProperty('askDownloadQuality', askDownloadQuality))..add(DiagnosticsProperty('expandSideBar', expandSideBar))..add(DiagnosticsProperty('showAllCollectionTypes', showAllCollectionTypes))..add(DiagnosticsProperty('maxConcurrentDownloads', maxConcurrentDownloads))..add(DiagnosticsProperty('schemeVariant', schemeVariant))..add(DiagnosticsProperty('backgroundImage', backgroundImage))..add(DiagnosticsProperty('enableBlurEffects', enableBlurEffects))..add(DiagnosticsProperty('checkForUpdates', checkForUpdates))..add(DiagnosticsProperty('useSystemIME', useSystemIME))..add(DiagnosticsProperty('keyboardLayout', keyboardLayout))..add(DiagnosticsProperty('keyboardWithArrowKeys', keyboardWithArrowKeys))..add(DiagnosticsProperty('forceLeanBackMode', forceLeanBackMode))..add(DiagnosticsProperty('lastViewedUpdate', lastViewedUpdate))..add(DiagnosticsProperty('castServerUrl', castServerUrl))..add(DiagnosticsProperty('castOriginalFiles', castOriginalFiles))..add(DiagnosticsProperty('castSubtitles', castSubtitles))..add(DiagnosticsProperty('castStyledSubtitles', castStyledSubtitles))..add(DiagnosticsProperty('castFormats', castFormats))..add(DiagnosticsProperty('castFormatTests', castFormatTests))..add(DiagnosticsProperty('castLearned', castLearned))..add(DiagnosticsProperty('castFeedTold', castFeedTold))..add(DiagnosticsProperty('castNoWay', castNoWay))..add(DiagnosticsProperty('playerFormats', playerFormats))..add(DiagnosticsProperty('playerFormatTests', playerFormatTests))..add(DiagnosticsProperty('omdbApiKey', omdbApiKey))..add(DiagnosticsProperty('libraryPageSize', libraryPageSize))..add(DiagnosticsProperty('shortcuts', shortcuts))..add(DiagnosticsProperty('episodeFavoritePrefersShow', episodeFavoritePrefersShow))..add(DiagnosticsProperty('hiddenBackdropTags', hiddenBackdropTags))..add(DiagnosticsProperty('sideBarHiddenLibraries', sideBarHiddenLibraries));
}



@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
    return 'ClientSettingsModel(syncPath: $syncPath, transcodeDownloadModel: $transcodeDownloadModel, transcodeMusicDownloadModel: $transcodeMusicDownloadModel, size: $size, timeOut: $timeOut, nextUpDateCutoff: $nextUpDateCutoff, updateNotificationsInterval: $updateNotificationsInterval, themeMode: $themeMode, themeColor: $themeColor, singleColorTheme: $singleColorTheme, deriveColorsFromItem: $deriveColorsFromItem, dynamicPosterColors: $dynamicPosterColors, amoledBlack: $amoledBlack, buttonLook: $buttonLook, blurPlaceHolders: $blurPlaceHolders, imageCacheSize: $imageCacheSize, imageKeepTime: $imageKeepTime, lowMemoryMode: $lowMemoryMode, screensaver: $screensaver, screensaverStyle: $screensaverStyle, discoverImageCache: $discoverImageCache, photoImageCache: $photoImageCache, chapterImageCache: $chapterImageCache, blurUpcomingEpisodes: $blurUpcomingEpisodes, showMissingSpecials: $showMissingSpecials, selectedLocale: $selectedLocale, enableMediaKeys: $enableMediaKeys, posterSize: $posterSize, gridPosterSize: $gridPosterSize, pinchPosterZoom: $pinchPosterZoom, episodeViewType: $episodeViewType, libraryViewType: $libraryViewType, mouseDragSupport: $mouseDragSupport, requireWifi: $requireWifi, askDownloadQuality: $askDownloadQuality, expandSideBar: $expandSideBar, showAllCollectionTypes: $showAllCollectionTypes, maxConcurrentDownloads: $maxConcurrentDownloads, schemeVariant: $schemeVariant, backgroundImage: $backgroundImage, enableBlurEffects: $enableBlurEffects, checkForUpdates: $checkForUpdates, useSystemIME: $useSystemIME, keyboardLayout: $keyboardLayout, keyboardWithArrowKeys: $keyboardWithArrowKeys, forceLeanBackMode: $forceLeanBackMode, lastViewedUpdate: $lastViewedUpdate, castServerUrl: $castServerUrl, castOriginalFiles: $castOriginalFiles, castSubtitles: $castSubtitles, castStyledSubtitles: $castStyledSubtitles, castFormats: $castFormats, castFormatTests: $castFormatTests, castLearned: $castLearned, castFeedTold: $castFeedTold, castNoWay: $castNoWay, playerFormats: $playerFormats, playerFormatTests: $playerFormatTests, omdbApiKey: $omdbApiKey, libraryPageSize: $libraryPageSize, shortcuts: $shortcuts, episodeFavoritePrefersShow: $episodeFavoritePrefersShow, hiddenBackdropTags: $hiddenBackdropTags, sideBarHiddenLibraries: $sideBarHiddenLibraries)';
}


}

/// @nodoc
abstract mixin class _$ClientSettingsModelCopyWith<$Res> implements $ClientSettingsModelCopyWith<$Res> {
  factory _$ClientSettingsModelCopyWith(_ClientSettingsModel value, $Res Function(_ClientSettingsModel) _then) = __$ClientSettingsModelCopyWithImpl;
@override @useResult
$Res call({
 String? syncPath, TranscodeDownloadModel transcodeDownloadModel, TranscodeMusicDownloadModel transcodeMusicDownloadModel, Vector2 size, Duration? timeOut, Duration? nextUpDateCutoff, Duration updateNotificationsInterval, ThemeMode themeMode, ColorThemes? themeColor, bool singleColorTheme, bool deriveColorsFromItem, bool dynamicPosterColors, bool amoledBlack, ButtonLook buttonLook, bool blurPlaceHolders, ImageCacheSize imageCacheSize, ImageKeepTime imageKeepTime, LowMemoryMode lowMemoryMode, ScreensaverDelay screensaver, ScreensaverStyle screensaverStyle, ImageCachePolicy discoverImageCache, ImageCachePolicy photoImageCache, ImageCachePolicy chapterImageCache, bool blurUpcomingEpisodes, bool showMissingSpecials,@LocaleConvert() Locale? selectedLocale, bool enableMediaKeys, double posterSize, double? gridPosterSize, bool pinchPosterZoom, EpisodeDetailsViewType episodeViewType, LibraryViewTypes libraryViewType, bool mouseDragSupport, bool requireWifi, bool askDownloadQuality, bool expandSideBar, bool showAllCollectionTypes, int maxConcurrentDownloads, DynamicSchemeVariant schemeVariant, BackgroundType backgroundImage, bool enableBlurEffects, bool checkForUpdates, bool useSystemIME, KeyboardLayoutStyle keyboardLayout, bool keyboardWithArrowKeys, bool forceLeanBackMode, String? lastViewedUpdate, String? castServerUrl, bool castOriginalFiles, CastSubtitleChoice castSubtitles, bool castStyledSubtitles, Map<String, Map<String, String>> castFormats, Map<String, Map<String, String>> castFormatTests, Map<String, Map<String, String>> castLearned, Set<String> castFeedTold, Map<String, DateTime> castNoWay, Map<String, Map<String, String>> playerFormats, Map<String, Map<String, String>> playerFormatTests, String? omdbApiKey, int? libraryPageSize, Map<GlobalHotKeys, KeyCombination> shortcuts, Map<String, bool> episodeFavoritePrefersShow, Set<String> hiddenBackdropTags, Set<String> sideBarHiddenLibraries
});


@override $TranscodeDownloadModelCopyWith<$Res> get transcodeDownloadModel;

}
/// @nodoc
class __$ClientSettingsModelCopyWithImpl<$Res>
    implements _$ClientSettingsModelCopyWith<$Res> {
  __$ClientSettingsModelCopyWithImpl(this._self, this._then);

  final _ClientSettingsModel _self;
  final $Res Function(_ClientSettingsModel) _then;

/// Create a copy of ClientSettingsModel
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? syncPath = freezed,Object? transcodeDownloadModel = null,Object? transcodeMusicDownloadModel = null,Object? size = null,Object? timeOut = freezed,Object? nextUpDateCutoff = freezed,Object? updateNotificationsInterval = null,Object? themeMode = null,Object? themeColor = freezed,Object? singleColorTheme = null,Object? deriveColorsFromItem = null,Object? dynamicPosterColors = null,Object? amoledBlack = null,Object? buttonLook = null,Object? blurPlaceHolders = null,Object? imageCacheSize = null,Object? imageKeepTime = null,Object? lowMemoryMode = null,Object? screensaver = null,Object? screensaverStyle = null,Object? discoverImageCache = null,Object? photoImageCache = null,Object? chapterImageCache = null,Object? blurUpcomingEpisodes = null,Object? showMissingSpecials = null,Object? selectedLocale = freezed,Object? enableMediaKeys = null,Object? posterSize = null,Object? gridPosterSize = freezed,Object? pinchPosterZoom = null,Object? episodeViewType = null,Object? libraryViewType = null,Object? mouseDragSupport = null,Object? requireWifi = null,Object? askDownloadQuality = null,Object? expandSideBar = null,Object? showAllCollectionTypes = null,Object? maxConcurrentDownloads = null,Object? schemeVariant = null,Object? backgroundImage = null,Object? enableBlurEffects = null,Object? checkForUpdates = null,Object? useSystemIME = null,Object? keyboardLayout = null,Object? keyboardWithArrowKeys = null,Object? forceLeanBackMode = null,Object? lastViewedUpdate = freezed,Object? castServerUrl = freezed,Object? castOriginalFiles = null,Object? castSubtitles = null,Object? castStyledSubtitles = null,Object? castFormats = null,Object? castFormatTests = null,Object? castLearned = null,Object? castFeedTold = null,Object? castNoWay = null,Object? playerFormats = null,Object? playerFormatTests = null,Object? omdbApiKey = freezed,Object? libraryPageSize = freezed,Object? shortcuts = null,Object? episodeFavoritePrefersShow = null,Object? hiddenBackdropTags = null,Object? sideBarHiddenLibraries = null,}) {
  return _then(_ClientSettingsModel(
syncPath: freezed == syncPath ? _self.syncPath : syncPath // ignore: cast_nullable_to_non_nullable
as String?,transcodeDownloadModel: null == transcodeDownloadModel ? _self.transcodeDownloadModel : transcodeDownloadModel // ignore: cast_nullable_to_non_nullable
as TranscodeDownloadModel,transcodeMusicDownloadModel: null == transcodeMusicDownloadModel ? _self.transcodeMusicDownloadModel : transcodeMusicDownloadModel // ignore: cast_nullable_to_non_nullable
as TranscodeMusicDownloadModel,size: null == size ? _self.size : size // ignore: cast_nullable_to_non_nullable
as Vector2,timeOut: freezed == timeOut ? _self.timeOut : timeOut // ignore: cast_nullable_to_non_nullable
as Duration?,nextUpDateCutoff: freezed == nextUpDateCutoff ? _self.nextUpDateCutoff : nextUpDateCutoff // ignore: cast_nullable_to_non_nullable
as Duration?,updateNotificationsInterval: null == updateNotificationsInterval ? _self.updateNotificationsInterval : updateNotificationsInterval // ignore: cast_nullable_to_non_nullable
as Duration,themeMode: null == themeMode ? _self.themeMode : themeMode // ignore: cast_nullable_to_non_nullable
as ThemeMode,themeColor: freezed == themeColor ? _self.themeColor : themeColor // ignore: cast_nullable_to_non_nullable
as ColorThemes?,singleColorTheme: null == singleColorTheme ? _self.singleColorTheme : singleColorTheme // ignore: cast_nullable_to_non_nullable
as bool,deriveColorsFromItem: null == deriveColorsFromItem ? _self.deriveColorsFromItem : deriveColorsFromItem // ignore: cast_nullable_to_non_nullable
as bool,dynamicPosterColors: null == dynamicPosterColors ? _self.dynamicPosterColors : dynamicPosterColors // ignore: cast_nullable_to_non_nullable
as bool,amoledBlack: null == amoledBlack ? _self.amoledBlack : amoledBlack // ignore: cast_nullable_to_non_nullable
as bool,buttonLook: null == buttonLook ? _self.buttonLook : buttonLook // ignore: cast_nullable_to_non_nullable
as ButtonLook,blurPlaceHolders: null == blurPlaceHolders ? _self.blurPlaceHolders : blurPlaceHolders // ignore: cast_nullable_to_non_nullable
as bool,imageCacheSize: null == imageCacheSize ? _self.imageCacheSize : imageCacheSize // ignore: cast_nullable_to_non_nullable
as ImageCacheSize,imageKeepTime: null == imageKeepTime ? _self.imageKeepTime : imageKeepTime // ignore: cast_nullable_to_non_nullable
as ImageKeepTime,lowMemoryMode: null == lowMemoryMode ? _self.lowMemoryMode : lowMemoryMode // ignore: cast_nullable_to_non_nullable
as LowMemoryMode,screensaver: null == screensaver ? _self.screensaver : screensaver // ignore: cast_nullable_to_non_nullable
as ScreensaverDelay,screensaverStyle: null == screensaverStyle ? _self.screensaverStyle : screensaverStyle // ignore: cast_nullable_to_non_nullable
as ScreensaverStyle,discoverImageCache: null == discoverImageCache ? _self.discoverImageCache : discoverImageCache // ignore: cast_nullable_to_non_nullable
as ImageCachePolicy,photoImageCache: null == photoImageCache ? _self.photoImageCache : photoImageCache // ignore: cast_nullable_to_non_nullable
as ImageCachePolicy,chapterImageCache: null == chapterImageCache ? _self.chapterImageCache : chapterImageCache // ignore: cast_nullable_to_non_nullable
as ImageCachePolicy,blurUpcomingEpisodes: null == blurUpcomingEpisodes ? _self.blurUpcomingEpisodes : blurUpcomingEpisodes // ignore: cast_nullable_to_non_nullable
as bool,showMissingSpecials: null == showMissingSpecials ? _self.showMissingSpecials : showMissingSpecials // ignore: cast_nullable_to_non_nullable
as bool,selectedLocale: freezed == selectedLocale ? _self.selectedLocale : selectedLocale // ignore: cast_nullable_to_non_nullable
as Locale?,enableMediaKeys: null == enableMediaKeys ? _self.enableMediaKeys : enableMediaKeys // ignore: cast_nullable_to_non_nullable
as bool,posterSize: null == posterSize ? _self.posterSize : posterSize // ignore: cast_nullable_to_non_nullable
as double,gridPosterSize: freezed == gridPosterSize ? _self.gridPosterSize : gridPosterSize // ignore: cast_nullable_to_non_nullable
as double?,pinchPosterZoom: null == pinchPosterZoom ? _self.pinchPosterZoom : pinchPosterZoom // ignore: cast_nullable_to_non_nullable
as bool,episodeViewType: null == episodeViewType ? _self.episodeViewType : episodeViewType // ignore: cast_nullable_to_non_nullable
as EpisodeDetailsViewType,libraryViewType: null == libraryViewType ? _self.libraryViewType : libraryViewType // ignore: cast_nullable_to_non_nullable
as LibraryViewTypes,mouseDragSupport: null == mouseDragSupport ? _self.mouseDragSupport : mouseDragSupport // ignore: cast_nullable_to_non_nullable
as bool,requireWifi: null == requireWifi ? _self.requireWifi : requireWifi // ignore: cast_nullable_to_non_nullable
as bool,askDownloadQuality: null == askDownloadQuality ? _self.askDownloadQuality : askDownloadQuality // ignore: cast_nullable_to_non_nullable
as bool,expandSideBar: null == expandSideBar ? _self.expandSideBar : expandSideBar // ignore: cast_nullable_to_non_nullable
as bool,showAllCollectionTypes: null == showAllCollectionTypes ? _self.showAllCollectionTypes : showAllCollectionTypes // ignore: cast_nullable_to_non_nullable
as bool,maxConcurrentDownloads: null == maxConcurrentDownloads ? _self.maxConcurrentDownloads : maxConcurrentDownloads // ignore: cast_nullable_to_non_nullable
as int,schemeVariant: null == schemeVariant ? _self.schemeVariant : schemeVariant // ignore: cast_nullable_to_non_nullable
as DynamicSchemeVariant,backgroundImage: null == backgroundImage ? _self.backgroundImage : backgroundImage // ignore: cast_nullable_to_non_nullable
as BackgroundType,enableBlurEffects: null == enableBlurEffects ? _self.enableBlurEffects : enableBlurEffects // ignore: cast_nullable_to_non_nullable
as bool,checkForUpdates: null == checkForUpdates ? _self.checkForUpdates : checkForUpdates // ignore: cast_nullable_to_non_nullable
as bool,useSystemIME: null == useSystemIME ? _self.useSystemIME : useSystemIME // ignore: cast_nullable_to_non_nullable
as bool,keyboardLayout: null == keyboardLayout ? _self.keyboardLayout : keyboardLayout // ignore: cast_nullable_to_non_nullable
as KeyboardLayoutStyle,keyboardWithArrowKeys: null == keyboardWithArrowKeys ? _self.keyboardWithArrowKeys : keyboardWithArrowKeys // ignore: cast_nullable_to_non_nullable
as bool,forceLeanBackMode: null == forceLeanBackMode ? _self.forceLeanBackMode : forceLeanBackMode // ignore: cast_nullable_to_non_nullable
as bool,lastViewedUpdate: freezed == lastViewedUpdate ? _self.lastViewedUpdate : lastViewedUpdate // ignore: cast_nullable_to_non_nullable
as String?,castServerUrl: freezed == castServerUrl ? _self.castServerUrl : castServerUrl // ignore: cast_nullable_to_non_nullable
as String?,castOriginalFiles: null == castOriginalFiles ? _self.castOriginalFiles : castOriginalFiles // ignore: cast_nullable_to_non_nullable
as bool,castSubtitles: null == castSubtitles ? _self.castSubtitles : castSubtitles // ignore: cast_nullable_to_non_nullable
as CastSubtitleChoice,castStyledSubtitles: null == castStyledSubtitles ? _self.castStyledSubtitles : castStyledSubtitles // ignore: cast_nullable_to_non_nullable
as bool,castFormats: null == castFormats ? _self._castFormats : castFormats // ignore: cast_nullable_to_non_nullable
as Map<String, Map<String, String>>,castFormatTests: null == castFormatTests ? _self._castFormatTests : castFormatTests // ignore: cast_nullable_to_non_nullable
as Map<String, Map<String, String>>,castLearned: null == castLearned ? _self._castLearned : castLearned // ignore: cast_nullable_to_non_nullable
as Map<String, Map<String, String>>,castFeedTold: null == castFeedTold ? _self._castFeedTold : castFeedTold // ignore: cast_nullable_to_non_nullable
as Set<String>,castNoWay: null == castNoWay ? _self._castNoWay : castNoWay // ignore: cast_nullable_to_non_nullable
as Map<String, DateTime>,playerFormats: null == playerFormats ? _self._playerFormats : playerFormats // ignore: cast_nullable_to_non_nullable
as Map<String, Map<String, String>>,playerFormatTests: null == playerFormatTests ? _self._playerFormatTests : playerFormatTests // ignore: cast_nullable_to_non_nullable
as Map<String, Map<String, String>>,omdbApiKey: freezed == omdbApiKey ? _self.omdbApiKey : omdbApiKey // ignore: cast_nullable_to_non_nullable
as String?,libraryPageSize: freezed == libraryPageSize ? _self.libraryPageSize : libraryPageSize // ignore: cast_nullable_to_non_nullable
as int?,shortcuts: null == shortcuts ? _self._shortcuts : shortcuts // ignore: cast_nullable_to_non_nullable
as Map<GlobalHotKeys, KeyCombination>,episodeFavoritePrefersShow: null == episodeFavoritePrefersShow ? _self._episodeFavoritePrefersShow : episodeFavoritePrefersShow // ignore: cast_nullable_to_non_nullable
as Map<String, bool>,hiddenBackdropTags: null == hiddenBackdropTags ? _self._hiddenBackdropTags : hiddenBackdropTags // ignore: cast_nullable_to_non_nullable
as Set<String>,sideBarHiddenLibraries: null == sideBarHiddenLibraries ? _self._sideBarHiddenLibraries : sideBarHiddenLibraries // ignore: cast_nullable_to_non_nullable
as Set<String>,
  ));
}

/// Create a copy of ClientSettingsModel
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$TranscodeDownloadModelCopyWith<$Res> get transcodeDownloadModel {
  
  return $TranscodeDownloadModelCopyWith<$Res>(_self.transcodeDownloadModel, (value) {
    return _then(_self.copyWith(transcodeDownloadModel: value));
  });
}
}

// dart format on
