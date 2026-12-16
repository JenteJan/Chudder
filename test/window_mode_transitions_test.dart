@TestOn('windows')
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/incognito_mode_provider.dart';
import 'package:chudder/screens/shared/default_title_bar.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/util/window_drag_strip.dart';
import 'package:chudder/widgets/full_screen_helpers/full_screen_helper_desktop.dart';
import 'package:chudder/widgets/full_screen_helpers/full_screen_wrapper.dart';

/// A window that behaves the way Windows and `window_manager` 0.5.1 do where
/// it matters here: a maximised window ignores new bounds, the plugin's own
/// full screen keeps a maximised window zoomed, and every call takes a moment,
/// so two changes that are not kept apart get the chance to interleave.
class _FakeWindow {
  static const display = Rect.fromLTWH(0, 0, 1920, 1080);

  Rect bounds = const Rect.fromLTWH(200, 100, 1400, 800);
  bool maximized = false;
  bool minimized = false;
  bool pluginFullScreen = false;
  bool frameless = false;
  final List<String> log = [];

  /// Calls in flight at once. Anything above one is two changes overlapping.
  int _inFlight = 0;
  int maxInFlight = 0;

  Rect get visible => pluginFullScreen ? display : (maximized ? const Rect.fromLTWH(0, 0, 1920, 1040) : bounds);

  Future<Object?> handle(MethodCall call) async {
    final mutating = !call.method.startsWith('is') && !call.method.startsWith('get');
    if (mutating) {
      log.add(call.method);
      _inFlight++;
      if (_inFlight > maxInFlight) maxInFlight = _inFlight;
    }
    try {
      // A few turns of the event loop, without a timer the test clock would
      // have to account for.
      for (var i = 0; i < 3; i++) {
        await Future<void>.value();
      }
      final args = (call.arguments as Map?)?.cast<String, Object?>() ?? const {};
      switch (call.method) {
        case 'isFullScreen':
          return pluginFullScreen;
        case 'isMaximized':
          return maximized;
        case 'isMinimized':
          return minimized;
        case 'getBounds':
          final r = visible;
          return {'x': r.left, 'y': r.top, 'width': r.width, 'height': r.height};
        case 'setBounds':
          // SetWindowPos on a maximised window does nothing.
          if (maximized) return null;
          bounds = Rect.fromLTWH(
            (args['x'] as num).toDouble(),
            (args['y'] as num).toDouble(),
            (args['width'] as num).toDouble(),
            (args['height'] as num).toDouble(),
          );
          return null;
        case 'setFullScreen':
          pluginFullScreen = args['isFullScreen'] as bool;
          return null;
        case 'maximize':
          maximized = true;
          minimized = false;
          return null;
        case 'unmaximize':
          maximized = false;
          return null;
        case 'minimize':
          minimized = true;
          return null;
        case 'setAsFrameless':
          frameless = true;
          return null;
        case 'setTitleBarStyle':
          frameless = false;
          return null;
        default:
          return null;
      }
    } finally {
      if (mutating) _inFlight--;
    }
  }

  Future<Object?> handleScreens(MethodCall call) async {
    final screen = {
      'id': '1',
      'size': {'width': display.width, 'height': display.height},
      'visiblePosition': {'dx': 0.0, 'dy': 0.0},
      'visibleSize': {'width': 1920.0, 'height': 1040.0},
      'scaleFactor': 1.0,
    };
    return switch (call.method) {
      'getAllDisplays' => {
          'displays': [screen]
        },
      'getPrimaryDisplay' => screen,
      _ => null,
    };
  }
}

void main() {
  late _FakeWindow window;
  late WidgetRef ref;
  late ProviderContainer container;

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pump();
  }

  WindowMode mode() => container.read(windowModeProvider);

  setUp(() {
    window = _FakeWindow();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('window_manager'), window.handle);
    messenger.setMockMethodCallHandler(
        const MethodChannel('dev.leanflutter.plugins/screen_retriever'), window.handleScreens);
  });

  Future<void> mount(WidgetTester tester) async {
    container = ProviderContainer();
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: Consumer(builder: (context, r, _) {
        ref = r;
        r.watch(windowModeProvider);
        return const SizedBox();
      }),
    ));
    await settle(tester);
  }

  tearDown(() async {
    // The helper's state is static: leave every test out of full screen.
    window.maximized = false;
    window.minimized = false;
  });

  /// The window being changed behind the app's back, and the helper hearing
  /// of it - from the view resizing or a window event, as the test above has
  /// it - and reading the window again.
  Future<void> changedOutside(WidgetTester tester) async {
    await tester.runAsync(() async {
      FullScreenHelper.requestReadBack();
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    await settle(tester);
  }

  /// A title bar the way the app has one: the strip above the navigator and
  /// the bar's own caption underneath it, both under the same pointer.
  Future<void> mountCaption(WidgetTester tester) async {
    container = ProviderContainer();
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Consumer(builder: (context, r, _) {
          ref = r;
          r.watch(windowModeProvider);
          return const Stack(children: [
            Positioned(top: 0, left: 0, right: 0, height: 40, child: WindowCaptionArea(child: SizedBox.expand())),
            Positioned(top: 0, left: 0, right: 0, height: 40, child: WindowCaptionArea()),
          ]);
        }),
      ),
    ));
    await settle(tester);
  }

  /// Presses on the caption, dispatched in real time like every call to the
  /// helper here: a change set off from the test's fake clock never finished
  /// and held up every change queued after it. Each press is its own pointer,
  /// [gap] after the one before - so two in a row 100 ms apart are a double
  /// click, and presses a second apart are not.
  var pointer = 0;
  var clock = Duration.zero;
  Future<void> press(WidgetTester tester, {Duration gap = const Duration(seconds: 1), Offset by = Offset.zero}) async {
    const at = Offset(300, 20);
    pointer++;
    clock += gap;
    await tester.runAsync(() async {
      final binding = tester.binding;
      binding.handlePointerEvent(PointerDownEvent(pointer: pointer, position: at, timeStamp: clock));
      for (var step = 1; step <= 10; step++) {
        binding.handlePointerEvent(
            PointerMoveEvent(pointer: pointer, position: at + by * (step / 10), delta: by / 10, timeStamp: clock));
      }
      binding.handlePointerEvent(PointerUpEvent(pointer: pointer, position: at + by, timeStamp: clock));
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    await settle(tester);
  }

  Future<void> doubleClickCaption(WidgetTester tester) async {
    await press(tester);
    await press(tester, gap: const Duration(milliseconds: 100));
  }

  testWidgets('normal -> full screen -> the player button -> back where it was', (tester) async {
    await mount(tester);
    expect(mode(), WindowMode.normal);
    final before = window.bounds;

    await tester.runAsync(() => fullScreenHelper.toggleFullScreen(ref.read));
    await settle(tester);
    expect(mode(), WindowMode.fullScreen);
    expect(window.bounds, _FakeWindow.display);
    expect(window.frameless, isTrue);

    await tester.runAsync(() => fullScreenHelper.toggleFullScreen(ref.read));
    await settle(tester);
    expect(mode(), WindowMode.normal);
    expect(window.bounds, before);
    expect(window.frameless, isFalse, reason: 'the resize border and title bar come back');
  });

  testWidgets('full screen -> the title bar maximise button only leaves full screen', (tester) async {
    await mount(tester);
    final before = window.bounds;
    await tester.runAsync(() => fullScreenHelper.toggleFullScreen(ref.read));
    await settle(tester);

    await tester.runAsync(() => fullScreenHelper.toggleMaximized());
    await settle(tester);
    expect(mode(), WindowMode.normal);
    expect(window.maximized, isFalse);
    expect(window.bounds, before);
  });

  testWidgets('maximised -> full screen -> out comes back maximised', (tester) async {
    await mount(tester);
    await tester.runAsync(() => fullScreenHelper.toggleMaximized());
    await settle(tester);
    expect(mode(), WindowMode.maximized);

    await tester.runAsync(() => fullScreenHelper.toggleFullScreen(ref.read));
    await settle(tester);
    expect(mode(), WindowMode.fullScreen);

    await tester.runAsync(() => fullScreenHelper.toggleFullScreen(ref.read));
    await settle(tester);
    expect(mode(), WindowMode.maximized);
    expect(window.pluginFullScreen, isFalse);

    // And the maximise button still knows where it stands afterwards - the
    // plugin's own events stop after this round trip.
    await tester.runAsync(() => fullScreenHelper.toggleMaximized());
    await settle(tester);
    expect(mode(), WindowMode.normal);
  });

  testWidgets('full screen -> minimise leaves full screen first', (tester) async {
    await mount(tester);
    final before = window.bounds;
    await tester.runAsync(() => fullScreenHelper.toggleFullScreen(ref.read));
    await settle(tester);

    await tester.runAsync(() => fullScreenHelper.minimize());
    await settle(tester);
    expect(mode(), WindowMode.minimized);
    expect(window.frameless, isFalse);
    expect(window.bounds, before);
  });

  testWidgets('presses that overlap run one after the other', (tester) async {
    await mount(tester);
    final before = window.bounds;
    await tester.runAsync(() => fullScreenHelper.toggleFullScreen(ref.read));
    await settle(tester);
    window.log.clear();
    window.maxInFlight = 0;

    // The player button and the title bar button at once, the double click
    // on the picture landing on top: nothing waits for anything.
    await tester.runAsync(() => Future.wait([
          fullScreenHelper.toggleFullScreen(ref.read),
          fullScreenHelper.toggleMaximized(),
          fullScreenHelper.closeFullScreen(ref.read),
        ]));
    await settle(tester);

    expect(window.maxInFlight, 1, reason: 'no two window changes at once: ${window.log}');
    // Out of full screen first, all the way back, and only then maximised.
    expect(window.log.indexOf('maximize'), greaterThan(window.log.lastIndexOf('setBounds')));
    expect(mode(), WindowMode.maximized);
    await tester.runAsync(() => fullScreenHelper.toggleMaximized());
    await settle(tester);
    expect(window.bounds, before);
  });

  testWidgets('a change nobody asked us for is picked up from the view resizing', (tester) async {
    await mount(tester);
    expect(mode(), WindowMode.normal);

    // Win+Up: the window maximises without a word to the app.
    window.maximized = true;
    tester.binding.handleMetricsChanged();
    // Read once the view's size has settled - not on every frame of a drag.
    await tester.pump(const Duration(milliseconds: 200));
    await settle(tester);
    expect(mode(), WindowMode.maximized);

    window.maximized = false;
    tester.binding.handleMetricsChanged();
    await tester.pump(const Duration(milliseconds: 200));
    await settle(tester);
    expect(mode(), WindowMode.normal);
  });

  testWidgets('maximised behind our back while full screen still comes out at its old size', (tester) async {
    await mount(tester);
    final before = window.bounds;
    await tester.runAsync(() => fullScreenHelper.toggleFullScreen(ref.read));
    await settle(tester);

    window.maximized = true; // Win+Up on the borderless window.
    await tester.runAsync(() => fullScreenHelper.toggleFullScreen(ref.read));
    await settle(tester);
    expect(window.maximized, isFalse);
    expect(window.bounds, before);
    expect(mode(), WindowMode.normal);
  });

  testWidgets('a double click on the caption in full screen leaves it once, and the next one maximises',
      (tester) async {
    await mountCaption(tester);
    final before = window.bounds;
    await tester.runAsync(() => fullScreenHelper.toggleFullScreen(ref.read));
    await settle(tester);
    expect(mode(), WindowMode.fullScreen);
    window.log.clear();

    // window_manager's DragToMoveArea maximised the borderless window itself
    // here: the frame never came back and the app still thought it was full
    // screen, so the strip that drags the window stayed away.
    await doubleClickCaption(tester);
    expect(mode(), WindowMode.normal);
    expect(window.frameless, isFalse);
    expect(window.maximized, isFalse);
    expect(window.bounds, before);
    expect(window.log.where((call) => call == 'maximize'), isEmpty, reason: '${window.log}');

    // Two captions under one pointer, one change.
    await doubleClickCaption(tester);
    expect(mode(), WindowMode.maximized);
    expect(window.log.where((call) => call == 'maximize'), hasLength(1), reason: '${window.log}');

    await doubleClickCaption(tester);
    expect(mode(), WindowMode.normal);
    expect(window.bounds, before);
  });

  testWidgets('the caption does not drag a full-screen window, and drags it again afterwards', (tester) async {
    await mountCaption(tester);
    await tester.runAsync(() => fullScreenHelper.toggleFullScreen(ref.read));
    await settle(tester);
    window.log.clear();

    await press(tester, by: const Offset(200, 0));
    await settle(tester);
    expect(window.log, isNot(contains('startDragging')));
    expect(mode(), WindowMode.fullScreen);

    await tester.runAsync(() => fullScreenHelper.toggleFullScreen(ref.read));
    await settle(tester);
    window.log.clear();
    await press(tester, by: const Offset(200, 0));
    await settle(tester);
    expect(window.log.where((call) => call == 'startDragging'), hasLength(1), reason: '${window.log}');
  });

  testWidgets('maximised behind our back while full screen is noticed, and the frame comes back', (tester) async {
    await mount(tester);
    final before = window.bounds;
    await tester.runAsync(() => fullScreenHelper.toggleFullScreen(ref.read));
    await settle(tester);
    expect(window.frameless, isTrue);

    window.maximized = true; // Windows' own double click on the caption, Win+Up.
    await changedOutside(tester);
    expect(mode(), WindowMode.normal);
    expect(window.frameless, isFalse);
    expect(window.maximized, isFalse);
    expect(window.bounds, before);

    // And the app agrees: the full-screen button enters full screen again.
    await tester.runAsync(() => fullScreenHelper.toggleFullScreen(ref.read));
    await settle(tester);
    expect(mode(), WindowMode.fullScreen);
    expect(window.bounds, _FakeWindow.display);
  });

  testWidgets('moved off the display behind our back keeps where it was put, with its frame', (tester) async {
    await mount(tester);
    await tester.runAsync(() => fullScreenHelper.toggleFullScreen(ref.read));
    await settle(tester);

    const moved = Rect.fromLTWH(300, 200, 1920, 1080);
    window.bounds = moved; // A drag, Win+Shift+arrow.
    await changedOutside(tester);
    expect(mode(), WindowMode.normal);
    expect(window.frameless, isFalse);
    expect(window.bounds, moved);
  });

  testWidgets('minimised and restored while full screen stays full screen', (tester) async {
    await mount(tester);
    await tester.runAsync(() => fullScreenHelper.toggleFullScreen(ref.read));
    await settle(tester);

    window.minimized = true; // The taskbar, Win+Down.
    await changedOutside(tester);
    window.minimized = false;
    await changedOutside(tester);
    expect(mode(), WindowMode.fullScreen);
    expect(window.frameless, isTrue);
    expect(window.bounds, _FakeWindow.display);

    await tester.runAsync(() => fullScreenHelper.toggleFullScreen(ref.read));
    await settle(tester);
  });

  testWidgets("a double click on the player's title bar in full screen leaves full screen", (tester) async {
    // The title bar the player shows over the film: in full screen the strip
    // above the navigator is gone and this is the caption under the pointer.
    container = ProviderContainer(overrides: [
      offlineStateProvider.overrideWithValue(false),
      incognitoProvider.overrideWithValue(false),
    ]);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: AdaptiveLayout(
          data: const AdaptiveLayoutModel(
            viewSize: ViewSize.desktop,
            layoutMode: LayoutMode.dual,
            inputDevice: InputDevice.pointer,
            platform: TargetPlatform.windows,
            isDesktop: true,
            posterDefaults: PosterDefaults(size: 350, ratio: 0.55),
            controller: {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: Consumer(builder: (context, r, _) {
            ref = r;
            return const Align(alignment: Alignment.topCenter, child: DefaultTitleBar());
          }),
        ),
      ),
    ));
    await settle(tester);
    final before = window.bounds;
    await tester.runAsync(() => fullScreenHelper.toggleFullScreen(ref.read));
    await settle(tester);
    expect(mode(), WindowMode.fullScreen);
    window.log.clear();

    await doubleClickCaption(tester);
    expect(window.log, isNot(contains('maximize')), reason: 'nothing maximises the full-screen window itself');
    expect(mode(), WindowMode.normal);
    expect(window.frameless, isFalse);
    expect(window.bounds, before);
  });
}
