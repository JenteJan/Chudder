import 'package:flutter/foundation.dart';

import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/util/settings_transfer.dart';
import 'package:chudder/wrappers/players/display_hdr.dart';

/// Whose a stored setting is.
enum SettingScope {
  /// The person's taste: it travels with a settings profile and an export.
  shared,

  /// This device's own: what its screen, its hardware, its network or the
  /// room it stands in make right. Never synced, never exported, and kept as
  /// it is here when settings come in from another device.
  device,

  /// Shared with the profile's other devices of the same kind - phones with
  /// phones, televisions with televisions - and each kind keeps its own: how
  /// a picture fills a television is no answer for a phone.
  deviceKind,
}

/// The value a setting is held at where it means nothing. A wrapper, so a
/// field can be held at null (an orientation lock that is no lock).
class FixedValue {
  const FixedValue(this.json);

  /// As it is stored: the JSON the model reads.
  final Object? json;
}

/// One stored setting: the key it has in its [section]'s stored JSON, whose
/// it is, and where it means something.
class SettingField {
  const SettingField(this.section, this.key, {this.scope = SettingScope.shared, this.appliesWhere, this.fixed});

  final SettingsSection section;
  final String key;
  final SettingScope scope;

  /// Where the setting means something; everywhere when null. Elsewhere its
  /// row is hidden, the device neither sends nor takes it, and it is held at
  /// [fixed] when there is one.
  final bool Function()? appliesWhere;

  final FixedValue? fixed;

  bool get appliesHere => appliesWhere?.call() ?? true;

  /// Whether this device keeps the value to itself: its own setting, or one
  /// that means nothing here. A television that sent its "no speed boost"
  /// would switch it off on the phone that follows the same profile.
  bool get staysHere => scope == SettingScope.device || !appliesHere;

  /// Travels under this device's kind only (see [SettingScope.deviceKind]).
  bool get perKind => scope == SettingScope.deviceKind && appliesHere;
}

bool _notTelevision() => !leanBackMode;

/// Where the device's decoders can be asked (see DecoderCapabilities).
bool _decodersKnown() =>
    !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.windows);

/// A phone or a tablet: the screen turns, the app is left for others.
bool _handheld() =>
    !kIsWeb &&
    !leanBackMode &&
    (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

bool _androidTelevision() => !kIsWeb && leanBackMode && defaultTargetPlatform == TargetPlatform.android;

bool _notWeb() => !kIsWeb;

/// The Windows app: where mpv draws through Direct3D 11 and its user
/// shaders were measured (see mpvScalingOptions).
bool _windowsApp() => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

/// Where mpv draws with gpu-next (see VideoOutputPlan): the Windows texture
/// and the Mac's video layer.
bool _gpuNextDraws() =>
    !kIsWeb && (defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.macOS);

/// Where the platform may have an HDR switch at all (see HdrPlatform).
bool _hdrSwitchable() => DisplayHdr.mayOffer;

/// The app on a computer, a television box running it (`--htpc`) included:
/// where mpv can be pointed at one sound device or another.
bool _desktopApp() =>
    !kIsWeb &&
    switch (defaultTargetPlatform) {
      TargetPlatform.windows || TargetPlatform.linux || TargetPlatform.macOS => true,
      _ => false,
    };

/// Where a controller or a remote can steer the app: a television, a
/// computer, an Android phone or tablet with a pad. Not an iPhone or a
/// browser, where Flutter hears none.
bool _padCanSteer() =>
    !kIsWeb &&
    switch (defaultTargetPlatform) {
      TargetPlatform.android || TargetPlatform.windows || TargetPlatform.linux || TargetPlatform.macOS => true,
      _ => false,
    };

/// Where a card's preview can start: on a pointer's hover or a remote's
/// focus. A phone or tablet has only a finger, which opens the card instead,
/// and the browser has no player for it.
bool _previewsPlay() => !kIsWeb && !_handheld();

/// A computer, or a browser: where a mouse is the pointer.
bool _desktopOrWeb() =>
    !leanBackMode &&
    (kIsWeb ||
        switch (defaultTargetPlatform) {
          TargetPlatform.windows || TargetPlatform.linux || TargetPlatform.macOS => true,
          _ => false,
        });

/// DLNA casting from here: from any app but the web one, and not from a
/// television, which is the screen things are cast to.
bool _dlnaFromHere() => !kIsWeb && !leanBackMode;

/// What this device can do that is not a setting: the menu items, buttons
/// and screens that offer it ask here, as a settings row asks its
/// [SettingField.appliesHere].
abstract final class DeviceCan {
  /// Download things to take along: a television stays put.
  static bool get download => _notTelevision();

  /// Open a page in a browser: a television has none worth sending anyone
  /// to. Its ratings stay; they are just not links.
  static bool get openLinks => _notTelevision();

  /// Cast to another screen: a television is the screen.
  static bool get cast => _notTelevision();

  /// Come to the front for a film sent to it: an Android television.
  static bool get comeToFront => !kIsWeb && leanBackMode && defaultTargetPlatform == TargetPlatform.android;

  /// Choose a file: a television has no file browser to choose with.
  static bool get pickFiles => _notTelevision();

  /// Hand a file to another app: Linux has no such thing to hand it to.
  static bool get shareFiles => kIsWeb || defaultTargetPlatform != TargetPlatform.linux;

  /// Lock its screen while something plays: a phone or a tablet. Words that
  /// mention the lock ask here, a television or a computer has none.
  static bool get lockScreen => _handheld();
}

/// Every setting that is not simply the person's, everywhere: the one place
/// that says what settings sync, the export, the values held at load and the
/// settings pages make of it. A field that is not listed is shared and shown
/// wherever its page shows it.
abstract final class SettingFields {
  // ---- Playback and decoding: what this machine and what it is plugged
  // into can do. ----

  static const playerBackend = SettingField(SettingsSection.player, 'playerOptions', scope: SettingScope.device);
  /// mpv's sound device: a computer's own cards and headsets. A phone, a
  /// tablet or a television plays to what the system picked, and mpv lists
  /// nothing else there.
  static const audioDevice = SettingField(
    SettingsSection.player,
    'audioDevice',
    scope: SettingScope.device,
    appliesWhere: _desktopApp,
  );

  /// On a phone it is the system's media volume, which turned a desktop
  /// silent the moment a profile carried it over.
  static const volume = SettingField(SettingsSection.player, 'internalVolume', scope: SettingScope.device);
  /// The web player is the browser's, which decodes as it likes.
  static const hardwareDecoding = SettingField(
    SettingsSection.player,
    'hardwareAccel',
    scope: SettingScope.device,
    appliesWhere: _notWeb,
  );
  /// What the processor keeps up with is this machine's.
  static const softwareDecoding = SettingField(
    SettingsSection.player,
    'allowSoftwareDecoding',
    scope: SettingScope.device,
    appliesWhere: _decodersKnown,
  );
  static const libass = SettingField(SettingsSection.player, 'useLibass', scope: SettingScope.device);
  static const debanding = SettingField(SettingsSection.player, 'debanding', scope: SettingScope.device);
  /// What this machine's graphics card has time for, and only measured on
  /// Windows.
  static const upscaling = SettingField(
    SettingsSection.player,
    'upscalingQuality',
    scope: SettingScope.device,
    appliesWhere: _windowsApp,
  );
  /// Whether this machine's graphics card needs mpv's older renderer; only
  /// Windows and the Mac draw with gpu-next.
  static const compatibilityRenderer = SettingField(
    SettingsSection.player,
    'compatibilityRenderer',
    scope: SettingScope.device,
    appliesWhere: _gpuNextDraws,
  );
  static const tunneling = SettingField(SettingsSection.player, 'enableTunneling', scope: SettingScope.device);
  static const passthrough = SettingField(SettingsSection.player, 'audioPassthrough', scope: SettingScope.device);
  static const passthroughFormats = SettingField(
    SettingsSection.player,
    'passthroughFormats',
    scope: SettingScope.device,
  );
  static const surroundVolume = SettingField(SettingsSection.player, 'surroundVolume', scope: SettingScope.device);
  /// Night mode and dialogue boost: what suits the room and the speakers.
  static const nightMode = SettingField(SettingsSection.player, 'nightMode', scope: SettingScope.device);
  static const dialogueBoost = SettingField(SettingsSection.player, 'dialogueBoost', scope: SettingScope.device);

  /// The lag of this device's own outputs.
  static const audioDelays = SettingField(SettingsSection.player, 'audioDelays', scope: SettingScope.device);

  /// A matter of taste, and mpv's (the web player has no gain).
  static const matchFilmLoudness = SettingField(SettingsSection.player, 'matchFilmLoudness', appliesWhere: _notWeb);
  static const matchRefreshRate = SettingField(
    SettingsSection.player,
    'matchRefreshRate',
    scope: SettingScope.device,
    appliesWhere: _androidTelevision,
  );
  static const crossfade = SettingField(SettingsSection.player, 'enableCrossfade', scope: SettingScope.device);
  static const crossfadeDuration = SettingField(
    SettingsSection.player,
    'crossfadeDurationMs',
    scope: SettingScope.device,
  );
  static const volumeLimit = SettingField(SettingsSection.player, 'volumeLimit', scope: SettingScope.device);
  /// Whether this machine's display shows HDR films in HDR, and how bright.
  /// Where the platform may have an HDR switch at all (DisplayHdr.mayOffer).
  static const hdrVideo = SettingField(
    SettingsSection.player,
    'hdrVideo',
    scope: SettingScope.device,
    appliesWhere: _hdrSwitchable,
  );
  static const hdrBrightness = SettingField(SettingsSection.player, 'hdrBrightness', scope: SettingScope.device);

  /// mpv's buffer: what the machine has memory for.
  /// The browser keeps its own on the web.
  static const bufferSize = SettingField(
    SettingsSection.player,
    'bufferSize',
    scope: SettingScope.device,
    appliesWhere: _notWeb,
  );

  /// mpv sets the gain; the browser that plays on the web has no such thing.
  static const replayGain = SettingField(SettingsSection.player, 'enableReplayGain', appliesWhere: _notWeb);
  static const replayGainLevel = SettingField(
    SettingsSection.player,
    'replayGainVolumeLevel',
    appliesWhere: _notWeb,
  );

  /// What the connection at home and away carries is this device's.
  static const homeQuality = SettingField(SettingsSection.player, 'maxHomeBitrate', scope: SettingScope.device);
  static const internetQuality = SettingField(SettingsSection.player, 'maxInternetBitrate', scope: SettingScope.device);
  static const adaptiveQuality = SettingField(SettingsSection.player, 'adaptiveQuality', scope: SettingScope.device);

  // ---- Phones. ----

  // Not on a television: Google TV has no picture-in-picture to go into, and
  // the row offered one there.
  static const pictureInPicture = SettingField(
    SettingsSection.player,
    'enablePictureInPicture',
    scope: SettingScope.device,
    appliesWhere: _notTelevision,
  );
  static const backgroundPlayback = SettingField(
    SettingsSection.player,
    'playVideoInBackground',
    scope: SettingScope.device,
  );
  static const orientation = SettingField(
    SettingsSection.player,
    'allowedOrientations',
    scope: SettingScope.device,
    appliesWhere: _handheld,
    fixed: FixedValue(null),
  );

  /// The downloader looks at it on a phone or a tablet only.
  static const requireWifi = SettingField(
    SettingsSection.app,
    'requireWifi',
    scope: SettingScope.device,
    appliesWhere: _handheld,
  );

  // ---- What the screen is like. ----

  /// Both poster sizes go with the kind of screen: a second phone starts with
  /// the first one's, a television keeps its own.
  static const posterSize = SettingField(SettingsSection.app, 'posterSize', scope: SettingScope.deviceKind);
  static const gridPosterSize = SettingField(SettingsSection.app, 'gridPosterSize', scope: SettingScope.deviceKind);

  /// Pinching or a slider; a remote does neither.
  static const posterZoom = SettingField(
    SettingsSection.app,
    'pinchPosterZoom',
    scope: SettingScope.deviceKind,
    appliesWhere: _notTelevision,
  );
  /// Row or list on a show's page: a phone's list is no answer for a
  /// television's row, and each kind keeps its own.
  static const episodeView = SettingField(SettingsSection.app, 'episodeViewType', scope: SettingScope.deviceKind);

  /// Grid, list or masonry in a library, shared as the episodes' view is.
  static const libraryView = SettingField(SettingsSection.app, 'libraryViewType', scope: SettingScope.deviceKind);

  /// A taste, not a screen's: it travels with the profile.
  static const missingSpecials = SettingField(SettingsSection.app, 'showMissingSpecials');
  static const imageCacheSize = SettingField(SettingsSection.app, 'imageCacheSize', scope: SettingScope.device);

  /// How long each kind of picture stays is a question of this device's
  /// disk, as the cache's size is.
  static const discoverImageCache = SettingField(
    SettingsSection.app,
    'discoverImageCache',
    scope: SettingScope.device,
  );
  static const photoImageCache = SettingField(SettingsSection.app, 'photoImageCache', scope: SettingScope.device);
  static const chapterImageCache = SettingField(SettingsSection.app, 'chapterImageCache', scope: SettingScope.device);

  /// Posters a library loads at a time: what a page costs is this device's
  /// memory and connection - all at once suits a desk, not a television box.
  static const libraryPageSize = SettingField(SettingsSection.app, 'libraryPageSize', scope: SettingScope.device);

  /// Dragging the page with a mouse: a computer's or a browser's, and a
  /// matter of the mouse on this desk.
  static const mouseDrag = SettingField(
    SettingsSection.app,
    'mouseDragSupport',
    scope: SettingScope.device,
    appliesWhere: _desktopOrWeb,
  );
  static const ambientBlur = SettingField(SettingsSection.player, 'ambientBlur', scope: SettingScope.device);

  /// A television starts without these for its weak chip; a desktop's
  /// profile turned them back on there.
  static const blurPlaceholders = SettingField(SettingsSection.app, 'blurPlaceHolders', scope: SettingScope.device);
  static const blurEffects = SettingField(SettingsSection.app, 'enableBlurEffects', scope: SettingScope.device);
  static const backgroundPosters = SettingField(SettingsSection.app, 'backgroundImage', scope: SettingScope.device);
  static const posterColors = SettingField(SettingsSection.app, 'dynamicPosterColors', scope: SettingScope.device);

  /// Subtitles are read from the sofa or from the desk: their size and
  /// height go with the kind of screen.
  static const subtitleSize = SettingField(SettingsSection.subtitles, 'fontSize', scope: SettingScope.deviceKind);
  static const subtitlePosition = SettingField(
    SettingsSection.subtitles,
    'verticalOffset',
    scope: SettingScope.deviceKind,
  );

  /// How bright a book's page is suits this screen and the light around it.
  static const bookBrightness = SettingField(SettingsSection.books, 'screenBrightness', scope: SettingScope.device);

  /// SyncPlay's clock correction makes up for this device's own lag behind
  /// the group. The section's other settings are a taste and travel.
  static const syncPlayTrim = SettingField(SettingsSection.syncPlay, 'timeOffsetMs', scope: SettingScope.device);

  // ---- Where this device is, and what it is. ----

  static const downloadFolder = SettingField(SettingsSection.app, 'syncPath', scope: SettingScope.device);
  static const windowSize = SettingField(SettingsSection.app, 'size', scope: SettingScope.device);
  static const lastViewedUpdate = SettingField(SettingsSection.app, 'lastViewedUpdate', scope: SettingScope.device);
  static const forceLeanBack = SettingField(SettingsSection.app, 'forceLeanBackMode', scope: SettingScope.device);

  /// A secret: it stays where it was typed.
  static const omdbApiKey = SettingField(SettingsSection.app, 'omdbApiKey', scope: SettingScope.device);
  static const lowMemoryMode = SettingField(SettingsSection.app, 'lowMemoryMode', scope: SettingScope.device);

  /// A television's wait is not a desk's.
  static const screensaver = SettingField(SettingsSection.app, 'screensaver', scope: SettingScope.deviceKind);

  /// A browser's Cast only runs Jellyfin's receiver, and a television casts
  /// nowhere.
  static const castOriginalFiles = SettingField(
    SettingsSection.app,
    'castOriginalFiles',
    appliesWhere: _dlnaFromHere,
  );

  static const castSubtitles = SettingField(SettingsSection.app, 'castSubtitles', appliesWhere: _dlnaFromHere);
  static const castStyledSubtitles = SettingField(
    SettingsSection.app,
    'castStyledSubtitles',
    appliesWhere: _dlnaFromHere,
  );

  /// About a device in the house, whichever phone casts to it.
  static const castFormats = SettingField(SettingsSection.app, 'castFormats', appliesWhere: _dlnaFromHere);
  static const castFormatTests = SettingField(SettingsSection.app, 'castFormatTests', appliesWhere: _dlnaFromHere);

  /// Found out again soon enough by another phone, and written while casting.
  static const castLearned = SettingField(
    SettingsSection.app,
    'castLearned',
    scope: SettingScope.device,
    appliesWhere: _dlnaFromHere,
  );

  /// What was told on this device's screen.
  static const castNoWay = SettingField(
    SettingsSection.app,
    'castNoWay',
    scope: SettingScope.device,
    appliesWhere: _dlnaFromHere,
  );
  static const castFeedTold = SettingField(
    SettingsSection.app,
    'castFeedTold',
    scope: SettingScope.device,
    appliesWhere: _dlnaFromHere,
  );

  /// This device's decoders and its screen; a browser answers for itself.
  static const playerFormats = SettingField(
    SettingsSection.app,
    'playerFormats',
    scope: SettingScope.device,
    appliesWhere: _notWeb,
  );
  static const playerFormatTests = SettingField(
    SettingsSection.app,
    'playerFormatTests',
    scope: SettingScope.device,
    appliesWhere: _notWeb,
  );

  /// An address this network reaches; only where casting starts.
  static const castServerUrl = SettingField(
    SettingsSection.app,
    'castServerUrl',
    scope: SettingScope.device,
    appliesWhere: _dlnaFromHere,
  );
  /// The app's own keyboard, where a controller or a remote can steer (see
  /// OnScreenKeyboardPolicy).
  static const systemKeyboard = SettingField(
    SettingsSection.app,
    'useSystemIME',
    scope: SettingScope.device,
    appliesWhere: _padCanSteer,
  );
  static const keyboardLayout = SettingField(
    SettingsSection.app,
    'keyboardLayout',
    scope: SettingScope.deviceKind,
    appliesWhere: _padCanSteer,
  );
  static const keyboardWithArrowKeys = SettingField(
    SettingsSection.app,
    'keyboardWithArrowKeys',
    scope: SettingScope.deviceKind,
    appliesWhere: _padCanSteer,
  );

  /// Whether other apps may play on and control this device: a choice about
  /// this screen (the living-room TV yes, a phone in a pocket maybe not),
  /// which a profile carried to another device would get wrong.
  static const remoteControl = SettingField(SettingsSection.player, 'allowRemoteControl', scope: SettingScope.device);

  // ---- Shared, but meaningless on a television. ----

  /// Held down on a touch screen or a key; a remote has neither.
  static const speedBoost = SettingField(
    SettingsSection.player,
    'enableSpeedBoost',
    appliesWhere: _notTelevision,
    fixed: FixedValue(false),
  );
  static const speedBoostRate = SettingField(SettingsSection.player, 'speedBoostRate', appliesWhere: _notTelevision);

  /// How the film sits on the screen: a phone's answer is none for a
  /// television.
  static const pictureSize = SettingField(SettingsSection.player, 'pictureSize', scope: SettingScope.deviceKind);

  /// Whether the picture may use the room around the camera: only a phone's
  /// or a tablet's screen has one.
  static const cameraArea = SettingField(
    SettingsSection.player,
    'cameraArea',
    appliesWhere: _handheld,
    fixed: FixedValue(false),
  );
  static const playerShortcuts = SettingField(SettingsSection.player, 'hotKeys', appliesWhere: _notTelevision);

  /// A small window over the app for the film while browsing: a television
  /// shows one thing at a time.
  static const minimizedVideoAsWindow = SettingField(
    SettingsSection.player,
    'minimizedVideoAsWindow',
    appliesWhere: _notTelevision,
  );
  /// Cards that play a preview on hover or focus.
  static const cardPreviews = SettingField(SettingsSection.home, 'cardPreviews', appliesWhere: _previewsPlay);
  static const appShortcuts = SettingField(SettingsSection.app, 'shortcuts', appliesWhere: _notTelevision);

  /// Downloading is for taking things along; a television stays put.
  static const downloads = SettingField(SettingsSection.app, 'askDownloadQuality', appliesWhere: _notTelevision);
  static const downloadQuality = SettingField(
    SettingsSection.app,
    'transcodeDownloadModel',
    appliesWhere: _notTelevision,
  );
  static const musicDownloadQuality = SettingField(
    SettingsSection.app,
    'transcodeMusicDownloadModel',
    appliesWhere: _notTelevision,
  );
  static const concurrentDownloads = SettingField(
    SettingsSection.app,
    'maxConcurrentDownloads',
    appliesWhere: _notTelevision,
  );

  static const all = [
    playerBackend,
    audioDevice,
    volume,
    hardwareDecoding,
    softwareDecoding,
    libass,
    debanding,
    upscaling,
    compatibilityRenderer,
    tunneling,
    passthrough,
    passthroughFormats,
    surroundVolume,
    nightMode,
    dialogueBoost,
    matchFilmLoudness,
    audioDelays,
    matchRefreshRate,
    crossfade,
    crossfadeDuration,
    volumeLimit,
    hdrVideo,
    hdrBrightness,
    bufferSize,
    replayGain,
    replayGainLevel,
    homeQuality,
    internetQuality,
    adaptiveQuality,
    pictureInPicture,
    backgroundPlayback,
    orientation,
    requireWifi,
    posterSize,
    gridPosterSize,
    posterZoom,
    episodeView,
    libraryView,
    missingSpecials,
    imageCacheSize,
    discoverImageCache,
    photoImageCache,
    chapterImageCache,
    libraryPageSize,
    mouseDrag,
    ambientBlur,
    blurPlaceholders,
    blurEffects,
    backgroundPosters,
    posterColors,
    subtitleSize,
    subtitlePosition,
    bookBrightness,
    syncPlayTrim,
    downloadFolder,
    windowSize,
    lastViewedUpdate,
    forceLeanBack,
    omdbApiKey,
    lowMemoryMode,
    screensaver,
    castServerUrl,
    castOriginalFiles,
    castSubtitles,
    castStyledSubtitles,
    castFormats,
    castFormatTests,
    castLearned,
    castFeedTold,
    castNoWay,
    playerFormats,
    playerFormatTests,
    systemKeyboard,
    keyboardLayout,
    keyboardWithArrowKeys,
    remoteControl,
    speedBoost,
    speedBoostRate,
    cameraArea,
    pictureSize,
    playerShortcuts,
    minimizedVideoAsWindow,
    appShortcuts,
    cardPreviews,
    downloads,
    downloadQuality,
    musicDownloadQuality,
    concurrentDownloads,
  ];

  /// [section]'s fields shared per kind of device, keyed as they travel.
  static Set<String> perKindIn(SettingsSection section) => {
    for (final field in all)
      if (field.section == section && field.perKind) field.key,
  };

  /// [section]'s fields that are every device's own: never in a profile.
  static Set<String> deviceScopedIn(SettingsSection section) => {
    for (final field in all)
      if (field.section == section && field.scope == SettingScope.device) field.key,
  };

  /// The keys of [section] this device keeps to itself.
  static Set<String> stayingHere(SettingsSection section) => {
    for (final field in all)
      if (field.section == section && field.staysHere) field.key,
  };

  /// [json] as stored for [section], with every field that means nothing
  /// here held at its fixed value.
  static Map<String, dynamic> withFixedValues(SettingsSection section, Map<String, dynamic> json) {
    final fixed = [
      for (final field in all)
        if (field.section == section && field.fixed != null && !field.appliesHere) field,
    ];
    if (fixed.isEmpty) return json;
    return {...json, for (final field in fixed) field.key: field.fixed!.json};
  }
}
