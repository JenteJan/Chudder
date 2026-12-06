// Which player plays: the app's own everywhere by default, the native one
// only offered on a television.

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';

void main() {
  tearDown(() {
    leanBackMode = false;
    debugDefaultTargetPlatformOverride = null;
  });

  test('a phone that had the native player chosen gets the app\'s own', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(PlayerOptions.available, [PlayerOptions.libMPV]);
    expect(VideoPlayerSettingsModel(playerOptions: PlayerOptions.nativePlayer).wantedPlayer, PlayerOptions.libMPV);
  });

  test('a television starts on the app\'s own player and can choose the native one', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    leanBackMode = true;
    expect(VideoPlayerSettingsModel().wantedPlayer, PlayerOptions.libMPV);
    expect(PlayerOptions.available, contains(PlayerOptions.nativePlayer));
    expect(VideoPlayerSettingsModel(playerOptions: PlayerOptions.nativePlayer).wantedPlayer, PlayerOptions.nativePlayer);
  });
}
