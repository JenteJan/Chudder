// Which keys are a controller's and which a keyboard's, what the app keeps of
// them, and how big the app's keys are on a desk.

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/input_detector.dart';
import 'package:chudder/util/on_screen_keyboard_policy.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/widgets/keyboard/alpha_numeric_keyboard.dart';

KeyDownEvent _down(
  LogicalKeyboardKey key, {
  String? character,
  ui.KeyEventDeviceType device = ui.KeyEventDeviceType.keyboard,
}) => KeyDownEvent(
  physicalKey: PhysicalKeyboardKey.keyA,
  logicalKey: key,
  character: character,
  timeStamp: Duration.zero,
  deviceType: device,
);

AdaptiveLayoutModel _layout({required InputDevice input, bool television = false, PadSource? pad}) =>
    AdaptiveLayoutModel(
      viewSize: television ? ViewSize.television : ViewSize.tablet,
      layoutMode: LayoutMode.dual,
      inputDevice: input,
      padSource: pad,
      television: television,
      platform: TargetPlatform.windows,
      isDesktop: !television,
      posterDefaults: const PosterDefaults(size: 350, ratio: 0.55),
      controller: const {},
      sideBarWidth: 0,
      topBarHeight: 0,
      statusBarHeight: 0,
    );

/// [OnScreenKeyboardPolicy.opens] in [layout], with [settings], for [event].
Future<bool> _opens(
  WidgetTester tester,
  AdaptiveLayoutModel layout, {
  KeyEvent? event,
  ClientSettingsModel Function(ClientSettingsModel)? settings,
}) async {
  late bool result;
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      // A new scope each time: a scope keeps its first overrides.
      key: UniqueKey(),
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        clientSettingsProvider.overrideWith((ref) {
          final notifier = ClientSettingsNotifier(ref);
          final base = ClientSettingsModel.defaultModel();
          notifier.state = settings?.call(base) ?? base;
          return notifier;
        }),
      ],
      child: AdaptiveLayout(
        data: layout,
        child: Consumer(
          builder: (context, ref, _) {
            result = OnScreenKeyboardPolicy.opens(context, ref, event: event);
            return const SizedBox();
          },
        ),
      ),
    ),
  );
  // The settings' save, a second after they were set.
  await tester.pump(const Duration(seconds: 2));
  return result;
}

void main() {
  group('OnScreenKeyboardPolicy.opens', () {
    final enter = _down(LogicalKeyboardKey.enter);
    final gamepadA = _down(LogicalKeyboardKey.gameButtonA);
    final desk = _layout(input: InputDevice.dPad, pad: PadSource.keyboard);

    testWidgets('a controller\'s OK opens it on a desk, even before the layout heard of the pad', (tester) async {
      expect(await _opens(tester, desk, event: gamepadA), isTrue);
      expect(await _opens(tester, _layout(input: InputDevice.pointer), event: gamepadA), isTrue);
      expect(await _opens(tester, _layout(input: InputDevice.touch), event: gamepadA), isTrue);
    });

    testWidgets('a keyboard\'s Enter on a desk does not, unless asked for', (tester) async {
      expect(await _opens(tester, desk, event: enter), isFalse);
      expect(
        await _opens(
          tester,
          _layout(input: InputDevice.dPad, pad: PadSource.controller),
          event: enter,
        ),
        isFalse,
        reason: 'the Enter is a keyboard\'s, whatever the pad was before',
      );
      expect(await _opens(tester, _layout(input: InputDevice.pointer), event: enter), isFalse);
      expect(
        await _opens(tester, desk, event: enter, settings: (s) => s.copyWith(keyboardWithArrowKeys: true)),
        isTrue,
      );
    });

    testWidgets('without a key, the pad last used decides', (tester) async {
      expect(await _opens(tester, desk), isFalse);
      expect(await _opens(tester, _layout(input: InputDevice.dPad, pad: PadSource.controller)), isTrue);
      expect(await _opens(tester, _layout(input: InputDevice.pointer, pad: PadSource.controller)), isFalse);
    });

    testWidgets('a television opens it on any OK, a keyboard\'s Enter too', (tester) async {
      final tv = _layout(input: InputDevice.dPad, television: true);
      expect(await _opens(tester, tv, event: enter), isTrue);
      expect(await _opens(tester, tv, event: _down(LogicalKeyboardKey.select)), isTrue);
      expect(await _opens(tester, tv), isTrue);
    });

    testWidgets('the system keyboard wins everywhere', (tester) async {
      ClientSettingsModel system(ClientSettingsModel s) => s.copyWith(useSystemIME: true);
      expect(await _opens(tester, desk, event: gamepadA, settings: system), isFalse);
      expect(
        await _opens(
          tester,
          _layout(input: InputDevice.dPad, television: true),
          event: enter,
          settings: system,
        ),
        isFalse,
      );
    });
  });

  group('PadKeys', () {
    test('a gamepad\'s buttons and a remote\'s OK are a controller\'s', () {
      expect(PadKeys.fromController(_down(LogicalKeyboardKey.gameButtonA)), isTrue);
      expect(PadKeys.fromController(_down(LogicalKeyboardKey.gameButtonB)), isTrue);
      expect(PadKeys.fromController(_down(LogicalKeyboardKey.gameButton8)), isTrue);
      expect(PadKeys.fromController(_down(LogicalKeyboardKey.select)), isTrue);
    });

    test('an arrow is a controller\'s only when the platform says so', () {
      expect(PadKeys.fromController(_down(LogicalKeyboardKey.arrowDown)), isFalse);
      expect(PadKeys.fromKeyboard(_down(LogicalKeyboardKey.arrowDown)), isFalse);
      expect(
        PadKeys.fromController(_down(LogicalKeyboardKey.arrowDown, device: ui.KeyEventDeviceType.gamepad)),
        isTrue,
      );
      expect(
        PadKeys.fromController(_down(LogicalKeyboardKey.arrowDown, device: ui.KeyEventDeviceType.directionalPad)),
        isTrue,
      );
    });

    test('Enter, Tab and a letter are a keyboard\'s', () {
      expect(PadKeys.fromKeyboard(_down(LogicalKeyboardKey.enter)), isTrue);
      expect(PadKeys.fromKeyboard(_down(LogicalKeyboardKey.tab)), isTrue);
      expect(PadKeys.fromKeyboard(_down(LogicalKeyboardKey.keyA, character: 'a')), isTrue);
      expect(PadKeys.fromKeyboard(_down(LogicalKeyboardKey.escape)), isFalse);
    });
  });

  testWidgets('the input detector keeps what the pad was', (tester) async {
    final seen = <(InputDevice, PadSource?)>[];
    await tester.pumpWidget(
      InputDetector(
        isDesktop: true,
        htpcMode: false,
        child: (input, pad) {
          seen.add((input, pad));
          return const SizedBox();
        },
      ),
    );
    expect(seen.last, (InputDevice.pointer, null));

    Future<void> key(KeyDownEvent event) async {
      ServicesBinding.instance.keyboard.handleKeyEvent(event);
      ServicesBinding.instance.keyboard.handleKeyEvent(
        KeyUpEvent(physicalKey: event.physicalKey, logicalKey: event.logicalKey, timeStamp: Duration.zero),
      );
      await tester.pump();
    }

    await key(_down(LogicalKeyboardKey.arrowDown));
    expect(seen.last, (InputDevice.dPad, PadSource.keyboard), reason: 'arrows alone are a keyboard\'s');
    await key(_down(LogicalKeyboardKey.gameButtonA));
    expect(seen.last, (InputDevice.dPad, PadSource.controller));
    await key(_down(LogicalKeyboardKey.arrowUp));
    expect(seen.last.$2, PadSource.controller, reason: 'a controller\'s D-pad may come in as arrows');
    await key(_down(LogicalKeyboardKey.keyA, character: 'a'));
    expect(seen.last.$2, PadSource.keyboard, reason: 'a letter is typed on a keyboard');
  });

  testWidgets('a desk\'s keys keep their 1280 x 720 size; a television\'s grow', (tester) async {
    Future<double> scale({required bool television}) async {
      late double result;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(1920, 1080)),
          child: AdaptiveLayout(
            data: AdaptiveLayoutModel(
              viewSize: ViewSize.desktop,
              layoutMode: LayoutMode.dual,
              inputDevice: InputDevice.dPad,
              television: television,
              platform: TargetPlatform.windows,
              isDesktop: true,
              posterDefaults: const PosterDefaults(size: 350, ratio: 0.55),
              controller: const {},
              sideBarWidth: 0,
              topBarHeight: 0,
              statusBarHeight: 0,
            ),
            child: Builder(
              builder: (context) {
                result = KeyboardMetrics.of(context).scale;
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      return result;
    }

    expect(await scale(television: false), 1.0);
    expect(await scale(television: true), 1.5);
  });
}
