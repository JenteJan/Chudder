// The one table of what is whose: a device's own settings never leave it,
// whether by sync or by export, and what means nothing on a television is
// neither sent nor taken there, and held at its fixed value.

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/util/settings_sync/sync_model.dart';
import 'package:chudder/util/settings_transfer.dart';

void main() {
  tearDown(() => leanBackMode = false);

  test('the per-device fields are the ones the approved list names', () {
    expect(
      SettingFields.stayingHere(SettingsSection.player),
      containsAll([
        'hardwareAccel',
        'allowSoftwareDecoding',
        'useLibass',
        'debanding',
        'enableTunneling',
        'audioPassthrough',
        'passthroughFormats',
        'surroundVolume',
        'nightMode',
        'dialogueBoost',
        'audioDelays',
        'matchRefreshRate',
        'enableCrossfade',
        'crossfadeDurationMs',
        'volumeLimit',
        'hdrVideo',
        'hdrBrightness',
        'enablePictureInPicture',
        'playVideoInBackground',
        'allowedOrientations',
        'ambientBlur',
        'maxHomeBitrate',
        'maxInternetBitrate',
      ]),
    );
    expect(
      SettingFields.stayingHere(SettingsSection.app),
      containsAll([
        'requireWifi',
        'imageCacheSize',
        'blurPlaceHolders',
        'enableBlurEffects',
        'backgroundImage',
        'dynamicPosterColors',
        'castServerUrl',
        'castLearned',
        'castFeedTold',
        'castNoWay',
        'playerFormats',
        'playerFormatTests',
        'useSystemIME',
      ]),
    );
    expect(SettingFields.stayingHere(SettingsSection.books), {'screenBrightness'});
    // What goes with the kind of screen is shared by devices of one kind.
    expect(SettingFields.perKindIn(SettingsSection.subtitles), {'fontSize', 'verticalOffset'});
    expect(
      SettingFields.perKindIn(SettingsSection.app),
      containsAll(['posterSize', 'gridPosterSize', 'libraryViewType', 'episodeViewType', 'screensaver']),
    );
    // Taste travels.
    expect(SettingFields.stayingHere(SettingsSection.player), isNot(contains('enableSpeedBoost')));
    expect(SettingFields.stayingHere(SettingsSection.app), isNot(contains('themeMode')));
    // What is known of the living room's Chromecast is so from every phone.
    expect(SettingFields.stayingHere(SettingsSection.app), isNot(contains('castFormats')));
    expect(SettingFields.stayingHere(SettingsSection.app), isNot(contains('castFormatTests')));
    expect(SettingFields.stayingHere(SettingsSection.app), isNot(contains('castSubtitles')));
    expect(SettingFields.stayingHere(SettingsSection.app), isNot(contains('castStyledSubtitles')));
  });

  test('SyncPlay\'s clock trim is not exported, its other settings are', () async {
    expect(syncedSettingSections, contains(SettingsSection.syncPlay));

    SharedPreferences.setMockInitialValues({
      'syncPlaySettings': jsonEncode({'timeOffsetMs': 120, 'pauseOnDisconnect': true}),
      'videoPlayerSettings': jsonEncode({'hardwareAccel': false, 'enableSpeedBoost': true}),
    });
    final preferences = await SharedPreferences.getInstance();
    final bundle = SettingsBundle.collect(preferences, device: 'test');
    expect(bundle.sections[SettingsSection.syncPlay], {'pauseOnDisconnect': true});
    expect(bundle.sections[SettingsSection.player], {'enableSpeedBoost': true});
  });

  test('an import keeps this device\'s own fields and its SyncPlay trim', () async {
    SharedPreferences.setMockInitialValues({
      'syncPlaySettings': jsonEncode({'timeOffsetMs': 120}),
      'videoPlayerSettings': jsonEncode({'hardwareAccel': false, 'maxHomeBitrate': 'original'}),
    });
    final preferences = await SharedPreferences.getInstance();
    final incoming = SettingsBundle(
      exportedAt: DateTime(2026),
      device: 'other',
      sections: {
        SettingsSection.syncPlay: {'timeOffsetMs': -500, 'pauseOnDisconnect': true},
        SettingsSection.player: {'hardwareAccel': true, 'enableSpeedBoost': true},
      },
    );
    await incoming.writeTo(preferences, {SettingsSection.syncPlay, SettingsSection.player});
    expect(jsonDecode(preferences.getString('syncPlaySettings')!), {'timeOffsetMs': 120, 'pauseOnDisconnect': true});
    expect(jsonDecode(preferences.getString('videoPlayerSettings')!), {
      'enableSpeedBoost': true,
      'hardwareAccel': false,
      'maxHomeBitrate': 'original',
    });
  });

  test('on a television, what means nothing there stays there and is held fixed', () {
    expect(SettingFields.stayingHere(SettingsSection.player), isNot(contains('enableSpeedBoost')));
    leanBackMode = true;
    expect(SettingFields.speedBoost.appliesHere, isFalse);
    expect(
      SettingFields.stayingHere(SettingsSection.player),
      containsAll(['enableSpeedBoost', 'hotKeys', 'cameraArea']),
    );
    expect(SettingFields.stayingHere(SettingsSection.app), containsAll(['shortcuts', 'askDownloadQuality']));

    final held = SettingFields.withFixedValues(SettingsSection.player, {
      'enableSpeedBoost': true,
      'cameraArea': true,
      'allowedOrientations': ['portraitUp'],
      'hardwareAccel': false,
    });
    final settings = VideoPlayerSettingsModel.fromJson(held);
    expect(settings.enableSpeedBoost, isFalse);
    expect(settings.cameraArea, isFalse);
    expect(settings.allowedOrientations, isNull);
    expect(settings.hardwareAccel, isFalse);
  });

  test('Wi-Fi only is for a phone or a tablet, whose downloader looks at it', () {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(SettingFields.requireWifi.appliesHere, isFalse);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(SettingFields.requireWifi.appliesHere, isTrue);
  });

  test('off a television nothing is held', () {
    final json = {'enableSpeedBoost': true, 'cameraArea': true};
    expect(SettingFields.withFixedValues(SettingsSection.player, json), json);
  });

  test('the settings that came back are this device\'s: buffer, page size, cache per kind, mouse drag', () {
    expect(SettingFields.stayingHere(SettingsSection.player), contains('bufferSize'));
    expect(
      SettingFields.stayingHere(SettingsSection.app),
      containsAll([
        'libraryPageSize',
        'discoverImageCache',
        'photoImageCache',
        'chapterImageCache',
        'mouseDragSupport',
      ]),
    );
  });

  test('on a television: no poster zoom, cast address, floating window, picture-in-picture, downloads, links or file pickers', () {
    expect([DeviceCan.download, DeviceCan.openLinks, DeviceCan.cast, DeviceCan.pickFiles], everyElement(isTrue));
    expect(SettingFields.posterZoom.appliesHere, isTrue);
    leanBackMode = true;
    for (final field in [
      SettingFields.posterZoom,
      SettingFields.castServerUrl,
      SettingFields.minimizedVideoAsWindow,
      SettingFields.mouseDrag,
      // Google TV has no picture-in-picture to go into.
      SettingFields.pictureInPicture,
    ]) {
      expect(field.appliesHere, isFalse, reason: field.key);
    }
    expect([DeviceCan.download, DeviceCan.openLinks, DeviceCan.cast, DeviceCan.pickFiles], everyElement(isFalse));
    expect(SettingFields.stayingHere(SettingsSection.player), contains('minimizedVideoAsWindow'));
  });

  test('mouse drag is a computer\'s', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(SettingFields.mouseDrag.appliesHere, isFalse);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(SettingFields.mouseDrag.appliesHere, isTrue);
    debugDefaultTargetPlatformOverride = null;
  });

  test('ReplayGain and hardware decoding apply wherever mpv plays: all but the web', () {
    expect(SettingFields.replayGain.appliesHere, isTrue);
    expect(SettingFields.replayGainLevel.appliesHere, isTrue);
    expect(SettingFields.hardwareDecoding.appliesHere, isTrue);
  });
}
