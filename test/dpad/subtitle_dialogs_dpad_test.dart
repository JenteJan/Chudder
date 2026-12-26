
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/settings/subtitle_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_file_actions.dart';
import 'package:chudder/screens/subtitles/subtitle_finder.dart';
import 'package:chudder/screens/subtitles/subtitle_track_actions.dart';
import 'package:chudder/screens/video_player/components/subtitle_fixes.dart';
import 'package:chudder/screens/video_player/components/video_subtitle_controls.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

/// A removal the server allows and Bazarr can also block.
class _Actions extends SubtitleFileActions {
  _Actions(super.ref);

  @override
  Future<SubtitleRemoval> plan({
    required String itemId,
    String? mediaSourceId,
    required int index,
    String? path,
  }) async =>
      SubtitleRemoval(itemId: itemId, index: index, path: path, jellyfinCanDelete: true);
}

Future<List<Override>> _withSettings() async {
  SharedPreferences.setMockInitialValues({});
  return [sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()), ...playerFakes];
}

void main() {
  testWidgets('shifting a file\'s timing: the amount and both buttons by remote', (tester) async {
    await openDpad(tester, (context) => askShift(context), overrides: playerFakes);
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(LookAlertDialog));
    walk.expectAllReachable(within: find.byType(LookAlertDialog));
  });

  testWidgets('the frame-rate fix: every rate and both buttons by remote', (tester) async {
    await openDpad(tester, (context) => askFrameRate(context, videoRate: 23.976), overrides: playerFakes);
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(LookAlertDialog));
    walk.expectAllReachable(within: find.byType(LookAlertDialog));
  });

  testWidgets('picking a language: the search and the languages by remote', (tester) async {
    await openDpad(
      tester,
      (context) => showTvDialog(
        context: context,
        builder: (_) => const LanguagePicker(cultures: [
          CultureDto(displayName: 'English', twoLetterISOLanguageName: 'en', threeLetterISOLanguageName: 'eng'),
          CultureDto(displayName: 'Dutch', twoLetterISOLanguageName: 'nl', threeLetterISOLanguageName: 'dut'),
          CultureDto(displayName: 'French', twoLetterISOLanguageName: 'fr', threeLetterISOLanguageName: 'fre'),
        ]),
      ),
      overrides: await _withSettings(),
    );
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(LanguagePicker));
    walk.expectAllReachable(within: find.byType(LanguagePicker));
  });

  testWidgets('removing a file: cancel and remove by remote', (tester) async {
    await openDpad(
      tester,
      (context) => confirmRemoveSubtitle(
        context,
        context as WidgetRef,
        itemId: 'film',
        index: 3,
        path: '/films/film.en.srt',
        label: 'film.en.srt',
      ),
      overrides: [...playerFakes, subtitleFileActionsProvider.overrideWith((ref) => _Actions(ref))],
    );
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(LookAlertDialog));
    walk.expectAllReachable(within: find.byType(LookAlertDialog));
  });

  testWidgets('the subtitle style: every slider and button by remote', (tester) async {
    await openDpad(tester, (context) => showSubtitleControls(context: context), overrides: await _withSettings());
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(VideoSubtitleControls));
    walk.expectAllReachable(within: find.byType(VideoSubtitleControls));
  });

  testWidgets('for Android\'s own player: only what it draws, all by remote', (tester) async {
    leanBackMode = true;
    MediaControlsWrapper.useSystemMediaSession = false;
    addTearDown(() {
      leanBackMode = false;
      MediaControlsWrapper.useSystemMediaSession = true;
    });
    await openDpad(tester, (context) => showSubtitleControls(context: context), overrides: await _withSettings());
    final container = ProviderScope.containerOf(tester.element(find.byType(VideoSubtitleControls)));
    final settings = container.read(videoPlayerSettingsProvider.notifier);
    expect(find.text('Outline size'), findsOneWidget);
    settings.state = settings.state.copyWith(playerOptions: PlayerOptions.nativePlayer);
    await tester.pumpAndSettle();
    expect(find.text('Outline size'), findsNothing);
    expect(find.text('Shadow'), findsNothing);
    container.read(subtitleSettingsProvider.notifier).setOutlineColor(Colors.transparent);
    await tester.pumpAndSettle();
    expect(find.text('Shadow'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(VideoSubtitleControls));
    walk.expectAllReachable(within: find.byType(VideoSubtitleControls));
  });
}
