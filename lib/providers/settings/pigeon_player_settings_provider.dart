import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/items/media_segments_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/models/playback/picture_size.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/src/player_settings_helper.g.dart' as pigeon;
import 'package:chudder/util/settings_fields.dart';

Size? _screenSize() => WidgetsBinding.instance.platformDispatcher.views.firstOrNull?.physicalSize;

final pigeonPlayerSettingsSyncProvider = Provider<void>((ref) {
  void sendSettings() {
    final userData = ref.read(userProvider);
    final color = ref.read(
      clientSettingsProvider.select(
        (value) => value.themeColor?.color.toARGB32(),
      ),
    );

    final value = ref.read(videoPlayerSettingsProvider);

    if (!kIsWeb && Platform.isAndroid) {
      pigeon.PlayerSettingsPigeon().sendPlayerSettings(
        pigeon.PlayerSettings(
          enableTunneling: value.enableTunneling,
          // Only a television's screen is switched (see DisplayModeMatch).
          matchRefreshRate: value.matchRefreshRate && SettingFields.matchRefreshRate.appliesHere,
          screensaver: switch (value.screensaver) {
            Screensaver.disabled => pigeon.Screensaver.disabled,
            Screensaver.dvd => pigeon.Screensaver.dvd,
            Screensaver.logo => pigeon.Screensaver.logo,
            Screensaver.time => pigeon.Screensaver.time,
            Screensaver.black => pigeon.Screensaver.black,
          },
          skipTypes: value.segmentSkipSettings.map(
            (key, value) => MapEntry(
              switch (key) {
                MediaSegmentType.unknown => pigeon.SegmentType.intro,
                MediaSegmentType.commercial => pigeon.SegmentType.commercial,
                MediaSegmentType.preview => pigeon.SegmentType.preview,
                MediaSegmentType.recap => pigeon.SegmentType.recap,
                MediaSegmentType.outro => pigeon.SegmentType.outro,
                MediaSegmentType.intro => pigeon.SegmentType.intro,
              },
              switch (value) {
                SegmentSkip.none => pigeon.SegmentSkip.none,
                SegmentSkip.askToSkip => pigeon.SegmentSkip.ask,
                SegmentSkip.skipOnce => pigeon.SegmentSkip.skipOnce,
                SegmentSkip.skip => pigeon.SegmentSkip.skip,
              },
            ),
          ),
          themeColor: color,
          autoNextType: switch (value.nextVideoType) {
            AutoNextType.off => pigeon.AutoNextType.off,
            AutoNextType.static => pigeon.AutoNextType.static,
            AutoNextType.smart => pigeon.AutoNextType.smart,
          },
          skipBackward: (userData?.userSettings?.skipBackDuration ?? const Duration(seconds: 15)).inMilliseconds,
          skipForward: (userData?.userSettings?.skipForwardDuration ?? const Duration(seconds: 30)).inMilliseconds,
          cameraArea: value.usesCameraArea,
          // Decided here, for the film playing: the native player only lays
          // it out.
          videoFit: switch (PictureChoice(value.wantedPictureSize)
              .fitFor(serverPictureSize(ref.read(playBackModel)?.mediaStreams), _screenSize())) {
            BoxFit.fill => pigeon.VideoPlayerFit.fill,
            BoxFit.cover => pigeon.VideoPlayerFit.cover,
            _ => pigeon.VideoPlayerFit.contain,
          },
          acceptedOrientations: (value.allowedOrientations?.toList() ?? DeviceOrientation.values)
              .map(
                (e) => switch (e) {
                  DeviceOrientation.portraitUp => pigeon.PlayerOrientations.portraitUp,
                  DeviceOrientation.portraitDown => pigeon.PlayerOrientations.portraitDown,
                  DeviceOrientation.landscapeLeft => pigeon.PlayerOrientations.landScapeLeft,
                  DeviceOrientation.landscapeRight => pigeon.PlayerOrientations.landScapeRight,
                },
              )
              .toList(),
        ),
      );
    }
  }

  ref.listen(userProvider, (_, _) => sendSettings());
  ref.listen(clientSettingsProvider, (_, _) => sendSettings());
  ref.listen(videoPlayerSettingsProvider, (_, _) => sendSettings());
  // Another film can be of another shape, which decides the automatic size.
  ref.listen(playBackModel.select((value) => serverPictureSize(value?.mediaStreams)), (_, _) {
    if (ref.read(videoPlayerSettingsProvider).wantedPictureSize == PictureSize.automatic) sendSettings();
  });

  sendSettings();
});
