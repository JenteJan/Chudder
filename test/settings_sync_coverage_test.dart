// Nothing the app stores is forgotten by the settings sync. Every setting is
// either in SettingFields - this device's, or shared per kind of device, with
// the reason there - or named here as the person's, which syncs everywhere.
// Every other place that stores something says here why it stays.
//
// A test failing here after adding a setting asks one question: whose is it?

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/models/settings/home_settings_model.dart';
import 'package:chudder/models/settings/language_preferences_model.dart';
import 'package:chudder/models/settings/subtitle_settings_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/settings/book_viewer_settings_provider.dart';
import 'package:chudder/providers/settings/photo_view_settings_provider.dart';
import 'package:chudder/providers/settings/syncplay_settings_provider.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/util/settings_sync/sync_model.dart';
import 'package:chudder/util/settings_transfer.dart';

/// The person's own, the same on every device that follows the profile.
const _everywhere = <SettingsSection, Set<String>>{
  SettingsSection.app: {
    'timeOut',
    'nextUpDateCutoff',
    'updateNotificationsInterval',
    'themeMode',
    'themeColor',
    'singleColorTheme',
    'deriveColorsFromItem',
    'amoledBlack',
    'buttonLook',
    'imageKeepTime',
    'screensaverStyle',
    'blurUpcomingEpisodes',
    'selectedLocale',
    'enableMediaKeys',
    'expandSideBar',
    'showAllCollectionTypes',
    'schemeVariant',
    'checkForUpdates',
    'episodeFavoritePrefersShow',
    'hiddenBackdropTags',
    'sideBarHiddenLibraries',
  },
  SettingsSection.home: {
    'homeBanner',
    'carouselSettings',
    'nextUp',
    'continueEpisodes',
    'continueArt',
    'homeRows',
    'televisionApart',
    'televisionRows',
    'phoneBar',
    'desktopBar',
    'televisionBar',
    'libraryRows',
  },
  SettingsSection.player: {
    'nextVideoType',
    'recommendNextItem',
    'stillWatchingPrompt',
    'stillWatchingEpisodes',
    'segmentSkipSettings',
    'screensaver',
    'enableDoubleTapSeek',
    'enableEdgeGestures',
    'enablePlayPauseFade',
    'subtitleDelayStepMs',
  },
  SettingsSection.subtitles: {'fontWeight', 'color', 'outlineColor', 'outlineSize', 'backGroundColor', 'shadow'},
  // What is remembered per show travels as a memory.
  SettingsSection.languages: {'askToRemember', 'remembered', 'rules'},
  SettingsSection.syncPlay: {'pauseOnDisconnect'},
  SettingsSection.books: {'readDirection', 'initZoomState', 'cachePageZoom', 'keepPageZoom', 'disableScrollOnZoom'},
  SettingsSection.photos: {'repeat', 'mute', 'autoPlay', 'theaterMode', 'timer'},
};

/// What is kept with a login, and why it does not travel.
const _keptWithTheLogin = {
  'name': 'the server\'s',
  'id': 'the server\'s',
  'avatar': 'the server\'s',
  'lastUsed': 'when this device used it',
  'authMethod': 'the lock on this device',
  'askForAuthOnLaunch': 'the lock on this device',
  'localPin': 'the lock on this device',
  'credentials': 'a sign-in',
  'seerrCredentials': 'a sign-in',
  'bazarrCredentials': 'a sign-in',
  'latestItemsExcludes': 'the server\'s own user settings',
  'searchQueryHistory': 'what was typed on this device stays on it',
  'quickConnectState': 'the server\'s',
  'libraryFilters': 'travels as SettingsSection.savedFilters; read once, to take the old ones over',
  'updateNotificationsEnabled': 'which device notifies',
  'seerrRequestsEnabled': 'which device notifies',
  'includeHiddenViews': 'what this device notifies about',
  'incognitoMode': 'about this device, now',
  'lastKnownCanDownload': 'the server\'s, kept for a start without it',
  'userSettings': 'on the server already',
};

/// The files that store something in the preferences, and what it is.
const _writers = {
  'lib/providers/cast_provider.dart': 'the cast session this computer can rejoin',
  'lib/providers/discovery_consent_provider.dart': 'what this device\'s system was asked',
  'lib/providers/labels/labels_storage.dart': 'the labels in a browser; they have a sync of their own, LabelsRemote',
  'lib/providers/local_media_provider.dart': 'files on this device',
  'lib/providers/remembered_queue_provider.dart': 'SettingsSection.collectionQueues',
  'lib/providers/settings/language_preferences_provider.dart': 'SettingsSection.languages',
  'lib/providers/settings_sync_provider.dart': 'how this device syncs',
  'lib/providers/shared_provider.dart': 'the settings sections, the logins and the notifications seen here',
  'lib/providers/unsent_progress_provider.dart': 'what this device could not tell the server yet',
  'lib/providers/subtitles/local_subtitles_provider.dart': 'subtitle files on this device',
  'lib/providers/sync/download_hold_provider.dart': 'the downloads of this device that wait for a film',
  'lib/providers/synced_memory_list.dart': 'the lists of MemoryList',
  'lib/providers/syncplay/syncplay_session_record.dart': 'the group this device was in',
  'lib/providers/views_provider.dart': 'the server\'s libraries, kept for a start without it',
  'lib/providers/watched_languages_provider.dart': 'SettingsSection.watchedLanguages',
  'lib/util/settings_transfer.dart': 'an import',
};

void main() {
  final stored = <SettingsSection, Map<String, dynamic>>{
    SettingsSection.app: ClientSettingsModel.defaultModel().toJson(),
    SettingsSection.home: HomeSettingsModel().toJson(),
    SettingsSection.player: VideoPlayerSettingsModel().toJson(),
    SettingsSection.subtitles: const SubtitleSettingsModel().toMap(),
    SettingsSection.languages: const LanguagePreferences().toMap(),
    SettingsSection.syncPlay: SyncPlaySettingsModel().toMap(),
    SettingsSection.books: BookViewerSettingsModel().toMap(),
    SettingsSection.photos: PhotoViewSettingsModel().toMap(),
  };

  test('every section syncs: as settings, or as a memory', () {
    final memories = {
      SettingsSection.collectionQueues,
      SettingsSection.watchedLanguages,
      for (final list in MemoryList.values) list.section,
    };
    expect({...syncedSettingSections, ...memories}, SettingsSection.values.toSet());
    expect(stored.keys, unorderedEquals(syncedSettingSections));
  });

  for (final section in syncedSettingSections) {
    test('every setting of "${section.name}" is somebody\'s', () {
      final listed = {
        for (final field in SettingFields.all)
          if (field.section == section) field.key,
      };
      final shared = _everywhere[section]!;
      expect(
        stored[section]!.keys.toSet().difference({...listed, ...shared}),
        isEmpty,
        reason: 'new settings: list them in SettingFields when they are a device\'s or a kind of device\'s, or here',
      );
      expect({...listed, ...shared}.difference(stored[section]!.keys.toSet()), isEmpty, reason: 'settings long gone');
      expect(
        shared.intersection({
          for (final field in SettingFields.all)
            if (field.section == section && field.scope != SettingScope.shared) field.key,
        }),
        isEmpty,
      );
    });
  }

  test('what is kept with a login says why it does not travel', () {
    final account = AccountModel(
      name: '',
      id: '',
      avatar: '',
      lastUsed: DateTime(2026),
      credentials: CredentialsModel.createNewCredentials(),
    );
    expect(account.toJson().keys.toSet(), _keptWithTheLogin.keys.toSet());
  });

  test('every other place that stores something says what it is', () {
    final writes = RegExp(r'\.set(String|Bool|Int|Double|StringList)\(');
    final found = {
      for (final file in Directory('lib').listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart') && writes.hasMatch(file.readAsStringSync())) file.path.replaceAll(r'\', '/'),
    }..remove('lib/util/settings_sync/sync_engine.dart');
    expect(found, _writers.keys.toSet());
  });

  test('an arrangement travels beside the value, where 0.16.0 leaves it alone', () {
    final json = SyncedSection(
      value: HomeSettingsModel(homeRows: const ['genres'], desktopBar: const ['dashboard']).toJson(),
      at: DateTime.utc(2026, 12, 27),
      by: 'PC',
    ).toJson(SettingsSection.home);
    expect(json['x'], containsPair('homeRows', ['genres']));
    expect(json['x'], containsPair('desktopBar', ['dashboard']));
    expect(json['v'], isNot(contains('homeRows')));
  });
}
