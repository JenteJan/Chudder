// The cast picker, its help, the cast remote and the SyncPlay sheet as they
// are drawn, in whichever look the run asks for (CHUDDER_TEST_LOOK): no
// overflow, nothing off the panel's edge, and pictures of each when
// LOOK_CAPTURE_DIR is set.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/syncplay/syncplay_models.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/screens/video_player/components/cast_button.dart';
import 'package:chudder/screens/video_player/components/cast_remote_layout.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/widgets/syncplay/syncplay_group_sheet.dart';
import 'package:chudder/widgets/syncplay/syncplay_utils.dart';
import 'package:chudder/wrappers/players/dlna_discovery.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import '../dpad/dpad_fakes.dart';
import '../dpad/dpad_walk.dart';
import '../helpers/look_capture.dart';
import 'syncplay/syncplay_fakes.dart';

RemoteDevice _tv(String id, String name) => RemoteDevice.dlna(DlnaRenderer(
      id: id,
      name: name,
      avTransportControlUrl: Uri.parse('http://tv/$id'),
      supportsVideo: true,
    ));

class _Cast extends CastNotifier {
  _Cast(super.ref, CastState initial) {
    state = initial;
  }

  @override
  Future<void> discover({Duration timeout = const Duration(seconds: 5)}) async {}
}

/// Every sheet's own right edge stays inside the screen.
void _expectInside(WidgetTester tester, Size size) {
  for (final element in find.byType(Text).evaluate()) {
    final box = element.renderObject as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) continue;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    expect(rect.right <= size.width + 0.5, isTrue, reason: '${(element.widget as Text).data} runs off the screen');
  }
}

void main() {
  for (final size in const [Size(1600, 900), Size(420, 860)]) {
    final name = '${size.width.round()}';

    testWidgets('cast picker, connected with others found $name', (tester) async {
      await loadLookCaptureFonts(tester);
      await openDpad(
        tester,
        (context) => showCastPicker(context, context as WidgetRef),
        size: size,
        overrides: [
          castProvider.overrideWith((ref) => _Cast(
                ref,
                CastState(
                  status: CastConnectionStatus.connected,
                  connectedDeviceName: 'Living room TV',
                  connectedDeviceId: 'dlna:a',
                  canLeavePlaying: true,
                  devices: [_tv('a', 'Living room TV'), _tv('b', 'Bedroom TV'), _tv('c', 'Kitchen speaker')],
                ),
              )),
        ],
      );
      expect(tester.takeException(), isNull);
      _expectInside(tester, size);
      await lookCaptureAfter(tester, 'cast');
    });

    testWidgets('cast picker, nothing found $name', (tester) async {
      await loadLookCaptureFonts(tester);
      await openDpad(
        tester,
        (context) => showCastPicker(context, context as WidgetRef),
        size: size,
        overrides: [castProvider.overrideWith((ref) => _Cast(ref, const CastState()))],
      );
      expect(tester.takeException(), isNull);
      await lookCaptureAfter(tester, 'cast');
    });

    testWidgets('cast help $name', (tester) async {
      await loadLookCaptureFonts(tester);
      await openDpad(tester, showCastHelpDialog, size: size);
      expect(tester.takeException(), isNull);
      _expectInside(tester, size);
      await lookCaptureAfter(tester, 'cast');
    });

    testWidgets('cast remote $name', (tester) async {
      await loadLookCaptureFonts(tester);
      var titles = 0;
      final stacked = !CastRemoteLayout.sideBySide(size);
      Widget value(String label, IconData icon, String? value) => PlayerValueButton(
            stacked: stacked,
            icon: Icon(icon),
            label: label,
            value: value,
            onPressed: () {},
          );
      await pumpDpad(
        tester,
        size: size,
        overrides: playerFakes,
        child: PlayerControlPlace(
          overMedia: false,
          child: CastRemoteLayout(
            deviceName: 'Living room TV',
            onTitle: () => titles++,
            title: 'The Long Way Home',
            subtitle: 'Show · S1 E2',
            progress: const SizedBox(height: 40),
            transport: [
              PlayerIconButton(onPressed: () {}, icon: const Icon(IconsaxPlusLinear.previous), iconSize: 30),
              PlayerIconButton(onPressed: () {}, icon: const Icon(IconsaxPlusBroken.refresh), iconSize: 32),
              PlayerPlayButton(playing: false, size: 64, onPressed: () {}, autofocus: true),
              PlayerIconButton(onPressed: () {}, icon: const Icon(IconsaxPlusBroken.refresh), iconSize: 32),
              PlayerIconButton(onPressed: () {}, icon: const Icon(IconsaxPlusLinear.next), iconSize: 30),
            ],
            trackButtons: [
              value('Subtitles', IconsaxPlusLinear.subtitle, 'Off'),
              value('Audio', IconsaxPlusLinear.audio_square, 'English'),
              value('Quality', IconsaxPlusLinear.speedometer, 'Auto'),
              PlayerValueButton(
                  stacked: stacked, icon: const PlayerGlyph.episodes(), label: 'Episodes', onPressed: () {}),
              PlayerValueButton(stacked: stacked, icon: const PlayerGlyph.queue(), label: 'Queue', onPressed: () {}),
              PlayerValueButton(
                stacked: stacked,
                icon: const PlayerGlyph.more(),
                label: 'Options',
                value: stacked ? 'More' : null,
                onPressed: () {},
              ),
            ],
            volume: null,
            onMinimize: () {},
            onDevice: () {},
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('The Long Way Home'));
      expect(titles, 1);
      await lookCaptureAfter(tester, 'cast');
    });

    testWidgets('cast remote, the TV would not play it $name', (tester) async {
      await loadLookCaptureFonts(tester);
      var retries = 0;
      await pumpDpad(
        tester,
        size: size,
        overrides: playerFakes,
        child: PlayerControlPlace(
          overMedia: false,
          child: CastRemoteLayout(
            deviceName: 'Living room TV',
            title: 'The Long Way Home',
            subtitle: 'Show · S1 E2',
            problem: "Living room TV couldn't play this. Try again, or pick a lower quality.",
            onRetry: () => retries++,
            progress: const SizedBox(height: 40),
            transport: [PlayerPlayButton(playing: false, size: 64, onPressed: () {})],
            trackButtons: const [],
            volume: null,
            onMinimize: () {},
            onDevice: () {},
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      _expectInside(tester, size);
      await lookCaptureAfter(tester, 'cast');
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(seconds: 1));
      expect(retries, 1);
    });

    for (final playerOpen in [true, false]) {
      final where = playerOpen ? 'panel' : 'sheet';
      testWidgets('syncplay in a group $where $name', (tester) async {
        await loadLookCaptureFonts(tester);
        await openDpad(
          tester,
          showSyncPlaySheet,
          size: size,
          overrides: await syncPlayOverrides(
            syncPlay: FixedSyncPlay(inGroup(groupState: SyncPlayGroupState.paused)),
            playerOpen: playerOpen,
          ),
        );
        expect(tester.takeException(), isNull);
        // Said once: in the header.
        expect(find.text('3 participants'), findsOneWidget);
        _expectInside(tester, size);
        await lookCaptureAfter(tester, 'syncplay');
        // The lit step must stay inside the sheet too.
        final walk = await walkDpad(tester);
        walk.expectAllReachable(within: find.byType(SyncPlayGroupSheet));
      });

      testWidgets('syncplay outside a group $where $name', (tester) async {
        await loadLookCaptureFonts(tester);
        await openDpad(
          tester,
          showSyncPlaySheet,
          size: size,
          overrides: await syncPlayOverrides(
            syncPlay: FixedSyncPlay(SyncPlayState(isConnected: true)),
            groups: [movieNight],
            playerOpen: playerOpen,
          ),
        );
        expect(tester.takeException(), isNull);
        await lookCaptureAfter(tester, 'syncplay');
      });
    }
  }

  // A small phone set to large text: the setting buttons go onto two lines
  // rather than cutting their words to nothing, and nothing runs off.
  testWidgets('cast remote small phone large text', (tester) async {
    await loadLookCaptureFonts(tester);
    const size = Size(360, 760);
    Widget value(String label, IconData icon, String? value) =>
        PlayerValueButton(stacked: true, icon: Icon(icon), label: label, value: value, onPressed: () {});
    await pumpDpad(
      tester,
      size: size,
      overrides: playerFakes,
      child: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.4)),
          child: PlayerControlPlace(
            overMedia: false,
            child: CastRemoteLayout(
              deviceName: 'Living room TV',
              title: 'The Long Way Home',
              subtitle: 'Show · S1 E2',
              progress: const SizedBox(height: 40),
              transport: [PlayerPlayButton(playing: false, size: 64, onPressed: () {})],
              trackButtons: [
                value('Subtitles', IconsaxPlusLinear.subtitle, 'Off'),
                value('Audio', IconsaxPlusLinear.audio_square, 'English'),
                value('Quality', IconsaxPlusLinear.speedometer, 'Auto'),
                PlayerValueButton(
                  stacked: true,
                  icon: const PlayerGlyph.episodes(),
                  label: 'Episodes',
                  onPressed: () {},
                ),
                PlayerValueButton(stacked: true, icon: const PlayerGlyph.queue(), label: 'Queue', onPressed: () {}),
                PlayerValueButton(
                  stacked: true,
                  icon: const PlayerGlyph.more(),
                  label: 'Options',
                  value: 'More',
                  onPressed: () {},
                ),
              ],
              volume: null,
              onMinimize: () {},
              onDevice: () {},
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    final buttons = find.descendant(of: find.byType(RemoteControlsPanel), matching: find.byType(PlayerValueButton));
    final lines = {for (final element in buttons.evaluate()) tester.getTopLeft(find.byWidget(element.widget)).dy};
    expect(lines, hasLength(2), reason: 'two lines of three');
    _expectInside(tester, size);
    await lookCaptureAfter(tester, 'cast');
  });
}
