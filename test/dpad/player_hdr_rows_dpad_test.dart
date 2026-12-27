// On a computer that can show HDR, the player's options sheet always has its
// HDR switch and HDR brightness rows. They came and went with the film, so
// someone looking for them during an SDR film found nothing. While they can
// do nothing they are greyed out, with the reason under them, and the remote
// passes them by.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations_en.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/video_player_options_sheet.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/wrappers/players/display_hdr.dart';
import 'package:chudder/wrappers/players/mpv_renderer.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

final _english = AppLocalizationsEn();
/// The computers with an HDR switch: Windows and macOS (DisplayHdr).
const _computers = TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.macOS});

late ProviderContainer _container;

Future<void> _open(WidgetTester tester, {bool supported = true}) async {
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  await openDpad(
    tester,
    (context) {
      _container = ProviderScope.containerOf(context);
      showDialog(
        context: context,
        builder: (context) => Dialog(
          child: SizedBox(
            width: 452,
            child: VideoOptions(controller: ScrollController()),
          ),
        ),
      );
    },
    overrides: [
      videoPlayerProvider.overrideWith(IdlePlayer.new),
      sharedPreferencesProvider.overrideWithValue(preferences),
      hdrSupportedProvider.overrideWith((ref) async => supported),
    ],
  );
}

/// What the HDR state is: shown as a [PlayerHdr] reports it.
void _hdr({bool display = false, bool available = false, bool active = false}) {
  DisplayHdr.display.value = display;
  DisplayHdr.debugShow(available: available, active: active);
}

Finder _row(String title) => find.widgetWithText(LookActionRow, title);

LookActionRow _rowOf(WidgetTester tester, String title) => tester.widget<LookActionRow>(_row(title));

void main() {
  tearDown(() {
    _hdr();
    DisplayHdr.enabled.value = true;
  });

  testWidgets('an SDR film on a display in HDR: both rows greyed out, the film the reason', (tester) async {
    _hdr(display: true);
    await _open(tester);
    for (final title in [_english.hdrVideoTitle, _english.hdrBrightnessTitle]) {
      expect(_row(title), findsOneWidget, reason: '$title is there for an SDR film');
      expect(_rowOf(tester, title).onTap, isNull, reason: '$title does nothing');
      expect(_rowOf(tester, title).subtitle, _english.hdrUnavailableVideo);
    }

    // The remote passes them by and still reaches every other row.
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(VideoOptions));
    for (final title in [_english.hdrVideoTitle, _english.hdrBrightnessTitle]) {
      expect(
        walk.reached.any(
          (node) =>
              node.context != null &&
              find.descendant(of: _row(title), matching: find.byWidget(node.context!.widget)).evaluate().isNotEmpty,
        ),
        isFalse,
        reason: 'the remote stopped on greyed-out $title',
      );
    }
    final before = _container.read(videoPlayerSettingsProvider).hdrVideo;
    await tester.tap(_row(_english.hdrVideoTitle), warnIfMissed: false);
    await tester.pump();
    expect(
      _container.read(videoPlayerSettingsProvider).hdrVideo,
      before,
      reason: 'a greyed-out switch does not switch',
    );
  }, variant: _computers);

  testWidgets('mpv drawing on the processor: no rows, whatever the film and the display', (tester) async {
    addTearDown(() => mpvRendererInUse.value = null);
    mpvRendererInUse.value = 'sw';
    _hdr(display: true, available: true);
    await _open(tester);
    expect(_row(_english.hdrVideoTitle), findsNothing);
    expect(_row(_english.hdrBrightnessTitle), findsNothing);
  }, variant: _computers);

  testWidgets('a display not in HDR is the reason, before the film', (tester) async {
    _hdr();
    await _open(tester);
    expect(_rowOf(tester, _english.hdrVideoTitle).subtitle, _english.hdrUnavailableDisplay);
    expect(_rowOf(tester, _english.hdrBrightnessTitle).subtitle, _english.hdrUnavailableDisplay);
  }, variant: _computers);

  testWidgets('HDR switched off: the switch switches it back on, brightness says why it waits', (tester) async {
    _hdr(display: true, available: true);
    await _open(tester);
    _container.read(videoPlayerSettingsProvider.notifier).setHdrVideo(false);
    await tester.pumpAndSettle();
    expect(_rowOf(tester, _english.hdrVideoTitle).onTap, isNotNull);
    expect(_rowOf(tester, _english.hdrVideoTitle).subtitle, isNull);
    expect(_rowOf(tester, _english.hdrBrightnessTitle).onTap, isNull);
    expect(_rowOf(tester, _english.hdrBrightnessTitle).subtitle, _english.hdrBrightnessSwitchedOff);

    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(VideoOptions));
    focusNodeIn(_row(_english.hdrVideoTitle)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_container.read(videoPlayerSettingsProvider).hdrVideo, isTrue);
  }, variant: _computers);

  testWidgets('an HDR film in HDR: both rows work, no reason under them', (tester) async {
    _hdr(display: true, available: true, active: true);
    await _open(tester);
    for (final title in [_english.hdrVideoTitle, _english.hdrBrightnessTitle]) {
      expect(_rowOf(tester, title).onTap, isNotNull);
      expect(_rowOf(tester, title).subtitle, isNull);
    }
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(VideoOptions));
  }, variant: _computers);

  testWidgets('no HDR rows where the computer cannot show HDR', (tester) async {
    _hdr(display: true);
    await _open(tester, supported: false);
    expect(_row(_english.hdrVideoTitle), findsNothing);
    expect(_row(_english.hdrBrightnessTitle), findsNothing);
  }, variant: _computers);

  testWidgets('an Android phone: the HDR switch, and no HDR brightness, which its own brightness does', (tester) async {
    _hdr(display: true, available: true, active: true);
    await _open(tester);
    expect(_rowOf(tester, _english.hdrVideoTitle).onTap, isNotNull);
    expect(_row(_english.hdrBrightnessTitle), findsNothing);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(VideoOptions));
    focusNodeIn(_row(_english.hdrVideoTitle)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_container.read(videoPlayerSettingsProvider).hdrVideo, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
