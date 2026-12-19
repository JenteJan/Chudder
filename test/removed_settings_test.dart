// Settings that were taken out still read: what a device stored before, or a
// profile another device synced, loads as the fixed behaviour that took their
// place instead of failing the whole section. Those that came back (buffer
// size, library page size, the image cache per kind, mouse drag) read their
// old stored values again.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/button_look_type.dart';
import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/models/settings/home_settings_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/util/custom_cache_manager.dart';

void main() {
  test('Glass is the default and saved button looks survive a reload', () {
    final settings = ClientSettingsModel.defaultModel();
    expect(settings.buttonLook, ButtonLook.glass);
    final json = <String, dynamic>{'transcodeDownloadModel': settings.transcodeDownloadModel.toJson()};
    expect(ClientSettingsModel.fromJson(json).buttonLook, ButtonLook.glass);
    for (final look in ButtonLook.values) {
      expect(ClientSettingsModel.fromJson({...json, 'buttonLook': look.name}).buttonLook, look);
    }
  });

  test('a stored MDK player reads as the platform default, with the rest kept', () {
    final settings = VideoPlayerSettingsModel.fromJson({
      'playerOptions': 'libMDK',
      'enableAdvancedVideoOptions': true,
      'enableSpeedBoost': true,
    });
    expect(settings.playerOptions, isNull);
    expect(settings.wantedPlayer, PlayerOptions.platformDefaults);
    expect(settings.enableSpeedBoost, isTrue);
    expect(settings.toJson().keys, isNot(contains('enableAdvancedVideoOptions')));
  });

  test('a stored buffer size reads again, and is 32 MB when there is none', () {
    expect(VideoPlayerSettingsModel.fromJson({'bufferSize': 128}).bufferSize, 128);
    expect(VideoPlayerSettingsModel.fromJson({}).bufferSize, 32);
  });

  test('the page size, the image cache per kind and mouse drag read again', () {
    final settings = ClientSettingsModel.fromJson({
      'transcodeDownloadModel': ClientSettingsModel.defaultModel().transcodeDownloadModel.toJson(),
      'discoverImageCache': 'session',
      'photoImageCache': 'keep',
      'chapterImageCache': 'day',
      'libraryPageSize': 0,
      'mouseDragSupport': true,
      'posterSize': 1.2,
    });
    expect(settings.libraryPageSize, 0, reason: '0 is no paging');
    expect(settings.imageCachePolicies, {
      ImageKind.library: ImageCachePolicy.keep,
      ImageKind.discover: ImageCachePolicy.session,
      ImageKind.photos: ImageCachePolicy.keep,
      ImageKind.chapters: ImageCachePolicy.day,
    });
    expect(settings.mouseDragSupport, isTrue);
    expect(settings.posterSize, 1.2);
  });

  test('the settings that stayed gone are read past', () {
    final settings = ClientSettingsModel.fromJson({
      'transcodeDownloadModel': ClientSettingsModel.defaultModel().transcodeDownloadModel.toJson(),
      'useTVExpandedLayout': true,
      'usePosterForLibrary': true,
      'position': {'x': 120.0, 'y': 80.0},
      'posterSize': 1.2,
    });
    expect(settings.posterSize, 1.2);
    final json = settings.toJson();
    for (final gone in ['useTVExpandedLayout', 'usePosterForLibrary', 'position']) {
      expect(json.keys, isNot(contains(gone)));
    }
  });

  test('the layout sizes and modes are read past', () {
    final settings = HomeSettingsModel.fromJson({
      'screenLayouts': ['single'],
      'layoutStates': ['phone'],
      'homeBanner': 'carousel',
    });
    expect(settings.homeBanner, HomeBanner.carousel);
  });
}
