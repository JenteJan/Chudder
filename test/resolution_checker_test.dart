import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/util/resolution_checker.dart';

/// HTPC mode fills the screen again when the display changes, told by the
/// engine instead of asking every two seconds - and a window being resized,
/// which is a metrics change too, asks nothing.
void main() {
  late int primaryAsks;
  late List<String> windowCalls;
  var primary = const Size(1920, 1080);

  setUp(() {
    primaryAsks = 0;
    windowCalls = [];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.leanflutter.plugins/screen_retriever'),
      (call) async {
        final screen = {
          'id': '1',
          'size': {'width': primary.width, 'height': primary.height},
          'visiblePosition': {'dx': 0.0, 'dy': 0.0},
          'visibleSize': {'width': primary.width, 'height': primary.height},
          'scaleFactor': 1.0,
        };
        if (call.method == 'getPrimaryDisplay') primaryAsks++;
        return switch (call.method) {
          'getAllDisplays' => {
            'displays': [screen],
          },
          'getPrimaryDisplay' => screen,
          _ => null,
        };
      },
    );
    messenger.setMockMethodCallHandler(const MethodChannel('window_manager'), (
      call,
    ) async {
      windowCalls.add(call.method);
      return switch (call.method) {
        'isFullScreen' || 'isMaximized' => false,
        'getBounds' => {'x': 0.0, 'y': 0.0, 'width': 1280.0, 'height': 720.0},
        _ => null,
      };
    });
  });

  Future<void> mount(WidgetTester tester, {required bool htpc}) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          argumentsStateProvider.overrideWith(
            (ref) => ArgumentsModel(htpcMode: htpc),
          ),
        ],
        child: const ResolutionChecker(child: SizedBox()),
      ),
    );
    await tester.pump();
  }

  testWidgets(
    'a display change asks for the primary display and fills it again',
    (tester) async {
      addTearDown(tester.view.display.resetDevicePixelRatio);
      await mount(tester, htpc: true);
      expect(primaryAsks, 1, reason: 'once, to know where it starts');

      primary = const Size(1280, 720);
      tester.view.display.devicePixelRatio = 1.5;
      await tester.pump();
      await tester.pump();
      expect(primaryAsks, 2);
      expect(
        windowCalls,
        isNotEmpty,
        reason: 'the window is put over the display again',
      );
    },
  );

  testWidgets('a window resize asks nothing', (tester) async {
    addTearDown(tester.view.reset);
    await mount(tester, htpc: true);
    tester.view.physicalSize = const Size(1000, 700);
    await tester.pump();
    tester.view.physicalSize = const Size(1100, 800);
    await tester.pump();
    expect(primaryAsks, 1);
    expect(windowCalls, isEmpty);
  });

  testWidgets('outside HTPC mode nothing is watched', (tester) async {
    await mount(tester, htpc: false);
    expect(primaryAsks, 0);
  });
}
