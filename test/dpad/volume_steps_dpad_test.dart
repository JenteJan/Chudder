// A device that only takes "volume up" and "volume down" gets a minus and a
// plus where the slider was, on a phone and by remote.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/video_player/components/cast_remote_layout.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/video_volume_slider.dart';
import 'package:chudder/widgets/shared/fladder_slider.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import '../helpers/look_capture.dart';
import 'dpad_fakes.dart';
import 'dpad_walk.dart';

final _steps = <int>[];

class _Settings extends VideoPlayerSettingsProviderNotifier {
  _Settings(super.ref);

  @override
  void steppedVolume(int i) => _steps.add(i.sign);
}

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  required Size size,
}) async {
  _steps.clear();
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  await pumpDpad(
    tester,
    size: size,
    overrides: [
      ...playerFakes,
      sharedPreferencesProvider.overrideWithValue(preferences),
      volumeControlProvider.overrideWithValue(RemoteVolumeControl.steps),
      videoPlayerSettingsProvider.overrideWith(_Settings.new),
    ],
    child: child,
  );
}

Widget _remote(Size size) {
  final stacked = !CastRemoteLayout.sideBySide(size);
  Widget value(String label, IconData icon, String value) => PlayerValueButton(
    stacked: stacked,
    icon: Icon(icon),
    label: label,
    value: value,
    onPressed: () {},
  );
  return PlayerControlPlace(
    overMedia: false,
    child: CastRemoteLayout(
      deviceName: 'Living room TV',
      title: 'The Long Way Home',
      subtitle: 'Show · S1 E2',
      progress: const SizedBox(height: 40),
      transport: [
        PlayerPlayButton(
          playing: true,
          size: 64,
          onPressed: () {},
          autofocus: true,
        ),
      ],
      trackButtons: [
        value('Subtitles', IconsaxPlusLinear.subtitle, 'Off'),
        value('Audio', IconsaxPlusLinear.audio_square, 'English'),
        value('Quality', IconsaxPlusLinear.speedometer, 'Auto'),
      ],
      volume: const VideoVolumeSlider(stretch: true),
      onMinimize: () {},
      onDevice: () {},
    ),
  );
}

void main() {
  for (final size in const [Size(420, 860), Size(1920, 1080)]) {
    testWidgets(
      'the cast remote at ${size.width.round()}: minus and plus, both reached and pressed by remote',
      (tester) async {
        await _pump(tester, _remote(size), size: size);
        expect(tester.takeException(), isNull);
        expect(find.byType(FladderSlider), findsNothing);
        await lookCaptureAfter(tester, 'volume-steps');
        final walk = await walkDpad(tester);
        walk.expectAllReachable(within: find.byType(VideoVolumeSlider));

        await tester.tap(find.byTooltip('Volume Up'));
        await tester.tap(find.byTooltip('Volume Down'));
        await tester.pump();
        expect(_steps, [1, -1]);
      },
    );
  }

  testWidgets(
    'the one button of a bar: OK opens the two, with a mouse they unroll above it',
    (tester) async {
      await _pump(
        tester,
        const Align(
          alignment: Alignment.bottomCenter,
          child: VideoVolumeSlider(collapsed: true),
        ),
        size: const Size(1280, 720),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.byType(VideoVolumeSlider)));
      await tester.pumpAndSettle();
      await lookCaptureAfter(tester, 'volume-steps');
      await tester.tap(find.byTooltip('Volume Up'));
      await tester.tap(find.byTooltip('Volume Down'));
      expect(_steps, [1, -1]);
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle(const Duration(milliseconds: 300));
      expect(find.byTooltip('Volume Up'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Volume Up'), findsOneWidget);
      await lookCaptureAfter(tester, 'volume-steps');
      final walk = await walkDpad(tester);
      walk.expectAllReachable(within: find.byType(VideoVolumeSlider).last);
    },
  );
}
